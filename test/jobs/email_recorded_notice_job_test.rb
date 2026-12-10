require "test_helper"

class EmailRecordedNoticeJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    TelegramConnection::Bot.stubs(:configured?).returns(true)
    entry = accounts(:depository).entries.create!(name: "Coffee Shop", date: Date.current, amount: 23.5, currency: "USD", entryable: Transaction.new(category: categories(:food_and_drink)))
    @email = email_messages(:recorded)
    @email.update!(entry: entry)
  end

  test "tells the user on Telegram what was recorded" do
    TelegramConnection::Bot.any_instance.expects(:send_text).with(42, all_of(includes("$23.50"), includes("Coffee Shop"), includes("Checking Account"), includes("Food & Drink")))

    EmailRecordedNoticeJob.perform_now(@email)
  end

  test "names both accounts for a transfer" do
    transfer = Transfer::Creator.new(family: @user.family, source_account_id: accounts(:depository).id,
      destination_account_id: accounts(:credit_card).id, date: Date.current, amount: 23.5).create
    @email.update!(entry: transfer.outflow_transaction.entry)
    TelegramConnection::Bot.any_instance.expects(:send_text).with(42, all_of(includes("transferred"), includes("Checking Account"), includes(accounts(:credit_card).name)))

    EmailRecordedNoticeJob.perform_now(@email)
  end

  test "sends nothing without a linked Telegram account" do
    @user.telegram_connection.destroy!
    TelegramConnection::Bot.any_instance.expects(:send_text).never

    EmailRecordedNoticeJob.perform_now(@email.reload)
  end

  test "logs a notice Telegram refuses instead of retrying" do
    TelegramConnection::Bot.any_instance.stubs(:send_text).raises(TelegramConnection::Bot::Error, "Forbidden")

    assert_difference "DebugLogEntry.count", 1 do
      EmailRecordedNoticeJob.perform_now(@email)
    end
  end
end
