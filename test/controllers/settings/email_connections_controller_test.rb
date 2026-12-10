require "test_helper"

class Settings::EmailConnectionsControllerTest < ActionDispatch::IntegrationTest
  GMAIL_ENV = { "GMAIL_OAUTH_CLIENT_ID" => "client-id", "GMAIL_OAUTH_CLIENT_SECRET" => "client-secret", "GMAIL_PUBSUB_TOPIC" => "projects/p/topics/t", "GMAIL_PUBSUB_PUSH_SERVICE_ACCOUNT" => "push@p.iam.gserviceaccount.com" }.freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @connection = email_connections(:gmail)
    sign_in @user
  end

  test "requires preview features" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get settings_email_connections_path

    assert_redirected_to root_path
  end

  test "lists mailboxes with their senders and recent emails" do
    get settings_email_connections_path

    assert_response :success
    assert_includes response.body, "admin@example.com"
    assert_includes response.body, "alerts@bank.example"
    assert_includes response.body, "Card purchase RM 23.50"
  end

  test "shows the five latest emails with a link to all of them" do
    6.times { |i| @connection.email_messages.create!(message_id: "<extra-#{i}@bank.example>", sender: "alerts@bank.example", subject: "Extra #{i}", status: "skipped") }

    get settings_email_connections_path

    assert_response :success
    assert_includes response.body, "Extra 5"
    assert_not_includes response.body, "Card purchase RM 23.50"
    assert_includes response.body, emails_settings_email_connection_path(@connection)
  end

  test "lists every email of a mailbox ten per page" do
    11.times { |i| @connection.email_messages.create!(message_id: "<page-#{i}@bank.example>", sender: "alerts@bank.example", subject: "Paged #{i}", status: "skipped") }

    get emails_settings_email_connection_path(@connection)
    assert_response :success
    assert_includes response.body, "Paged 10"
    assert_not_includes response.body, "Card purchase RM 23.50"

    get emails_settings_email_connection_path(@connection, page: 2)
    assert_response :success
    assert_includes response.body, "Card purchase RM 23.50"
  end

  test "cannot list another user's emails" do
    member = users(:family_member)
    member.update!(preferences: (member.preferences || {}).merge("preview_features_enabled" => true))
    sign_in member

    get emails_settings_email_connection_path(@connection)

    assert_response :not_found
  end

  test "shows an empty state without mailboxes" do
    @connection.destroy!

    get settings_email_connections_path

    assert_response :success
    assert_includes response.body, "No mailboxes connected"
  end

  test "pauses and resumes a mailbox, stopping and starting the Gmail watch" do
    EmailConnection.any_instance.expects(:stop_watch!)
    EmailConnection.any_instance.expects(:start_watch!)

    patch settings_email_connection_path(@connection), params: { email_connection: { enabled: "false" } }
    assert_redirected_to settings_email_connections_path
    assert_not @connection.reload.enabled?

    patch settings_email_connection_path(@connection), params: { email_connection: { enabled: "true" } }
    assert @connection.reload.enabled?
  end

  test "keeps a mailbox paused when Gmail refuses to resume" do
    @connection.update!(enabled: false)
    EmailConnection.any_instance.stubs(:start_watch!).raises(EmailConnection::Gmail::AuthError, "invalid_grant")

    patch settings_email_connection_path(@connection), params: { email_connection: { enabled: "true" } }

    assert_redirected_to settings_email_connections_path
    assert_not @connection.reload.enabled?
  end

  test "connect sends the user to Google with a state" do
    with_env_overrides(GMAIL_ENV) do
      get new_settings_email_connection_path
    end

    assert_response :redirect
    assert_match %r{\Ahttps://accounts\.google\.com/}, response.location
    assert_equal session[:gmail_oauth_state], Rack::Utils.parse_query(URI.parse(response.location).query)["state"]
  end

  test "the callback links the mailbox when the state matches" do
    with_env_overrides(GMAIL_ENV) { get new_settings_email_connection_path }
    state = session[:gmail_oauth_state]
    EmailConnection.expects(:connect_gmail!)
      .with(user: @user, code: "the-code", redirect_uri: gmail_callback_settings_email_connections_url)
      .returns(@connection)

    get gmail_callback_settings_email_connections_path, params: { state: state, code: "the-code" }

    assert_redirected_to settings_email_connections_path
    assert_nil session[:gmail_oauth_state], "a state is single use"
  end

  test "the callback rejects a forged state" do
    with_env_overrides(GMAIL_ENV) { get new_settings_email_connection_path }
    EmailConnection.expects(:connect_gmail!).never

    get gmail_callback_settings_email_connections_path, params: { state: "forged", code: "the-code" }

    assert_redirected_to settings_email_connections_path
    assert_equal I18n.t("settings.email_connections.gmail_callback.invalid_state"), flash[:alert]
  end

  test "disconnects a mailbox and its senders" do
    EmailConnection::Gmail.any_instance.expects(:revoke)

    assert_difference [ "EmailConnection.count", "EmailSender.count" ], -1 do
      delete settings_email_connection_path(@connection)
    end
    assert_redirected_to settings_email_connections_path
  end

  test "cannot touch another user's mailbox" do
    member = users(:family_member)
    member.update!(preferences: (member.preferences || {}).merge("preview_features_enabled" => true))
    sign_in member

    delete settings_email_connection_path(@connection)

    assert_response :not_found
    assert EmailConnection.exists?(@connection.id)
  end
end
