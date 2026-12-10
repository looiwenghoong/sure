# Tells the user on Telegram, when they've linked it, that an alert email
# became a transaction.
class EmailRecordedNoticeJob < ApplicationJob
  queue_as :high_priority

  # Declared before retry_on: handlers match last-declared first, and
  # TransientError is a Bot::Error.
  discard_on TelegramConnection::Bot::Error do |job, error|
    email = job.arguments.first
    DebugLogEntry.capture(
      category: "email_import",
      level: "error",
      message: "Telegram notice could not be delivered",
      source: "telegram.email_notice",
      provider_key: "telegram",
      user: email.email_connection.user,
      metadata: { email_message_id: email.id, error_class: error.class.name, error: error.message }
    )
  end

  retry_on TelegramConnection::Bot::TransientError, attempts: 3, wait: :polynomially_longer

  def perform(email)
    telegram = email.email_connection.user.telegram_connection
    entry = email.entry
    return unless telegram && entry && email.recorded? && TelegramConnection::Bot.configured?

    text = I18n.t(
      "telegram.replies.email_recorded.#{entry.amount.negative? ? "income" : "expense"}",
      locale: telegram.locale, amount: entry.amount_money.abs.format, name: entry.name, account: entry.account.name,
      category: entry.transaction&.category&.name || I18n.t("models.category.uncategorized", locale: telegram.locale)
    )
    TelegramConnection::Bot.new.send_text(telegram.telegram_chat_id, text)
  end
end
