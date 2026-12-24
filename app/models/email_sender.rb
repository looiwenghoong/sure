# A route for a sender's emails: which account they are recorded in. The
# pattern is an exact address or a whole domain ("@bank.com"). A bank that
# emails about several cards gets one route per card, told apart by the last
# four digits; the route without digits catches emails that show no number.
class EmailSender < ApplicationRecord
  DOMAIN_PATTERN = /\A@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}\z/

  # "debit card ending 1234", "A/C ending 1234", "credit card ****1234",
  # "card number XXXX XXXX XXXX 1234". Only digits right after a card or
  # account word count, so "Mobile No. ending 1234" (a payee) is ignored.
  CARD_NUMBER = %r{\b(?:card|a/c|acct|account)(?:\s+(?:no\.?|number))?(?:\s+ending(?:\s+(?:in|with))?)?\s*:?\s*(?:[x*•.…-]+\s*)*(\d{4})\b}i

  # Where money went: the "To:" line's number, found by its shape ("ending
  # 1191", "ending with 1191", "****1191") rather than the word before it, so
  # "A/C", "Ref", "Card No." or a bank's next wording all work.
  PAYEE = %r{\bTo:[ \t]*(?:your[ \t]+)?([^\n]{0,60}?)[ \t]*(?:\bending(?:[ \t]+(?:in|with))?[ \t]*:?|[x*•.…]{2,})[ \t]*(?:[x*•.…-]+[ \t]*)*(\d{4})\b}i

  # Words before the number that only say what kind of number it is; trimmed
  # from the label shown on the setup screen. Detection does not depend on it.
  PAYEE_LABEL_TAIL = %r{[ \t(]*(?:\b(?:a/c|acct|account|card|ref|no\.?|number)[ \t.]*)*\z}i

  belongs_to :email_connection
  belongs_to :account

  normalizes :pattern, with: ->(pattern) { pattern.strip.downcase }
  normalizes :account_last4, with: ->(digits) { digits.strip.presence }

  validates :pattern, presence: true, uniqueness: { scope: %i[email_connection_id account_last4] }
  validates :account_last4, format: { with: /\A\d{4}\z/ }, allow_nil: true
  validate :pattern_is_address_or_domain
  validate :account_writable_by_owner

  after_save_commit :import_waiting_emails

  # Last four digits of the first card or account an email mentions. Alerts
  # name the user's own account first ("From: A/C ending 0016 To: other bank
  # A/C ending 2293"), so later numbers are payees, not the user's cards.
  def self.card_number(text)
    text.to_s[CARD_NUMBER, 1]
  end

  # [bank words, last four digits] of the account money was sent to, unless
  # that is the user's own account the email is about (money received).
  def self.payee(text)
    text.to_s.scan(PAYEE).find { |_, last4| last4 != card_number(text) }&.then { |label, last4| [ label.sub(PAYEE_LABEL_TAIL, "").strip, last4 ] }
  end

  # Domain patterns include the "@", so "@bank.com" does not match "x@evilbank.com".
  def matches?(address)
    pattern.start_with?("@") ? address.end_with?(pattern) : address == pattern
  end

  def label
    [ pattern, account_last4 ].compact.join(" · ")
  end

  def domain?
    pattern.start_with?("@")
  end

  private
    # Emails that waited for this card (or for a no-number route) go through
    # again now that they have somewhere to land.
    def import_waiting_emails
      return unless enabled?

      email_connection.email_messages.low_confidence
        .where("extracted->>'reason' = 'no_route' AND extracted->>'route_pattern' = ?", pattern)
        .where(account_last4 ? [ "extracted->>'account_last4' = ?", account_last4 ] : "extracted->>'account_last4' IS NULL")
        .find_each do |email|
          email.update!(status: "pending")
          EmailImportJob.perform_later(email)
        end
    end

    def pattern_is_address_or_domain
      return if pattern.blank?
      return if pattern.match?(DOMAIN_PATTERN) || pattern.match?(URI::MailTo::EMAIL_REGEXP)

      errors.add(:pattern, :invalid)
    end

    # Records land in this account on the owner's behalf, so they must be
    # allowed to write to it.
    def account_writable_by_owner
      user = email_connection&.user
      return if account.nil? || user.nil?
      return if user.family.accounts.writable_by(user).exists?(account.id)

      errors.add(:account, :invalid)
    end
end
