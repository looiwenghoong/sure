require "test_helper"

class DailyBillMatchingJobTest < ActiveJob::TestCase
  RUN_TIME = Time.utc(2026, 12, 26, 0, 5) # 8:05 AM in Kuala Lumpur

  setup do
    @family = families(:dylan_family)
    @family.update!(timezone: "Asia/Kuala_Lumpur", bill_matching_time: "08:00")
    @bill = @family.recurring_transactions.create!(
      account: accounts(:depository), name: "Gym", amount: 50, currency: "USD",
      expected_day_of_month: 26, last_occurrence_date: Date.new(2026, 11, 26),
      next_expected_date: Date.new(2026, 12, 26), status: "active", manual: true, autopay: true
    )
    @occurrence = occurrence_due(Date.new(2026, 12, 26))
  end

  test "runs once the family's chosen local time has passed, then not again that day" do
    RecurringTransaction::Pipeline.any_instance.expects(:run!).once

    DailyBillMatchingJob.perform_now(RUN_TIME)
    DailyBillMatchingJob.perform_now(RUN_TIME + 5.minutes)

    assert_equal Date.new(2026, 12, 26), @family.reload.bill_matching_ran_on
  end

  test "waits until the chosen time" do
    RecurringTransaction::Pipeline.any_instance.expects(:run!).never

    DailyBillMatchingJob.perform_now(RUN_TIME - 10.minutes) # 7:55 AM
    assert @occurrence.reload.scheduled?
  end

  test "records an unmatched autopay bill as a transaction on its due date" do
    RecurringTransaction::Pipeline.any_instance.stubs(:run!)

    assert_difference -> { accounts(:depository).entries.count }, 1 do
      assert_enqueued_with(job: BillPaidNoticeJob) { DailyBillMatchingJob.perform_now(RUN_TIME) }
    end

    assert @occurrence.reload.paid?
    entry = @occurrence.allocations.sole.entry
    assert_equal [ "Gym", Date.new(2026, 12, 26), 50, "USD" ], [ entry.name, entry.date, entry.amount, entry.currency ]
  end

  test "marks an autopay bill with no account paid without a transaction" do
    RecurringTransaction::Pipeline.any_instance.stubs(:run!)
    @bill.update_columns(account_id: nil)

    assert_no_difference("Entry.count") { DailyBillMatchingJob.perform_now(RUN_TIME) }

    assert @occurrence.reload.paid?
    assert_nil @occurrence.allocations.sole.entry
  end

  test "leaves autopay bills that are not yet due, snoozed or without autopay open" do
    RecurringTransaction::Pipeline.any_instance.stubs(:run!)
    upcoming = occurrence_due(Date.new(2026, 12, 27))
    @occurrence.snooze!(Date.new(2026, 12, 28))
    manual = @family.recurring_transactions.create!(
      account: accounts(:depository), name: "Rent", amount: 900, currency: "USD",
      expected_day_of_month: 26, last_occurrence_date: Date.new(2026, 11, 26),
      next_expected_date: Date.new(2026, 12, 26), status: "active", manual: true
    )
    manual_occurrence = occurrence_due(Date.new(2026, 12, 26), series: manual)

    DailyBillMatchingJob.perform_now(RUN_TIME)

    assert [ upcoming, @occurrence, manual_occurrence ].all? { |occurrence| occurrence.reload.scheduled? }
  end

  private
    def occurrence_due(date, series: @bill)
      series.recurring_occurrences.find_by(due_on: date) ||
        series.recurring_occurrences.create!(family: @family, original_due_on: date, due_on: date, currency: "USD")
    end
end
