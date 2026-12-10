require "test_helper"

class Settings::EmailSendersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @connection = email_connections(:gmail)
    sign_in @user
  end

  test "setting up a sender lists each card found with an account to choose" do
    found = EmailConnection::FoundCards.new(emails: 3, unnumbered: 1, cards: [ EmailConnection::FoundCard.new(last4: "1234", count: 2, last_seen: Time.current) ],
      payees: [ EmailConnection::FoundPayee.new(last4: "6387", label: "Looi cimb", count: 1) ])
    EmailConnection.any_instance.expects(:find_cards).with("@grab.com").returns(found)

    get new_settings_email_connection_email_sender_path(@connection, pattern: " @Grab.com ")

    assert_response :success
    assert_select "select[name='routes[1234]']"
    assert_select "select[name='routes[none]']"
    assert_select "select[name='payees[6387]']"
  end

  test "setting up still offers the no-number route when Gmail fails" do
    EmailConnection.any_instance.expects(:find_cards).raises(EmailConnection::Gmail::TransientError, "down")

    get new_settings_email_connection_email_sender_path(@connection, pattern: "@grab.com")

    assert_response :success
    assert_match "Couldn't read this sender's recent emails", response.body
    assert_select "select[name='routes[none]']"
  end

  test "rejects an invalid sender before reading any mail" do
    EmailConnection.any_instance.expects(:find_cards).never

    get new_settings_email_connection_email_sender_path(@connection, pattern: "grab.com")

    assert_redirected_to settings_email_connections_path
    assert_match "Sender must be an email address", flash[:alert]
  end

  test "saves an account for each card in one go, skipping blank rows" do
    assert_difference "@connection.email_senders.count", 2 do
      post settings_email_connection_email_senders_path(@connection),
        params: { pattern: "@grab.com", routes: { "1234" => accounts(:credit_card).id, "none" => accounts(:depository).id, "5678" => "" } }
    end

    assert_redirected_to settings_email_connections_path
    routes = @connection.email_senders.where(pattern: "@grab.com").to_h { |route| [ route.account_last4, route.account ] }
    assert_equal({ "1234" => accounts(:credit_card), nil => accounts(:depository) }, routes)
  end

  test "marks payees as the user's own accounts and forgets cleared ones" do
    @connection.email_payees.create!(pattern: "@grab.com", last4: "1111", account: accounts(:credit_card))

    post settings_email_connection_email_senders_path(@connection), params: {
      pattern: "@grab.com", routes: { "none" => accounts(:depository).id },
      payees: { "6387" => accounts(:credit_card).id, "2293" => "outside", "1111" => "" }
    }

    payees = @connection.email_payees.where(pattern: "@grab.com").to_h { |payee| [ payee.last4, payee.account ] }
    assert_equal({ "6387" => accounts(:credit_card), "2293" => nil }, payees)
  end

  test "asks for at least one account" do
    assert_no_difference "EmailSender.count" do
      post settings_email_connection_email_senders_path(@connection), params: { pattern: "@grab.com", routes: { "1234" => "" } }
    end

    assert_match "Choose an account", flash[:alert]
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
      assert_select "a[href=?]", new_settings_email_connection_email_sender_path(@connection, pattern: "alerts@newbank.com")
    end
  end

  test "searching shows a warning when Gmail fails" do
    EmailConnection.any_instance.expects(:find_senders).raises(EmailConnection::Gmail::TransientError, "down")

    get search_settings_email_connection_email_senders_path(@connection, q: "bank")

    assert_response :success
    assert_match "Couldn't search this mailbox", response.body
  end
end
