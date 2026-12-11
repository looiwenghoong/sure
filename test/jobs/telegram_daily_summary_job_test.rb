require "test_helper"

class TelegramDailySummaryJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    @user.family.update!(timezone: "UTC")
    @connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    @connection.update!(daily_summary_enabled: true, daily_summary_time: "20:00")
    TelegramConnection::Bot.stubs(:configured?).returns(true)
  end

  test "sends once per day after the chosen time" do
    TelegramConnection::Bot.any_instance.expects(:send_text).with(42, includes("spent")).once

    travel_to Time.utc(2026, 12, 11, 19, 55) do
      TelegramDailySummaryJob.perform_now
    end
    travel_to Time.utc(2026, 12, 11, 20, 5) do
      TelegramDailySummaryJob.perform_now
      TelegramDailySummaryJob.perform_now
    end

    assert_equal Date.new(2026, 12, 11), @connection.reload.daily_summary_sent_on
  end

  test "sends nothing when turned off" do
    @connection.update!(daily_summary_enabled: false)
    TelegramConnection::Bot.any_instance.expects(:send_text).never

    travel_to(Time.utc(2026, 12, 11, 21)) { TelegramDailySummaryJob.perform_now }
  end
end
