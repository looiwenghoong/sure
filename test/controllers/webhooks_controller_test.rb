require "test_helper"

class WebhooksControllerTest < ActionDispatch::IntegrationTest
  TELEGRAM_ENV = { "TELEGRAM_BOT_TOKEN" => "123:token", "TELEGRAM_BOT_USERNAME" => "sure_bot", "TELEGRAM_WEBHOOK_SECRET" => "hook-secret" }.freeze

  test "telegram webhook queues the raw update when the secret matches" do
    body = { update_id: 1, message: { text: "hi" } }.to_json

    with_env_overrides(TELEGRAM_ENV) do
      assert_enqueued_with(job: TelegramUpdateJob, args: [ body, "http://www.example.com/telegram/link" ]) do
        post webhooks_telegram_path, params: body, headers: { "Content-Type" => "application/json", "X-Telegram-Bot-Api-Secret-Token" => "hook-secret" }
      end
    end

    assert_response :ok
  end

  test "telegram webhook rejects a wrong or missing secret" do
    with_env_overrides(TELEGRAM_ENV) do
      assert_no_enqueued_jobs(only: TelegramUpdateJob) do
        post webhooks_telegram_path, params: "{}", headers: { "Content-Type" => "application/json", "X-Telegram-Bot-Api-Secret-Token" => "wrong" }
        assert_response :unauthorized

        post webhooks_telegram_path, params: "{}", headers: { "Content-Type" => "application/json" }
        assert_response :unauthorized
      end
    end
  end

  test "telegram webhook is closed when the bot is not configured" do
    with_env_overrides(TELEGRAM_ENV.merge("TELEGRAM_BOT_TOKEN" => nil)) do
      post webhooks_telegram_path, params: "{}", headers: { "Content-Type" => "application/json", "X-Telegram-Bot-Api-Secret-Token" => "hook-secret" }
    end

    assert_response :unauthorized
  end

  test "gmail webhook queues a sync for the listening mailbox" do
    connection = email_connections(:gmail)
    EmailConnection::Gmail.expects(:valid_push?).with("Bearer jwt", audience: "http://www.example.com/webhooks/gmail").returns(true)

    assert_enqueued_with(job: GmailSyncJob, args: [ connection ]) do
      post webhooks_gmail_path, params: gmail_push("Admin@Example.com"), headers: { "Content-Type" => "application/json", "Authorization" => "Bearer jwt" }
    end
    assert_response :no_content
  end

  test "gmail webhook acks mailboxes it does not watch" do
    email_connections(:gmail).update!(enabled: false)
    EmailConnection::Gmail.stubs(:valid_push?).returns(true)

    assert_no_enqueued_jobs only: GmailSyncJob do
      post webhooks_gmail_path, params: gmail_push("admin@example.com"), headers: { "Content-Type" => "application/json" }
    end
    assert_response :no_content
  end

  test "gmail webhook rejects unsigned pushes" do
    EmailConnection::Gmail.stubs(:valid_push?).returns(false)

    assert_no_enqueued_jobs only: GmailSyncJob do
      post webhooks_gmail_path, params: gmail_push("admin@example.com"), headers: { "Content-Type" => "application/json" }
    end
    assert_response :unauthorized
  end

  private
    def gmail_push(address)
      { message: { data: Base64.strict_encode64({ emailAddress: address, historyId: 1 }.to_json), messageId: "1" }, subscription: "s" }.to_json
    end
end
