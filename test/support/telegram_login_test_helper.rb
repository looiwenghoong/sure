module TelegramLoginTestHelper
  TELEGRAM_ENV = { "TELEGRAM_BOT_TOKEN" => "123:token", "TELEGRAM_BOT_USERNAME" => "sure_bot", "TELEGRAM_WEBHOOK_SECRET" => "hook-secret" }.freeze

  # Mini App initData signed the way Telegram documents it, computed
  # independently of TelegramConnection::Login.
  def signed_telegram_init_data(id: 777, username: "bob", auth_date: Time.current.to_i, token: TELEGRAM_ENV["TELEGRAM_BOT_TOKEN"], tamper: {})
    user = { id: id, first_name: "Bob", username: username }.compact.to_json
    fields = { "auth_date" => auth_date.to_s, "query_id" => "AAH", "user" => user }
    check = fields.sort.map { |k, v| "#{k}=#{v}" }.join("\n")
    secret = OpenSSL::HMAC.digest("SHA256", "WebAppData", token)
    URI.encode_www_form(fields.merge("hash" => OpenSSL::HMAC.hexdigest("SHA256", secret, check)).merge(tamper))
  end
end
