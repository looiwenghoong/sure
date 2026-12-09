require "test_helper"
require Rails.root.join("test/support/telegram_login_test_helper").to_s

class TelegramConnection::LoginTest < ActiveSupport::TestCase
  include TelegramLoginTestHelper

  test "accepts initData signed with the bot token" do
    with_env_overrides(TELEGRAM_ENV) do
      init_data = signed_telegram_init_data
      login = TelegramConnection::Login.verify(init_data)

      assert_equal 777, login.id
      assert_equal "@bob", login.display_name
      assert_equal init_data, login.init_data
    end
  end

  test "rejects tampered, foreign-signed, unsigned, stale or malformed data" do
    with_env_overrides(TELEGRAM_ENV) do
      assert_nil TelegramConnection::Login.verify(signed_telegram_init_data(tamper: { "user" => { id: 778 }.to_json }))
      assert_nil TelegramConnection::Login.verify(signed_telegram_init_data(token: "999:other"))
      assert_nil TelegramConnection::Login.verify(signed_telegram_init_data(tamper: { "hash" => "" }))
      assert_nil TelegramConnection::Login.verify(signed_telegram_init_data(auth_date: (TelegramConnection::Login::MAX_AGE + 1.minute).ago.to_i))
      assert_nil TelegramConnection::Login.verify("user=not-json&hash=abc")
      assert_nil TelegramConnection::Login.verify("")
    end
  end

  test "rejects everything when the bot is not configured" do
    init_data = signed_telegram_init_data

    with_env_overrides(TELEGRAM_ENV.merge("TELEGRAM_BOT_TOKEN" => nil)) do
      assert_nil TelegramConnection::Login.verify(init_data)
    end
  end
end
