require "test_helper"

class EmailConnection::GmailTest < ActiveSupport::TestCase
  GMAIL_ENV = { "GMAIL_OAUTH_CLIENT_ID" => "client-id", "GMAIL_OAUTH_CLIENT_SECRET" => "client-secret", "GMAIL_PUBSUB_TOPIC" => "projects/p/topics/t", "GMAIL_PUBSUB_PUSH_SERVICE_ACCOUNT" => "push@p.iam.gserviceaccount.com" }.freeze

  test "builds an offline consent URL" do
    with_env_overrides(GMAIL_ENV) do
      url = URI.parse(EmailConnection::Gmail.authorize_url(redirect_uri: "https://sure.test/cb", state: "abc"))
      query = Rack::Utils.parse_query(url.query)

      assert_equal "accounts.google.com", url.host
      assert_equal %w[client-id https://sure.test/cb code offline consent abc],
        query.values_at("client_id", "redirect_uri", "response_type", "access_type", "prompt", "state")
      assert_equal EmailConnection::Gmail::SCOPE, query["scope"]
    end
  end

  test "exchanges a code for the refresh token" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL)
      .with(body: hash_including("grant_type" => "authorization_code", "code" => "the-code", "client_secret" => "client-secret"))
      .to_return(status: 200, body: { access_token: "at", refresh_token: "rt" }.to_json)

    with_env_overrides(GMAIL_ENV) do
      assert_equal "rt", EmailConnection::Gmail.exchange_code(code: "the-code", redirect_uri: "https://sure.test/cb")
    end
  end

  test "watches the inbox with a refreshed access token" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL)
      .with(body: hash_including("grant_type" => "refresh_token", "refresh_token" => "rt"))
      .to_return(status: 200, body: { access_token: "at" }.to_json)
    watch = stub_request(:post, "#{EmailConnection::Gmail::API_URL}watch")
      .with(headers: { "Authorization" => "Bearer at" },
            body: { topicName: "projects/p/topics/t", labelIds: [ "INBOX" ], labelFilterBehavior: "INCLUDE" }.to_json)
      .to_return(status: 200, body: { historyId: "100", expiration: "1765900000000" }.to_json)

    with_env_overrides(GMAIL_ENV) do
      assert_equal "100", EmailConnection::Gmail.new("rt").watch["historyId"]
    end
    assert_requested watch
  end

  test "reads inbox history and message headers" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL).to_return(status: 200, body: { access_token: "at" }.to_json)
    history = stub_request(:get, "#{EmailConnection::Gmail::API_URL}history")
      .with(query: { startHistoryId: "100", labelId: "INBOX", historyTypes: "messageAdded" })
      .to_return(status: 200, body: { historyId: "120" }.to_json)
    message = stub_request(:get, "#{EmailConnection::Gmail::API_URL}messages/m1?format=metadata&metadataHeaders=From&metadataHeaders=Subject")
      .to_return(status: 200, body: { id: "m1" }.to_json)

    gmail = EmailConnection::Gmail.new("rt")
    gmail.history(start_history_id: "100")
    gmail.message("m1", format: "metadata", headers: %w[From Subject])

    assert_requested history
    assert_requested message
  end

  test "expired history is not found" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL).to_return(status: 200, body: { access_token: "at" }.to_json)
    stub_request(:get, /history/).to_return(status: 404, body: { error: { message: "Requested entity was not found." } }.to_json)

    assert_raises(EmailConnection::Gmail::NotFoundError) { EmailConnection::Gmail.new("rt").history(start_history_id: "1") }
  end

  test "accepts only pushes signed for the configured service account" do
    with_env_overrides(GMAIL_ENV) do
      Google::Auth::IDTokens.expects(:verify_oidc).with("good", aud: "https://sure.test/webhooks/gmail")
        .returns({ "email" => "push@p.iam.gserviceaccount.com", "email_verified" => true })
      assert EmailConnection::Gmail.valid_push?("Bearer good", audience: "https://sure.test/webhooks/gmail")

      Google::Auth::IDTokens.expects(:verify_oidc).returns({ "email" => "someone@else.com", "email_verified" => true })
      assert_not EmailConnection::Gmail.valid_push?("Bearer other", audience: "https://sure.test/webhooks/gmail")

      Google::Auth::IDTokens.expects(:verify_oidc).raises(Google::Auth::IDTokens::SignatureError)
      assert_not EmailConnection::Gmail.valid_push?("Bearer forged", audience: "https://sure.test/webhooks/gmail")

      assert_not EmailConnection::Gmail.valid_push?(nil, audience: "https://sure.test/webhooks/gmail")
    end
  end

  test "reads the mailbox from a push body" do
    body = { message: { data: Base64.strict_encode64({ emailAddress: "Admin@Example.com", historyId: 9 }.to_json) } }.to_json

    assert_equal "admin@example.com", EmailConnection::Gmail.push_email_address(body)
    assert_nil EmailConnection::Gmail.push_email_address("not json")
  end

  test "a revoked refresh token is an auth error" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL).to_return(status: 400, body: { error: "invalid_grant" }.to_json)

    with_env_overrides(GMAIL_ENV) do
      assert_raises(EmailConnection::Gmail::AuthError) { EmailConnection::Gmail.new("rt").profile }
    end
  end

  test "server errors are transient" do
    stub_request(:post, EmailConnection::Gmail::TOKEN_URL).to_return(status: 200, body: { access_token: "at" }.to_json)
    stub_request(:get, "#{EmailConnection::Gmail::API_URL}profile").to_return(status: 503, body: "")

    with_env_overrides(GMAIL_ENV) do
      assert_raises(EmailConnection::Gmail::TransientError) { EmailConnection::Gmail.new("rt").profile }
    end
  end

  test "trusts only Google's own verification of the From domain" do
    email = ->(auth, from = "alerts@mail.bank.example") { Mail.new("Authentication-Results: #{auth}\nFrom: #{from}\nSubject: Hi\n\nBody") }

    assert EmailConnection::Gmail.authenticated?(email.("mx.google.com; dmarc=pass (p=REJECT) header.from=mail.bank.example"))
    assert EmailConnection::Gmail.authenticated?(email.("mx.google.com; dkim=pass header.i=@bank.example header.s=s1"))
    assert_not EmailConnection::Gmail.authenticated?(email.("mx.google.com; dkim=pass header.i=@evil.example; dmarc=fail header.from=mail.bank.example"))
    assert_not EmailConnection::Gmail.authenticated?(email.("evil.example; dmarc=pass header.from=mail.bank.example"))
    assert_not EmailConnection::Gmail.authenticated?(email.("mx.google.com; dkim=pass header.i=@ank.example", "alerts@bank.example"))
    # A sender's own header sits below Google's and is ignored.
    assert_not EmailConnection::Gmail.authenticated?(email.("mx.google.com; dmarc=fail header.from=mail.bank.example\nAuthentication-Results: mx.google.com; dmarc=pass header.from=mail.bank.example"))
  end
end
