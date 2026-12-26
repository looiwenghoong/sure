require "test_helper"

class BillPaidNoticeJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    TelegramConnection::Bot.stubs(:configured?).returns(true)
    @rent = @user.family.recurring_transactions.create!(
      account: accounts(:depository), name: "Watson Property", amount: 2000, currency: "USD",
      expected_day_of_month: 10, last_occurrence_date: Date.current,
      next_expected_date: 1.month.from_now.to_date, status: "active", manual: true
    )
    @occurrence = @rent.recurring_occurrences.create!(family: @user.family, original_due_on: Date.new(2026, 12, 10),
      due_on: Date.new(2026, 12, 10), currency: "USD")
  end

  test "marking a bill paid queues the notice" do
    assert_enqueued_with(job: BillPaidNoticeJob, args: [ @occurrence ]) do
      RecurringTransaction::Allocator.new(@occurrence).mark_paid!
    end
  end

  test "tells the user on Telegram which bill was paid and how much" do
    RecurringTransaction::Allocator.new(@occurrence).mark_paid!
    TelegramConnection::Bot.any_instance.expects(:send_text)
      .with(42, all_of(includes("Watson Property"), includes("$2,000.00"), includes("December 10, 2026")))

    BillPaidNoticeJob.perform_now(@occurrence)
  end

  test "skipping a bill sends nothing" do
    assert_no_enqueued_jobs(only: BillPaidNoticeJob) { @occurrence.skip! }
  end

  test "a refused send is logged" do
    RecurringTransaction::Allocator.new(@occurrence).mark_paid!
    TelegramConnection::Bot.any_instance.stubs(:send_text).raises(TelegramConnection::Bot::Error, "Forbidden")

    assert_difference("DebugLogEntry.count", 1) { BillPaidNoticeJob.perform_now(@occurrence) }
  end
end
