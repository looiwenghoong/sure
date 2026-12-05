# Handles one Telegram Bot API update: linking commands and questions for
# the assistant. Questions become UserMessages in the user's Telegram chat, so
# the regular AssistantResponseJob answers them and TelegramReplyJob sends the
# answer back.
class TelegramConnection::Update
  # login_url is where the "Connect" button sends users to sign in to Sure.
  def initialize(payload, login_url:, bot: TelegramConnection::Bot.new)
    @payload = payload.is_a?(Hash) ? payload : {}
    @login_url = login_url
    @bot = bot
  end

  def process
    # Groups would expose one member's finances to everyone in them.
    return unless message && chat_id && message.dig("chat", "type") == "private"

    case parse_command
    when "/start" then start
    when "/new" then new_chat
    when "/disconnect" then disconnect
    when "/help" then reply(:help)
    else ask
    end
  end

  private
    attr_reader :payload, :bot, :login_url

    def message
      payload["message"]
    end

    def chat_id
      message.dig("chat", "id")
    end

    def text
      (message["text"] || message["caption"]).to_s.strip
    end

    # Telegram lists a photo in several sizes, largest last; an image sent "as a
    # file" arrives as a document instead.
    def image_file
      return @image_file if defined?(@image_file)

      document = message["document"]
      document = nil unless TelegramConnection::Bot::IMAGE_TYPES.value?(document&.dig("mime_type"))
      @image_file = Array(message["photo"]).last || document
    end

    def connection
      return @connection if defined?(@connection)

      @connection = TelegramConnection.includes(user: :family).find_by(telegram_chat_id: chat_id)
    end

    def parse_command
      return unless text.start_with?("/")

      text.split(/\s+/, 2).first.downcase.split("@").first
    end

    def start
      connection ? reply(:welcome_back) : prompt_login
    end

    def new_chat
      return prompt_login unless connection
      return unless usable_connection?

      @starting_new_chat = true
      text.delete_prefix("/new").strip.present? ? ask : reply(:new_chat)
    end

    def disconnect
      return prompt_login unless connection

      locale = reply_locale
      connection.destroy!
      @connection = nil
      reply(:disconnected, locale: locale)
    end

    def ask
      return prompt_login unless connection
      return unless usable_connection?

      question = text.delete_prefix("/new").strip
      return reply(:text_only) if question.blank? && image_file.nil?
      return reply(:image_too_large) if image_file && image_file["file_size"].to_i > TelegramConnection::Bot::MAX_IMAGE_BYTES

      # Checked on the latest chat, so neither /new nor a rollover can start a
      # second answer while one is still running.
      latest = connection.latest_chat
      return reply(:busy) if latest && awaiting_answer?(latest)

      chat = @starting_new_chat ? nil : connection.active_chat

      # Only Telegram's file_id is kept; the image is fetched into memory when answering.
      file_id = image_file&.dig("file_id")
      content = with_quoted_reply(file_id ? "[Photo] #{question}".strip : question)

      if chat
        UserMessage.create!(chat: chat, content: content, ai_model: Chat.default_model, telegram_file_id: file_id)
      else
        connection.user.chats.start!(content, model: nil, source: "telegram", telegram_file_id: file_id)
      end

      notify_typing
    end

    # A Telegram reply quotes an earlier message; without it, "this one" has no referent.
    def with_quoted_reply(question)
      quoted = message.dig("reply_to_message", "text").to_s.strip
      return question if quoted.blank?

      "[Replying to: \"#{quoted.truncate(500)}\"]\n\n#{question}"
    end

    # Replies with the reason and returns false when the linked user may not
    # use the assistant right now.
    def usable_connection?
      return false unless connection

      user = connection.user
      reason = if !user.active?
        :account_inactive
      elsif !user.preview_features_enabled?
        :preview_required
      elsif !user.ai_enabled? || !user.family.assistant_enabled?
        :ai_disabled
      end

      return true unless reason

      reply(reason)
      false
    end

    # A pending bubble past the response timeout belongs to a dead job; ignoring
    # it keeps a crashed worker from locking the user out for good.
    def awaiting_answer?(chat)
      chat.messages.where(type: "AssistantMessage", status: "pending")
        .where("created_at > ?", Chat.response_timeout.ago)
        .exists?
    end

    def reply_locale
      connection&.user&.locale.presence || I18n.default_locale
    end

    def reply(key, locale: reply_locale)
      bot.send_text(chat_id, I18n.t("telegram.replies.#{key}", locale: locale))
      true
    rescue TelegramConnection::Bot::Error => e
      log_delivery_failure(e)
      true
    end

    def prompt_login
      locale = I18n.default_locale
      bot.send_login_button(
        chat_id,
        I18n.t("telegram.replies.login_prompt", locale: locale),
        button_text: I18n.t("telegram.replies.login_button", locale: locale),
        url: login_url
      )
      true
    rescue TelegramConnection::Bot::Error => e
      # Usually BOT_DOMAIN_INVALID: the bot's domain isn't set in BotFather.
      log_delivery_failure(e)
      reply(:login_unavailable)
    end

    def notify_typing
      bot.send_typing(chat_id)
    rescue TelegramConnection::Bot::Error => e
      log_delivery_failure(e)
    end

    def log_delivery_failure(error)
      DebugLogEntry.capture(
        category: "assistant",
        level: "warn",
        message: "Telegram reply could not be sent",
        source: "telegram.update",
        provider_key: "telegram",
        user: connection&.user,
        metadata: { error_class: error.class.name, error: error.message }
      )
    end
end
