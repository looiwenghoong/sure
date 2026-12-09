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
end
