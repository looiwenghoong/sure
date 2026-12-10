require "test_helper"

class EmailConnectionTest < ActiveSupport::TestCase
  setup do
    @connection = email_connections(:gmail)
    @gmail = mock("gmail")
  end

  test "status reflects whether it is paused or failing" do
    assert_equal :listening, @connection.status

    @connection.last_error = "Token revoked"
    assert_equal :needs_reconnect, @connection.status

    @connection.enabled = false
    assert_equal :paused, @connection.status
  end

  test "connecting Gmail links the consenting address and starts watching" do
    EmailConnection::Gmail.expects(:exchange_code).with(code: "code", redirect_uri: "https://sure.test/cb").returns("rt")
    EmailConnection::Gmail.expects(:new).with("rt").returns(@gmail)
    @gmail.expects(:profile).returns({ "emailAddress" => "New@Example.com" })
    @gmail.expects(:watch).returns({ "historyId" => "100", "expiration" => "1765900000000" })

    connection = EmailConnection.connect_gmail!(user: users(:family_admin), code: "code", redirect_uri: "https://sure.test/cb")

    assert_equal "new@example.com", connection.email_address
    assert_equal "rt", connection.refresh_token
    assert_equal "100", connection.history_id
    assert_equal Time.zone.at(1_765_900_000), connection.watch_expires_at
  end

  test "reconnecting keeps senders and clears the error" do
    @connection.update!(last_error: "revoked", history_id: "50")
    EmailConnection::Gmail.stubs(:exchange_code).returns("rt2")
    EmailConnection::Gmail.stubs(:new).returns(@gmail)
    @gmail.stubs(:profile).returns({ "emailAddress" => @connection.email_address })
    @gmail.stubs(:watch).returns({ "historyId" => "100", "expiration" => "1765900000000" })

    assert_no_difference [ "EmailConnection.count", "EmailSender.count" ] do
      EmailConnection.connect_gmail!(user: users(:family_admin), code: "code", redirect_uri: "https://sure.test/cb")
    end

    @connection.reload
    assert_nil @connection.last_error
    assert_equal "50", @connection.history_id, "keeps reading from where it left off"
  end

  test "a revoked token marks the mailbox for reconnecting" do
    @connection.stubs(:gmail).returns(@gmail)
    @gmail.stubs(:watch).raises(EmailConnection::Gmail::AuthError, "invalid_grant")

    assert_raises(EmailConnection::Gmail::AuthError) { @connection.start_watch! }
    assert_equal :needs_reconnect, @connection.reload.status
  end

  test "disconnecting forgets the mailbox even when Google is down" do
    @connection.update!(refresh_token: "rt")
    @connection.stubs(:gmail).returns(@gmail)
    @gmail.stubs(:revoke).raises(EmailConnection::Gmail::TransientError, "down")

    @connection.disconnect!

    assert_not EmailConnection.exists?(@connection.id)
  end

  test "finds senders of matching inbox mail, busiest first" do
    message = ->(from, subject, ms) { { "internalDate" => ms, "payload" => { "headers" => [ { "name" => "From", "value" => from }, { "name" => "Subject", "value" => subject } ] } } }
    @connection.stubs(:gmail).returns(@gmail)
    @gmail.expects(:inbox_message_ids).with(max: EmailConnection::SENDER_SEARCH_LIMIT, query: "maybank").returns({ "messages" => [ { "id" => "a" }, { "id" => "b" }, { "id" => "c" }, { "id" => "d" } ] })
    @gmail.stubs(:message).with("a", anything).returns(message.("Maybank <Alerts@maybank.com>", "Old alert", "1700000000000"))
    @gmail.stubs(:message).with("b", anything).returns(message.("Maybank <alerts@maybank.com>", "New alert", "1700000100000"))
    @gmail.stubs(:message).with("c", anything).returns(message.("shop@example.com", "Receipt", "1700000000000"))
    @gmail.stubs(:message).with("d", anything).raises(EmailConnection::Gmail::NotFoundError, "gone")

    senders = @connection.find_senders(" maybank ")

    assert_equal %w[alerts@maybank.com shop@example.com], senders.map(&:address)
    assert_equal [ 2, "Maybank", "New alert" ], [ senders.first.count, senders.first.name, senders.first.subject ]
  end

  test "finds the cards a sender's recent emails mention" do
    @connection.stubs(:gmail).returns(@gmail)
    @gmail.expects(:inbox_message_ids).with(max: EmailConnection::CARD_SCAN_LIMIT, query: "from:bank.example newer_than:90d")
      .returns({ "messages" => [ { "id" => "a" }, { "id" => "b" }, { "id" => "c" } ] })
    @gmail.stubs(:raw_message).with("a").returns(Mail.new(body: "Paid with card ending 1234", date: "2026-12-01"))
    @gmail.stubs(:raw_message).with("b").returns(Mail.new(body: "From: A/C ending 1234 To: other bank A/C ending 5555", date: "2026-12-05"))
    @gmail.stubs(:raw_message).with("c").returns(Mail.new(body: "Your limit was updated", date: "2026-12-06"))

    found = @connection.find_cards("@bank.example")

    assert_equal [ 3, 1 ], [ found.emails, found.unnumbered ]
    assert_equal [ [ "1234", 2, Date.new(2026, 12, 5) ] ], found.cards.map { |card| [ card.last4, card.count, card.last_seen.to_date ] }
  end

  test "suggests transaction senders when searching without keywords" do
    @connection.stubs(:gmail).returns(@gmail)
    @gmail.expects(:inbox_message_ids).with(max: EmailConnection::SENDER_SEARCH_LIMIT, query: EmailConnection::SENDER_SUGGESTION_QUERY).returns({})

    assert_empty @connection.find_senders("")
  end
end
