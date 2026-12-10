# A sender whose emails are read for transactions, and the account they are
# recorded in. The pattern is an exact address or a whole domain ("@bank.com").
class EmailSender < ApplicationRecord
  DOMAIN_PATTERN = /\A@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}\z/

  belongs_to :email_connection
  belongs_to :account

  normalizes :pattern, with: ->(pattern) { pattern.strip.downcase }

  validates :pattern, presence: true, uniqueness: { scope: :email_connection_id }
  validate :pattern_is_address_or_domain
  validate :account_writable_by_owner

  # Domain patterns include the "@", so "@bank.com" does not match "x@evilbank.com".
  def matches?(address)
    pattern.start_with?("@") ? address.end_with?(pattern) : address == pattern
  end

  private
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
