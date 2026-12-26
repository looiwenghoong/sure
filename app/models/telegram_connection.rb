# Links a Sure user to the Telegram account they talk to the assistant bot
# from. For private chats Telegram's chat id is the user's id, so the id from
# a verified Telegram login is the chat the bot replies to.
class TelegramConnection < ApplicationRecord
  belongs_to :user
  has_many :push_deliveries, as: :subscription, dependent: :destroy

  validates :telegram_chat_id, :linked_at, presence: true

  scope :daily_summary_enabled, -> { where(daily_summary_enabled: true) }

  # A wall-clock time in the family's zone; Rails would otherwise shift it to UTC on save.
  self.skip_time_zone_conversion_for_attributes = [ :daily_summary_time ]

  # Telegram is one endless conversation, but each LLM request should only
  # carry recent context: a quiet spell or a long chat starts a fresh Sure chat.
  # Older chats stay visible in the web app.
  DEFAULT_IDLE_ROLLOVER_HOURS = 6
  MAX_CHAT_MESSAGES = 40

  def self.idle_rollover
    hours = ENV["TELEGRAM_CHAT_IDLE_HOURS"].to_f
    (hours.positive? ? hours : DEFAULT_IDLE_ROLLOVER_HOURS).hours
  end

  # Links (or re-links) the user to this Telegram account. Raises
  # ActiveRecord::RecordNotUnique if the Telegram account belongs to another user.
  def self.link!(user:, telegram_id:, username:)
    connection = find_or_initialize_by(user: user)
    connection.update!(telegram_chat_id: telegram_id, telegram_username: username, linked_at: Time.current)
    connection
  end

  def self.linked_elsewhere?(user:, telegram_id:)
    where(telegram_chat_id: telegram_id).where.not(user: user).exists?
  end

  def latest_chat
    user.chats.telegram.order(created_at: :desc).first
  end

  # The chat the next message continues, or nil when it should start a new one.
  def active_chat
    chat = latest_chat
    chat unless chat.nil? || stale?(chat)
  end

  # Sends the outcome of the chat's latest assistant turn back to Telegram.
  def deliver_reply(chat, bot: Bot.new)
    text = if chat.error.present?
      chat.presentable_error_message
    else
      last = chat.conversation_messages.ordered.last
      last.content if last&.role == "assistant" && last.complete?
    end

    if text.present?
      bot.send_markdown(telegram_chat_id, text)
    else
      bot.send_text(telegram_chat_id, I18n.t("telegram.replies.no_reply", locale: locale))
    end
  end

  def locale
    user.locale.presence || I18n.default_locale
  end

  # Due once per local day, from the chosen time onward, so a missed tick still sends.
  def daily_summary_due?(now = Time.current)
    local = now.in_time_zone(user.family.resolved_time_zone)
    daily_summary_enabled? && user.active? && daily_summary_sent_on != local.to_date &&
      local.strftime("%H:%M") >= daily_summary_time.strftime("%H:%M")
  end

  # Marked sent before delivery so a failing chat isn't retried every tick.
  def send_daily_summary(now = Time.current, bot: Bot.new)
    date = user.family.local_date(now)
    update!(daily_summary_sent_on: date)
    totals = IncomeStatement.new(user.family, user: user).totals_for(Period.custom(start_date: date, end_date: date))
    bot.send_text(telegram_chat_id, I18n.t(
      "telegram.replies.daily_summary", locale:,
      date: I18n.l(date, format: :long, locale:),
      spent: totals.expense_money.format, received: totals.income_money.format
    ))
  end

  # The Telegram adapter for PushDelivery. Unlike a lock-screen push, the chat
  # is private to the user, so it carries the insight itself.
  def self.channel_ready?
    Bot.configured?
  end

  def eligible?
    insight_alerts_enabled? && user.active?
  end

  def deliver(delivery, bot: Bot.new)
    insight = delivery.insight
    return :skipped unless insight

    bot.send_markdown(telegram_chat_id, I18n.t("telegram.replies.new_insight", locale:, title: insight.title, body: insight.body))
    :accepted
  rescue Bot::TransientError => e
    raise PushDelivery::TransientError, e.message
  rescue Bot::Error => e
    # Never :gone, which would destroy the connection: a blocked bot or a
    # deleted chat is fixed by the user, not by unlinking them.
    DebugLogEntry.capture(
      category: "telegram", level: "error", message: "Telegram insight alert could not be delivered",
      source: "telegram.insight_alert", provider_key: "telegram", user: user,
      metadata: { insight_id: insight.id, error_class: e.class.name, error: e.message }
    )
    :rejected
  end

  private
    def stale?(chat)
      last_activity = chat.messages.maximum(:created_at) || chat.created_at
      last_activity < self.class.idle_rollover.ago || chat.conversation_messages.count >= MAX_CHAT_MESSAGES
    end
end
