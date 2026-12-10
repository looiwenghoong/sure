require "test_helper"

class GmailRefreshJobTest < ActiveJob::TestCase
  GMAIL_ENV = { "GMAIL_OAUTH_CLIENT_ID" => "id", "GMAIL_OAUTH_CLIENT_SECRET" => "secret", "GMAIL_PUBSUB_TOPIC" => "projects/p/topics/t", "GMAIL_PUBSUB_PUSH_SERVICE_ACCOUNT" => "push@p.iam.gserviceaccount.com" }.freeze

  setup do
    @connection = email_connections(:gmail)
  end

  test "renews a watch about to lapse and syncs the mailbox" do
    @connection.update!(watch_expires_at: 2.hours.from_now)
    EmailConnection.any_instance.expects(:start_watch!)

    with_env_overrides(GMAIL_ENV) do
      assert_enqueued_with(job: GmailSyncJob, args: [ @connection ]) { GmailRefreshJob.perform_now }
    end
  end

  test "leaves a fresh watch alone" do
    @connection.update!(watch_expires_at: 5.days.from_now)
    EmailConnection.any_instance.expects(:start_watch!).never

    with_env_overrides(GMAIL_ENV) { GmailRefreshJob.perform_now }
  end

  test "skips mailboxes that need reconnecting" do
    @connection.update!(last_error: "invalid_grant")

    with_env_overrides(GMAIL_ENV) do
      assert_no_enqueued_jobs(only: GmailSyncJob) { GmailRefreshJob.perform_now }
    end
  end
end
