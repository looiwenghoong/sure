# Matches payments to bills once a day at each family's chosen time (Settings >
# Recurring), so bills are marked paid even when nobody opens the app or syncs,
# then records unmatched autopay bills as paid on their due date.
class DailyBillMatchingJob < ApplicationJob
  queue_as :scheduled

  def perform(now = Time.current)
    Family.find_each do |family|
      next unless family.bill_matching_due?(now)
      # Matching a half-synced family would let autopay close a bill whose
      # payment is still arriving; the next tick tries again.
      next if Sync.any_incomplete_for?(family)

      RecurringTransaction::Pipeline.with_family_lock(family.id) do
        # Marked before running so a failing family isn't retried every tick.
        today = family.local_date(now)
        family.update!(bill_matching_ran_on: today)
        RecurringTransaction::Pipeline.new(family).run!
        mark_autopay_bills_paid(family, today)
      end
    end
  end

  private
    def mark_autopay_bills_paid(family, today)
      RecurringOccurrence.open_status
        .where(family: family)
        .joins(:recurring_transaction).merge(RecurringTransaction.bills.where(autopay: true))
        .where(due_on: ..today)
        .find_each do |occurrence|
          next if occurrence.effective_due_on > today # snoozed past today

          settle_autopay(occurrence)
        end
    end

    # Records the debit the bank made as a transaction in the bill's account,
    # so balances and spending include it. A bill with no account has nowhere
    # to put one and is only marked paid.
    def settle_autopay(occurrence)
      account = occurrence.recurring_transaction.account
      paid_on = occurrence.effective_due_on
      remaining = occurrence.remaining_amount
      allocator = RecurringTransaction::Allocator.new(occurrence)
      return allocator.mark_paid!(paid_on: paid_on) if account.nil? || !remaining.positive?

      entry = ActiveRecord::Base.transaction do
        account.entries.create!(
          name: occurrence.recurring_transaction.display_name, date: paid_on, amount: remaining,
          currency: occurrence.currency, entryable: Transaction.new
        ).tap { |created| allocator.allocate!(entry: created, paid_on: paid_on, categorize: true) }
      end
      entry.sync_account_later
    end
end
