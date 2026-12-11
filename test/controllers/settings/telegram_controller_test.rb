require "test_helper"

class Settings::TelegramControllerTest < ActionDispatch::IntegrationTest
  TELEGRAM_ENV = { "TELEGRAM_BOT_TOKEN" => "123:token", "TELEGRAM_BOT_USERNAME" => "sure_bot", "TELEGRAM_WEBHOOK_SECRET" => "hook-secret" }.freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  test "requires preview features" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get settings_telegram_path

    assert_redirected_to root_path
  end

  test "shows a setup warning when the bot is not configured" do
    with_env_overrides(TELEGRAM_ENV.merge("TELEGRAM_BOT_TOKEN" => nil)) do
      get settings_telegram_path
    end

    assert_response :success
    assert_includes response.body, "TELEGRAM_WEBHOOK_SECRET"
  end

  test "points an unlinked user to the bot" do
    with_env_overrides(TELEGRAM_ENV) do
      get settings_telegram_path
    end

    assert_response :success
    assert_includes response.body, "https://t.me/sure_bot"
  end

  test "shows a linked connection and disconnects it" do
    TelegramConnection.link!(user: @user, telegram_id: 42, username: "bob")

    with_env_overrides(TELEGRAM_ENV) do
      get settings_telegram_path
      assert_includes response.body, "@bob"

      delete settings_telegram_path
    end

    assert_redirected_to settings_telegram_path
    assert_nil @user.reload.telegram_connection
  end

  test "saves the daily summary settings" do
    TelegramConnection.link!(user: @user, telegram_id: 42, username: "bob")

    patch settings_telegram_path, params: { telegram_connection: { daily_summary_enabled: "1", daily_summary_time: "07:30" } }

    assert_redirected_to settings_telegram_path
    connection = @user.reload.telegram_connection
    assert connection.daily_summary_enabled?
    assert_equal "07:30", connection.daily_summary_time.strftime("%H:%M")
  end
end
