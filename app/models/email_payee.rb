# One of the user's own accounts that a sender's alerts send money to, told
# apart by its last four digits ("To: other bank A/C ending 6387"). Money
# sent there is a transfer, not spending. Without an account it is the
# user's own account kept outside Sure.
class EmailPayee < ApplicationRecord
  belongs_to :email_connection
  belongs_to :account, optional: true

  normalizes :pattern, with: ->(pattern) { pattern.strip.downcase }

  validates :pattern, presence: true
  validates :last4, format: { with: /\A\d{4}\z/ }, uniqueness: { scope: %i[email_connection_id pattern] }
  validate :account_writable_by_owner

  private
    def account_writable_by_owner
      user = email_connection&.user
      return if account.nil? || user.nil?
      return if user.family.accounts.writable_by(user).exists?(account.id)

      errors.add(:account, :invalid)
    end
end
