# frozen_string_literal: true

# Balances the assistant quotes, with the evidence to back them: a read right after a write waits
# briefly for the recalculation that write queued, flags accounts still recalculating, and names
# the last transaction each balance includes, so the model cites it instead of inferring it by
# comparing against balances quoted earlier in the conversation.
module Assistant::Function::BalanceSupport
  def self.wait_seconds = 5

  private
    # Returns the ids of the accounts still recalculating once the wait is over.
    def wait_for_balance_syncs(account_ids)
      deadline = monotonic_now + Assistant::Function::BalanceSupport.wait_seconds
      # Only syncs a write just queued; a long-running provider sync is not worth stalling the reply for.
      pending = Sync.visible.where(syncable_type: "Account", syncable_id: account_ids)
        .where("syncs.created_at > ?", 30.seconds.ago)

      sleep 0.25 while pending.exists? && monotonic_now < deadline
      pending.distinct.pluck(:syncable_id).to_set
    end

    # The most recently recorded transaction per account that today's balance includes (a
    # future-dated one is not in it yet), keyed by account id.
    def last_included_transactions(account_ids)
      Entry.where(account_id: account_ids, entryable_type: "Transaction", date: ..family_today)
        .select("DISTINCT ON (entries.account_id) entries.*")
        .order(:account_id, created_at: :desc, id: :desc)
        .index_by(&:account_id)
    end

    # Signed from the account's side: money out is negative.
    def transaction_evidence(entry)
      { name: entry.name, amount_formatted: (-entry.amount_money).format, date: entry.date }
    end

    def family_today = family.resolved_time_zone.today

    def monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
