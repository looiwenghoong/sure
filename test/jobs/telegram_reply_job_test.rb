require "test_helper"

class TelegramReplyJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    @chat = @user.chats.create!(title: "Q", source: "telegram")
  end

  test "delivers the reply through the user's connection" do
    TelegramConnection.any_instance.expects(:deliver_reply).with(@chat)

    TelegramReplyJob.perform_now(@chat)
  end

  test "permanent delivery errors are logged and discarded" do
    TelegramConnection.any_instance.stubs(:deliver_reply).raises(TelegramConnection::Bot::Error, "Forbidden")

    assert_difference "DebugLogEntry.count", 1 do
      assert_no_enqueued_jobs(only: TelegramReplyJob) { TelegramReplyJob.perform_now(@chat) }
    end
  end

  test "transient delivery errors are retried" do
    TelegramConnection.any_instance.stubs(:deliver_reply).raises(TelegramConnection::Bot::TransientError, "Too Many Requests")

    assert_enqueued_with(job: TelegramReplyJob) { TelegramReplyJob.perform_now(@chat) }
  end
end
