# Verifies the initData Telegram gives a Mini App opened from the bot
# (https://core.telegram.org/bots/webapps#validating-data-received-via-the-mini-app).
# Telegram signs it with a key derived from the bot token, so a valid hash
# proves which Telegram account opened the app.
class TelegramConnection::Login
  # Telegram signs when the Mini App opens, so this only bounds open → confirm.
  # The button itself never expires. Kept short so a leaked initData can't be
  # replayed much later.
  MAX_AGE = 15.minutes

  attr_reader :init_data, :id, :username, :first_name

  def self.verify(init_data)
    new(init_data).then { |login| login if login.valid? }
  end

  def initialize(init_data)
    @init_data = init_data.to_s
    @fields = URI.decode_www_form(@init_data).to_h
    user = JSON.parse(@fields["user"].to_s)
    user = {} unless user.is_a?(Hash)
    @id = user["id"].to_i
    @username = user["username"].presence
    @first_name = user["first_name"].presence
  rescue ArgumentError, JSON::ParserError
    @fields = {}
    @id = 0
  end

  def valid?
    token = TelegramConnection::Bot.token
    hash = @fields["hash"].to_s
    return false if token.blank? || hash.blank? || id <= 0

    auth_date = Time.zone.at(@fields["auth_date"].to_i)
    return false unless auth_date.between?(MAX_AGE.ago, 1.minute.from_now)

    ActiveSupport::SecurityUtils.secure_compare(signature(token), hash)
  end

  def display_name
    username.present? ? "@#{username}" : first_name.presence || id.to_s
  end

  private
    def signature(token)
      check_string = @fields.except("hash").sort.map { |key, value| "#{key}=#{value}" }.join("\n")
      secret = OpenSSL::HMAC.digest("SHA256", "WebAppData", token)
      OpenSSL::HMAC.hexdigest("SHA256", secret, check_string)
    end
end
