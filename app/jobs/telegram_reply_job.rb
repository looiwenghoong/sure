class TelegramReplyJob < ApplicationJob
  queue_as :high_priority

  # Failures that will repeat (the user blocked the bot, a malformed message)
  # are logged, not retried. Declared before retry_on because handlers are
  # matched last-declared first and TransientError is a Bot::Error.
  discard_on TelegramConnection::Bot::Error do |job, error|
    chat = job.arguments.first
    DebugLogEntry.capture(
      category: "assistant",
      level: "error",
      message: "Telegram reply could not be delivered",
      source: "telegram.reply",
      provider_key: "telegram",
      user: chat.user,
      metadata: { chat_id: chat.id, error_class: error.class.name, error: error.message }
    )
  end

  retry_on TelegramConnection::Bot::TransientError, attempts: 3, wait: :polynomially_longer

  def perform(chat)
    chat.user.telegram_connection&.deliver_reply(chat)
  end
end
