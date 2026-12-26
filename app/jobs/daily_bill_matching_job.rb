# Matches payments to bills once a day at 8 AM in each family's own time zone,
# so bills are marked paid even when nobody opens the app or syncs. Runs
# hourly; each family is picked up in the hour that is 8 AM for it.
class DailyBillMatchingJob < ApplicationJob
  queue_as :scheduled

  LOCAL_HOUR = 8

  def perform(now = Time.current)
    Family.find_each do |family|
      next unless now.in_time_zone(family.resolved_time_zone).hour == LOCAL_HOUR

      RecurringTransaction.identify_patterns_for(family)
    end
  end
end
