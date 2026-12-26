# Tells each family member on Telegram who can see a bill that this cycle of
# it was paid, whether the payment was matched, confirmed or marked by hand.
class BillPaidNoticeJob < ApplicationJob
  queue_as :high_priority

  def perform(occurrence)
    return unless occurrence.paid? && TelegramConnection::Bot.configured?

    series = occurrence.recurring_transaction
    paid = Money.new(occurrence.allocations.confirmed.sum(:allocated_amount), occurrence.currency)

    TelegramConnection.joins(:user).where(users: { family_id: occurrence.family_id }).includes(:user).find_each do |telegram|
      next unless telegram.user.active? && RecurringTransaction.bills.accessible_by(telegram.user).exists?(series.id)

      locale = telegram.locale
      TelegramConnection::Bot.new.send_text(telegram.telegram_chat_id, I18n.t(
        "telegram.replies.bill_paid", locale:, name: series.display_name, amount: paid.format,
        due: I18n.l(occurrence.due_on, format: :long, locale:)
      ))
    rescue TelegramConnection::Bot::Error => error
      # Logged, not retried: a retry would resend to the members already told.
      DebugLogEntry.capture(
        category: "telegram", level: "error", message: "Telegram bill paid notice could not be delivered",
        source: "telegram.bill_paid", provider_key: "telegram", user: telegram.user,
        metadata: { recurring_occurrence_id: occurrence.id, error_class: error.class.name, error: error.message }
      )
    end
  end
end
