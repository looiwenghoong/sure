# Reads what arrived in a Gmail inbox since the last sync and keeps the
# messages from watched senders as pending email messages. Everything else is
# looked at only by its From header and never stored.
class EmailConnection::GmailSync
  HEADERS = %w[From Subject].freeze
  # shortcut: after a gap longer than Gmail keeps history (about a week), only
  # the newest 100 inbox messages are checked; page through if that misses mail.
  FULL_SYNC_LIMIT = 100

  attr_reader :connection

  def initialize(connection)
    @connection = connection
  end

  def run
    # The row lock serializes overlapping pushes for one mailbox.
    connection.with_lock do
      next unless connection.enabled? && connection.last_error.blank?

      ids, history_id = changes
      ids.each { |id| consider(id) } if senders.any?
      connection.update!(history_id: history_id || connection.history_id, last_synced_at: Time.current)
    end
  rescue EmailConnection::Gmail::TransientError
    raise
  rescue EmailConnection::Gmail::Error => e
    connection.record_gmail_failure!(e)
  end

  private
    def gmail
      @gmail ||= connection.gmail
    end

    def senders
      @senders ||= connection.email_senders.select(&:enabled?)
    end

    # [message ids, history id to resume from]
    def changes
      return full_sync if connection.history_id.blank?

      ids = []
      page_token = nil
      loop do
        response = gmail.history(start_history_id: connection.history_id, page_token: page_token)
        Array(response["history"]).each do |record|
          Array(record["messagesAdded"]).each { |added| ids << added.dig("message", "id") }
        end
        page_token = response["nextPageToken"]
        return [ ids.compact.uniq, response["historyId"] ] if page_token.blank?
      end
    rescue EmailConnection::Gmail::NotFoundError
      full_sync
    end

    # Takes the history id first so mail arriving meanwhile is in the next sync.
    # Only mail received since the last sync counts, so old alerts are not imported.
    def full_sync
      @received_after = connection.last_synced_at || connection.created_at
      history_id = gmail.profile["historyId"]
      ids = Array(gmail.inbox_message_ids(max: FULL_SYNC_LIMIT)["messages"]).filter_map { |message| message["id"] }
      [ ids, history_id ]
    end

    def consider(id)
      return if connection.email_messages.exists?(message_id: id)

      message = gmail.message(id, format: "metadata", headers: HEADERS)
      received_at = EmailConnection::Gmail.received_at(message)
      return if @received_after && received_at < @received_after

      headers = EmailConnection::Gmail.headers(message)
      from = EmailConnection::Gmail.sender(headers["from"])&.address&.downcase
      return unless from && senders.any? { |sender| sender.matches?(from) }

      email = connection.email_messages.create!(
        message_id: id,
        sender: from,
        subject: headers["subject"].to_s.truncate(255).presence,
        received_at: received_at,
        status: "pending"
      )
      EmailImportJob.perform_later(email)
    rescue EmailConnection::Gmail::NotFoundError
      nil # deleted before we got to it
    end
end
