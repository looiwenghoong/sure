# One email from a watched sender and what came of it. The body is never
# stored; `extracted` holds only the fields the LLM read from it.
class EmailMessage < ApplicationRecord
  belongs_to :email_connection
  belongs_to :entry, optional: true

  enum :status, {
    pending: "pending",
    recorded: "recorded",
    matched_existing: "matched_existing",
    low_confidence: "low_confidence",
    skipped: "skipped",
    failed: "failed"
  }, validate: true

  validates :message_id, presence: true, uniqueness: { scope: :email_connection_id }

  scope :recent, -> { order(created_at: :desc) }

  def import!
    Importer.new(self).run
  end
end
