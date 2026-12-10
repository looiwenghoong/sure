class EmailImportJob < ApplicationJob
  queue_as :medium_priority
  sidekiq_options lock: :until_executed, on_conflict: :log

  retry_on EmailConnection::Gmail::TransientError, wait: :polynomially_longer, attempts: 5

  def perform(email)
    email.import!
  end
end
