class GmailSyncJob < ApplicationJob
  queue_as :high_priority

  retry_on EmailConnection::Gmail::TransientError, wait: :polynomially_longer, attempts: 5

  def perform(connection)
    EmailConnection::GmailSync.new(connection).run
  end
end
