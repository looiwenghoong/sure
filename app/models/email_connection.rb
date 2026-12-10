# A mailbox the user opted in to for recording transactions from alert
# emails. Only mail from the connection's enabled senders is ever read past
# its headers.
class EmailConnection < ApplicationRecord
  include Encryptable

  belongs_to :user
  has_many :email_senders, dependent: :destroy
  has_many :email_payees, dependent: :destroy
  has_many :email_messages, dependent: :destroy

  enum :provider, { gmail: "gmail" }, validate: true

  if encryption_ready?
    encrypts :refresh_token
  end

  FoundSender = Data.define(:address, :name, :count, :subject, :received_at)
  FoundCard = Data.define(:last4, :count, :last_seen)
  FoundPayee = Data.define(:last4, :label, :count)
  FoundCards = Data.define(:emails, :cards, :unnumbered, :payees)

  # Used when the user searches without keywords.
  SENDER_SUGGESTION_QUERY = "newer_than:90d (transaction OR payment OR purchase OR receipt OR debit OR credit OR transfer)".freeze
  SENDER_SEARCH_LIMIT = 30
  CARD_SCAN_LIMIT = 50

  normalizes :email_address, with: ->(address) { address.strip.downcase }

  validates :email_address, presence: true, uniqueness: { scope: :user_id }

  scope :listening, -> { where(enabled: true, last_error: nil) }

  # Links (or relinks) the Gmail account the user just consented with and
  # starts listening to it. Relinking keeps the mailbox's senders.
  def self.connect_gmail!(user:, code:, redirect_uri:)
    refresh_token = Gmail.exchange_code(code: code, redirect_uri: redirect_uri)
    gmail = Gmail.new(refresh_token)
    address = gmail.profile["emailAddress"]

    connection = user.email_connections.find_or_initialize_by(email_address: address.to_s.strip.downcase)
    connection.update!(provider: "gmail", refresh_token: refresh_token, enabled: true, last_error: nil)
    connection.start_watch!(gmail)
    connection
  end

  def status
    if !enabled?
      :paused
    elsif last_error.present?
      :needs_reconnect
    else
      :listening
    end
  end

  # Also renews an existing watch. The stored history_id is kept so mail that
  # arrived while paused is still picked up from where it left off.
  def start_watch!(gmail = self.gmail)
    response = gmail.watch
    update!(
      history_id: history_id.presence || response["historyId"],
      watch_expires_at: Time.zone.at(response["expiration"].to_i / 1000),
      last_error: nil
    )
  rescue Gmail::Error => e
    record_gmail_failure!(e)
    raise
  end

  # Best effort: notifications for a paused mailbox are ignored anyway, and an
  # unstopped watch lapses within 7 days.
  def stop_watch!
    gmail.stop
    update!(watch_expires_at: nil)
  rescue Gmail::Error => e
    log_failure(e)
  end

  # Revoking is best effort: the mailbox is forgotten even if Google is down,
  # and the user can still remove access from their Google account.
  def disconnect!
    begin
      gmail.revoke if refresh_token.present?
    rescue Gmail::Error => e
      log_failure(e)
    end
    destroy!
  end

  def gmail
    Gmail.new(refresh_token)
  end

  # Senders of recent inbox mail matching a Gmail search, busiest first, so
  # the user can pick which to watch. Read on demand and never stored.
  def find_senders(keywords)
    query = keywords.to_s.strip.first(200).presence || SENDER_SUGGESTION_QUERY
    client = gmail
    ids = Array(client.inbox_message_ids(max: SENDER_SEARCH_LIMIT, query: query)["messages"]).filter_map { |message| message["id"] }

    found = fetch_each(ids) { |id| found_sender(client, id) }

    found.group_by { |item| item[:address] }.map do |address, items|
      latest = items.max_by { |item| item[:received_at] }
      FoundSender.new(address: address, name: latest[:name], count: items.size, subject: latest[:subject], received_at: latest[:received_at])
    end.sort_by { |sender| [ -sender.count, sender.address ] }
  rescue Gmail::Error => e
    record_gmail_failure!(e)
    raise
  end

  # The cards and accounts a sender's recent emails mention, so the user can
  # route each to an account in one go. Reading the bodies is fine here: the
  # user just chose to watch this sender. Numbers are shown, never stored.
  def find_cards(pattern)
    client = gmail
    query = "from:#{pattern.delete_prefix("@")} newer_than:90d"
    ids = Array(client.inbox_message_ids(max: CARD_SCAN_LIMIT, query: query)["messages"]).filter_map { |message| message["id"] }
    emails = fetch_each(ids) { |id| card_number_in(client, id) }

    cards = emails.select(&:first).group_by(&:first)
      .map { |number, seen| FoundCard.new(last4: number, count: seen.size, last_seen: seen.filter_map { |_, sent_at| sent_at }.max) }
      .sort_by { |card| [ -card.count, card.last4 ] }
    payees = emails.filter_map { |_, _, payee| payee }.group_by(&:last)
      .map { |last4, seen| FoundPayee.new(last4: last4, label: seen.first.first, count: seen.size) }
      .sort_by { |payee| [ -payee.count, payee.last4 ] }
    FoundCards.new(emails: emails.size, cards: cards, unnumbered: emails.count { |number, _| number.nil? }, payees: payees)
  rescue Gmail::Error => e
    record_gmail_failure!(e)
    raise
  end

  # Emails held back because their card has no account yet, as
  # { [pattern, last4 or nil] => count }.
  def waiting_cards
    email_messages.low_confidence.where("extracted->>'reason' = 'no_route'")
      .group(Arel.sql("extracted->>'route_pattern'"), Arel.sql("extracted->>'account_last4'")).count
  end

  # Lost access needs the user to reconnect, so it shows on the settings page;
  # other failures only go to the debug log.
  def record_gmail_failure!(error)
    log_failure(error)
    update!(last_error: error.message) if error.is_a?(Gmail::AuthError)
  end

  private
    # The user is waiting on the page, so fetch 10 at a time rather than one
    # by one. Thread#value re-raises a Gmail error from any of them.
    def fetch_each(ids, &block)
      ids.each_slice(10).flat_map { |slice| slice.map { |id| Thread.new { block.call(id) } }.map(&:value) }.compact
    end

    def card_number_in(client, id)
      mail = client.raw_message(id)
      text = Gmail.body_text(mail)
      [ EmailSender.card_number(text), mail.date&.to_time, EmailSender.payee(text) ]
    rescue Gmail::NotFoundError
      nil
    end

    def found_sender(client, id)
      message = client.message(id, format: "metadata", headers: %w[From Subject])
      headers = Gmail.headers(message)
      sender = Gmail.sender(headers["from"])
      return unless sender

      { address: sender.address.downcase, name: sender.display_name, subject: headers["subject"], received_at: Gmail.received_at(message) }
    rescue Gmail::NotFoundError
      nil
    end

    def log_failure(error)
      DebugLogEntry.capture(
        category: "email_import",
        level: "error",
        message: error.message,
        source: self.class.name,
        provider_key: provider,
        user: user,
        family: user.family,
        metadata: { email_connection_id: id, error_class: error.class.name }
      )
    end
end
