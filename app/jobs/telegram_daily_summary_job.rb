# Sends the daily spending and income summary to Telegram users who turned it
# on, once their chosen local time has passed.
class TelegramDailySummaryJob < ApplicationJob
  queue_as :scheduled

  def perform
    return unless TelegramConnection::Bot.configured?

    TelegramConnection.daily_summary_enabled.includes(user: :family).find_each do |connection|
      connection.send_daily_summary if connection.daily_summary_due?
    rescue TelegramConnection::Bot::Error => error
      DebugLogEntry.capture(
        category: "telegram",
        level: "error",
        message: "Telegram daily summary could not be delivered",
        source: "telegram.daily_summary",
        provider_key: "telegram",
        user: connection.user,
        metadata: { error_class: error.class.name, error: error.message }
      )
    end
  end
end
