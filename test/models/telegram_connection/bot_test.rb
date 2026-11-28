require "test_helper"

class TelegramConnection::BotTest < ActiveSupport::TestCase
  ENV_VARS = { "TELEGRAM_BOT_TOKEN" => "123:secret-token", "TELEGRAM_BOT_USERNAME" => "@sure_bot", "TELEGRAM_WEBHOOK_SECRET" => "hook-secret" }.freeze

  test "configuration requires all three variables" do
    with_env_overrides(ENV_VARS) do
      assert TelegramConnection::Bot.configured?
      assert_equal "sure_bot", TelegramConnection::Bot.username
    end

    with_env_overrides(ENV_VARS.merge("TELEGRAM_WEBHOOK_SECRET" => nil)) do
      assert_not TelegramConnection::Bot.configured?
    end
  end

  test "webhook secret check rejects blank and wrong values" do
    with_env_overrides(ENV_VARS) do
      assert TelegramConnection::Bot.valid_webhook_secret?("hook-secret")
      assert_not TelegramConnection::Bot.valid_webhook_secret?("wrong")
      assert_not TelegramConnection::Bot.valid_webhook_secret?(nil)
    end
  end

  test "send_markdown posts HTML to sendMessage" do
    with_env_overrides(ENV_VARS) do
      bot = TelegramConnection::Bot.new
      bot.send(:connection).expects(:post).with("sendMessage", has_entries(chat_id: 1, text: "<b>Hi</b>", parse_mode: "HTML"))
        .returns(response(200, ok: true, result: {}))

      bot.send_markdown(1, "**Hi**")
    end
  end

  test "send_login_button attaches a Mini App inline button" do
    with_env_overrides(ENV_VARS) do
      bot = TelegramConnection::Bot.new
      button = { text: "Connect", web_app: { url: "https://sure.example.com/telegram/link" } }
      bot.send(:connection).expects(:post).with("sendMessage", has_entries(chat_id: 1, text: "Hi", reply_markup: { inline_keyboard: [ [ button ] ] }))
        .returns(response(200, ok: true, result: {}))

      bot.send_login_button(1, "Hi", button_text: "Connect", url: "https://sure.example.com/telegram/link")
    end
  end

  test "rate limits and server errors are transient" do
    with_env_overrides(ENV_VARS) do
      bot = TelegramConnection::Bot.new
      bot.send(:connection).stubs(:post).returns(response(429, ok: false, description: "Too Many Requests"))

      assert_raises(TelegramConnection::Bot::TransientError) { bot.send_text(1, "hi") }
    end
  end

  test "client errors are permanent and never include the token" do
    with_env_overrides(ENV_VARS) do
      bot = TelegramConnection::Bot.new
      bot.send(:connection).stubs(:post).returns(response(403, ok: false, description: "Forbidden: bot was blocked by the user"))

      error = assert_raises(TelegramConnection::Bot::Error) { bot.send_text(1, "hi") }
      assert_not_kind_of TelegramConnection::Bot::TransientError, error
      assert_not_includes error.message, "secret-token"
    end
  end

  test "network failures are transient" do
    with_env_overrides(ENV_VARS) do
      bot = TelegramConnection::Bot.new
      bot.send(:connection).stubs(:post).raises(Faraday::ConnectionFailed, "https://api.telegram.org/bot123:secret-token/sendMessage")

      error = assert_raises(TelegramConnection::Bot::TransientError) { bot.send_text(1, "hi") }
      assert_not_includes error.message, "secret-token"
    end
  end

  private
    def response(status, body)
      stub(status: status, body: body.to_json)
    end
end
