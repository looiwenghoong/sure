require "test_helper"

class EmailConnection::GmailSyncTest < ActiveSupport::TestCase
  setup do
    @connection = email_connections(:gmail)
    @connection.update!(history_id: "100", last_synced_at: 1.hour.ago)
    @gmail = mock("gmail")
    @connection.stubs(:gmail).returns(@gmail)
  end

  test "keeps new mail from watched senders and advances the history" do
    @gmail.expects(:history).with(start_history_id: "100", page_token: nil)
      .returns({ "history" => [ added("m1"), added("m2") ], "nextPageToken" => "p2" })
    @gmail.expects(:history).with(start_history_id: "100", page_token: "p2")
      .returns({ "history" => [ added("m2") ], "historyId" => "130" })
    @gmail.expects(:message).with("m1", format: "metadata", headers: %w[From Subject])
      .returns(metadata(from: "Bank Alerts <Alerts@Bank.Example>", subject: "Card purchase RM 9.90"))
    @gmail.expects(:message).with("m2", format: "metadata", headers: %w[From Subject])
      .returns(metadata(from: "friend@example.com", subject: "Lunch?"))

    assert_difference "EmailMessage.count", 1 do
      sync
    end

    message = @connection.email_messages.find_by!(message_id: "m1")
    assert message.pending?
    assert_equal "alerts@bank.example", message.sender
    assert_equal "Card purchase RM 9.90", message.subject
    assert_equal "130", @connection.reload.history_id
    assert_not EmailMessage.exists?(message_id: "m2"), "mail from other senders is never stored"
  end

  test "skips messages it already has" do
    seen = email_messages(:recorded).message_id
    @gmail.stubs(:history).returns({ "history" => [ added(seen) ], "historyId" => "110" })
    @gmail.expects(:message).never

    sync

    assert_equal "110", @connection.reload.history_id
  end

  test "reads nothing past the history when no sender is watched" do
    @connection.email_senders.update_all(enabled: false)
    @gmail.stubs(:history).returns({ "history" => [ added("m1") ], "historyId" => "110" })
    @gmail.expects(:message).never

    sync

    assert_equal "110", @connection.reload.history_id
  end

  test "falls back to recent inbox mail when the history expired" do
    @gmail.stubs(:history).raises(EmailConnection::Gmail::NotFoundError, "gone")
    @gmail.expects(:profile).returns({ "historyId" => "500" })
    @gmail.expects(:inbox_message_ids).with(max: EmailConnection::GmailSync::FULL_SYNC_LIMIT)
      .returns({ "messages" => [ { "id" => "new" }, { "id" => "old" } ] })
    @gmail.stubs(:message).with("new", anything).returns(metadata(from: "alerts@bank.example", subject: "New"))
    @gmail.stubs(:message).with("old", anything).returns(metadata(from: "alerts@bank.example", subject: "Old", at: 2.days.ago))

    sync

    assert EmailMessage.exists?(message_id: "new")
    assert_not EmailMessage.exists?(message_id: "old"), "mail from before the last sync is not imported"
    assert_equal "500", @connection.reload.history_id
  end

  test "does nothing for a paused mailbox" do
    @connection.update!(enabled: false)
    @gmail.expects(:history).never

    sync
  end

  test "lost access marks the mailbox for reconnecting" do
    @gmail.stubs(:history).raises(EmailConnection::Gmail::AuthError, "invalid_grant")

    sync

    assert_equal :needs_reconnect, @connection.reload.status
  end

  test "transient failures are raised for the job to retry" do
    @gmail.stubs(:history).raises(EmailConnection::Gmail::TransientError, "down")

    assert_raises(EmailConnection::Gmail::TransientError) { sync }
    assert_equal "100", @connection.reload.history_id
  end

  private
    def sync
      EmailConnection::GmailSync.new(@connection).run
    end

    def added(id)
      { "messagesAdded" => [ { "message" => { "id" => id } } ] }
    end

    def metadata(from:, subject:, at: Time.current)
      {
        "internalDate" => (at.to_i * 1000).to_s,
        "payload" => { "headers" => [ { "name" => "From", "value" => from }, { "name" => "Subject", "value" => subject } ] }
      }
    end
end
