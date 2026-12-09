require "test_helper"
require Rails.root.join("test/support/telegram_login_test_helper").to_s

class TelegramLinksControllerTest < ActionDispatch::IntegrationTest
  include TelegramLoginTestHelper

  setup do
    @user = users(:family_admin)
  end

  test "without initData, renders the launch page that reads it from the fragment" do
    get telegram_link_path

    assert_response :success
    assert_includes response.body, 'data-controller="telegram-link"'
    assert_no_match(/nonce=""/, response.body, "a first-time visitor needs a real script nonce")
  end

  test "asks a signed-out visitor to sign in" do
    with_env_overrides(TELEGRAM_ENV) do
      get telegram_link_path(init_data: signed_telegram_init_data)
    end

    assert_response :success
    assert_includes response.body, sign_in_telegram_link_path
  end

  test "signing in from the Mini App links without a confirm step and closes it" do
    TelegramConnection::Bot.any_instance.expects(:send_text).with(777, I18n.t("telegram.replies.linked"))

    with_env_overrides(TELEGRAM_ENV) do
      init_data = signed_telegram_init_data
      get telegram_link_path(init_data: init_data)
      assert_response :success
      post sign_in_telegram_link_path, params: { init_data: init_data }
      assert_redirected_to new_session_path

      sign_in @user
      get root_path
      assert_redirected_to telegram_link_path(init_data: init_data)

      follow_redirect!
      assert_redirected_to telegram_link_path(status: "linked")

      get root_path
      assert_response :success, "the pending link is cleared once used"
    end

    assert_equal 777, @user.reload.telegram_connection.telegram_chat_id
  end

  test "opening a link without tapping sign in leaves later sign-ins alone" do
    with_env_overrides(TELEGRAM_ENV) do
      get telegram_link_path(init_data: signed_telegram_init_data)

      sign_in @user
      get root_path
    end

    assert_response :success
    assert_nil @user.reload.telegram_connection
  end

  test "rejects an invalid signature" do
    sign_in @user

    with_env_overrides(TELEGRAM_ENV) do
      get telegram_link_path(init_data: signed_telegram_init_data(tamper: { "user" => { id: 1 }.to_json }))
    end

    assert_response :unprocessable_entity
  end

  test "shows a confirmation and links on confirm" do
    sign_in @user
    TelegramConnection::Bot.any_instance.expects(:send_text).with(777, I18n.t("telegram.replies.linked"))

    with_env_overrides(TELEGRAM_ENV) do
      get telegram_link_path(init_data: signed_telegram_init_data)
      assert_response :success
      assert_includes response.body, "@bob"
      assert_nil @user.reload.telegram_connection

      post telegram_link_path, params: { init_data: signed_telegram_init_data }
      assert_redirected_to telegram_link_path(status: "linked")

      follow_redirect!
      assert_includes response.body, 'data-telegram-close-auto-value="true"'
    end

    connection = @user.reload.telegram_connection
    assert_equal 777, connection.telegram_chat_id
    assert_equal "bob", connection.telegram_username
  end

  test "still links when the Telegram confirmation can't be sent" do
    sign_in @user
    TelegramConnection::Bot.any_instance.expects(:send_text).raises(TelegramConnection::Bot::Error, "Forbidden")

    with_env_overrides(TELEGRAM_ENV) do
      post telegram_link_path, params: { init_data: signed_telegram_init_data }
    end

    assert_redirected_to telegram_link_path(status: "linked")
    assert @user.reload.telegram_connection
  end

  test "will not link a Telegram account that belongs to another user" do
    TelegramConnection.link!(user: users(:family_member), telegram_id: 777, username: nil)
    sign_in @user

    with_env_overrides(TELEGRAM_ENV) do
      get telegram_link_path(init_data: signed_telegram_init_data)
      assert_response :conflict

      post telegram_link_path, params: { init_data: signed_telegram_init_data }
    end

    assert_redirected_to root_path
    assert_nil @user.reload.telegram_connection
  end

  test "requires sign-in to confirm" do
    with_env_overrides(TELEGRAM_ENV) do
      assert_no_difference "TelegramConnection.count" do
        post telegram_link_path, params: { init_data: signed_telegram_init_data }
      end
    end

    assert_redirected_to new_session_path
  end
end
