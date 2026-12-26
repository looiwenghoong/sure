# Matches payments to bills once a day at each family's chosen time (Settings >
# Recurring), so bills are marked paid even when nobody opens the app or syncs,
# then marks autopay bills paid on their due date when no payment matched them.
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

          RecurringTransaction::Allocator.new(occurrence).mark_paid!(paid_on: occurrence.effective_due_on)
        end
    end

end
