require "test_helper"

class DailyBillMatchingJobTest < ActiveJob::TestCase
  setup do
    @family = families(:dylan_family)
    @family.update!(timezone: "Asia/Kuala_Lumpur")
  end

  test "matches a family's bills at 8 AM in its own time zone" do
    RecurringTransaction.expects(:identify_patterns_for).with(@family)
    RecurringTransaction.stubs(:identify_patterns_for).with { |family| family != @family }

    DailyBillMatchingJob.perform_now(Time.utc(2026, 12, 26, 0, 0)) # 8:00 AM in Kuala Lumpur
  end

  test "leaves the family alone at any other hour" do
    RecurringTransaction.stubs(:identify_patterns_for)
    RecurringTransaction.expects(:identify_patterns_for).with(@family).never

    DailyBillMatchingJob.perform_now(Time.utc(2026, 12, 26, 8, 0)) # 4:00 PM in Kuala Lumpur
  end
end
