# Links a Sure user to the Telegram account they talk to the assistant bot
# from. For private chats Telegram's chat id is the user's id, so the id from
# a verified Telegram login is the chat the bot replies to.
class TelegramConnection < ApplicationRecord
  belongs_to :user

  validates :telegram_chat_id, :linked_at, presence: true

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

  private
    def stale?(chat)
      last_activity = chat.messages.maximum(:created_at) || chat.created_at
      last_activity < self.class.idle_rollover.ago || chat.conversation_messages.count >= MAX_CHAT_MESSAGES
    end
end
