require "test_helper"

class Settings::EmailSendersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @connection = email_connections(:gmail)
    sign_in @user
  end

  test "adds a sender mapped to an account" do
    assert_difference "@connection.email_senders.count", 1 do
      post settings_email_connection_email_senders_path(@connection),
        params: { email_sender: { pattern: "@grab.com", account_id: accounts(:credit_card).id } }
    end

    assert_redirected_to settings_email_connections_path
    assert_equal accounts(:credit_card), @connection.email_senders.find_by!(pattern: "@grab.com").account
  end

  test "reports an invalid sender instead of saving it" do
    assert_no_difference "EmailSender.count" do
      post settings_email_connection_email_senders_path(@connection),
        params: { email_sender: { pattern: "grab.com", account_id: accounts(:credit_card).id } }
    end

    assert_redirected_to settings_email_connections_path
    assert_match "Sender must be an email address", flash[:alert]
  end

  test "turns a sender off and removes it" do
    sender = email_senders(:bank_alerts)

    patch settings_email_connection_email_sender_path(@connection, sender), params: { email_sender: { enabled: "false" } }
    assert_not sender.reload.enabled?

    assert_difference "EmailSender.count", -1 do
      delete settings_email_connection_email_sender_path(@connection, sender)
    end
  end

  test "searching the mailbox lists senders with a way to add them" do
    found = EmailConnection::FoundSender.new(address: "alerts@newbank.com", name: "New Bank", count: 3, subject: "Card used", received_at: Time.current)
    EmailConnection.any_instance.expects(:find_senders).with("bank").returns([ found ])

    get search_settings_email_connection_email_senders_path(@connection, q: "bank")

    assert_response :success
    assert_select "turbo-frame##{ActionView::RecordIdentifier.dom_id(@connection, :sender_search)}" do
      assert_select "input[type=hidden][name='email_sender[pattern]'][value='alerts@newbank.com']"
    end
  end

  test "searching shows a warning when Gmail fails" do
    EmailConnection.any_instance.expects(:find_senders).raises(EmailConnection::Gmail::TransientError, "down")

    get search_settings_email_connection_email_senders_path(@connection, q: "bank")

    assert_response :success
    assert_match "Couldn't search this mailbox", response.body
  end
end
