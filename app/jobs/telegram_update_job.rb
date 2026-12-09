class TelegramUpdateJob < ApplicationJob
  queue_as :high_priority

  # Takes the raw webhook body so the job never has to serialize arbitrary
  # payload keys. login_url comes from the webhook request, so it matches the
  # public host Telegram reached.
  def perform(raw_update, login_url)
    update = JSON.parse(raw_update)
    return unless update.is_a?(Hash)

    # Telegram redelivers an update it thinks failed; handle each one once.
    return unless Rails.cache.write("telegram_update:#{update["update_id"]}", true, unless_exist: true, expires_in: 1.day)

    TelegramConnection::Update.new(update, login_url: login_url).process
  rescue JSON::ParserError
    nil
  end
end
