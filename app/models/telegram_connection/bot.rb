# Minimal Telegram Bot API client for the assistant bot.
#
# The bot token is part of every request URL, so errors raised here carry only
# Telegram's own description or the transport error class, never the URL.
class TelegramConnection::Bot
  Error = Class.new(StandardError)
  # Network failures, 5xx and 429: worth retrying.
  TransientError = Class.new(Error)

  API_HOST = "https://api.telegram.org".freeze
  MAX_MESSAGE_LENGTH = 4096
  # Below Anthropic's 5 MB per-image limit once base64-encoded.
  MAX_IMAGE_BYTES = 3_500_000
  IMAGE_TYPES = { "jpg" => "image/jpeg", "jpeg" => "image/jpeg", "png" => "image/png", "webp" => "image/webp" }.freeze

  class << self
    def configured?
      token.present? && username.present? && webhook_secret.present?
    end

    def token
      ENV["TELEGRAM_BOT_TOKEN"].presence
    end

    def username
      ENV["TELEGRAM_BOT_USERNAME"].presence&.delete_prefix("@")
    end

    def webhook_secret
      ENV["TELEGRAM_WEBHOOK_SECRET"].presence
    end

    def valid_webhook_secret?(candidate)
      return false unless configured? && candidate.present?

      ActiveSupport::SecurityUtils.secure_compare(candidate.to_s, webhook_secret)
    end
  end

  # Renders Markdown to Telegram HTML and sends it in as many messages as the
  # length limit needs.
  def send_markdown(chat_id, markdown)
    TelegramConnection::Markdown.chunks(markdown, limit: MAX_MESSAGE_LENGTH).each do |html|
      call("sendMessage", chat_id: chat_id, text: html, parse_mode: "HTML", link_preview_options: { is_disabled: true })
    end
  end

  # Downloads an image into memory for one request; it is never written anywhere.
  def download_image(file_id)
    file_path = call("getFile", file_id: file_id)["file_path"].to_s
    media_type = IMAGE_TYPES[File.extname(file_path).delete_prefix(".").downcase]
    raise Error, "Telegram file is not a supported image" unless media_type

    response = file_connection.get(file_path)
    raise TransientError, "Telegram file download failed: HTTP #{response.status}" unless response.success?
    raise Error, "Telegram image is too large" if response.body.bytesize > MAX_IMAGE_BYTES

    Assistant::ImageInput.new(media_type: media_type, data: Base64.strict_encode64(response.body))
  rescue Faraday::Error => e
    raise TransientError, "Telegram is unavailable (#{e.class})"
  end

  def send_text(chat_id, text)
    call("sendMessage", chat_id: chat_id, text: text.to_s.first(MAX_MESSAGE_LENGTH))
  end

  # Opens `url` as a Mini App, which Telegram hands signed data identifying the
  # account that opened it. Needs an HTTPS url; no BotFather setup.
  def send_login_button(chat_id, text, button_text:, url:)
    call("sendMessage", chat_id: chat_id, text: text, reply_markup: {
      inline_keyboard: [ [ { text: button_text, web_app: { url: url } } ] ]
    })
  end

  def send_typing(chat_id)
    call("sendChatAction", chat_id: chat_id, action: "typing")
  end

  def set_webhook(url)
    call("setWebhook", url: url, secret_token: self.class.webhook_secret, allowed_updates: [ "message" ], drop_pending_updates: true)
  end

  def set_commands(commands)
    call("setMyCommands", commands: commands)
  end

  private
    def call(method, payload)
      raise Error, "Telegram bot is not configured" if self.class.token.blank?

      response = connection.post(method, payload)
      body = parse(response.body)

      return body["result"] if body["ok"]

      description = body["description"].presence || "HTTP #{response.status}"
      error_class = response.status == 429 || response.status >= 500 ? TransientError : Error
      raise error_class, "Telegram #{method} failed: #{description}"
    rescue Faraday::Error => e
      raise TransientError, "Telegram is unavailable (#{e.class})"
    end

    def parse(raw)
      parsed = JSON.parse(raw.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def file_connection
      @file_connection ||= Faraday.new(url: "#{API_HOST}/file/bot#{self.class.token}/") do |faraday|
        faraday.options.open_timeout = 5
        faraday.options.timeout = 15
      end
    end

    def connection
      @connection ||= Faraday.new(url: "#{API_HOST}/bot#{self.class.token}/") do |faraday|
        faraday.request :json
        faraday.options.open_timeout = 5
        faraday.options.timeout = 15
      end
    end
end
