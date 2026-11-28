require "test_helper"

class TelegramUpdateJobTest < ActiveJob::TestCase
  test "processes a JSON update with the login URL" do
    update = mock
    update.expects(:process)
    TelegramConnection::Update.expects(:new).with({ "update_id" => 1, "message" => { "text" => "hi" } }, login_url: "https://x/telegram/link").returns(update)

    TelegramUpdateJob.perform_now({ update_id: 1, message: { text: "hi" } }.to_json, "https://x/telegram/link")
  end

  test "ignores malformed payloads" do
    TelegramConnection::Update.any_instance.expects(:process).never

    TelegramUpdateJob.perform_now("not json", "https://x/telegram/link")
    TelegramUpdateJob.perform_now("[1, 2]", "https://x/telegram/link")
  end
end
