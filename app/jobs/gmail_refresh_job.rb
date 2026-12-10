# Renews Gmail watches before they lapse (Google ends them after 7 days) and
# syncs every mailbox, catching pushes Pub/Sub dropped.
class GmailRefreshJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  RENEW_WITHIN = 1.day

  def perform
    return unless EmailConnection::Gmail.configured?

    EmailConnection.gmail.listening.find_each do |connection|
      if connection.watch_expires_at.nil? || connection.watch_expires_at < RENEW_WITHIN.from_now
        begin
          connection.start_watch!
        rescue EmailConnection::Gmail::Error
          # Logged by start_watch!; the sync below still runs, or no-ops if access was lost.
        end
      end
      GmailSyncJob.perform_later(connection)
      # Emails left waiting, e.g. while AI was off, get another try.
      connection.email_messages.pending.where(created_at: ..1.hour.ago).find_each { EmailImportJob.perform_later(_1) }
    end
  end
end
