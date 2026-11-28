namespace :telegram do
  desc "Point the Telegram bot's webhook at this server and register its commands (APP_URL or URL=https://host)"
  task setup: :environment do
    abort "Set TELEGRAM_BOT_TOKEN, TELEGRAM_BOT_USERNAME and TELEGRAM_WEBHOOK_SECRET first." unless TelegramConnection::Bot.configured?

    base_url = (ENV["URL"].presence || ENV["APP_URL"].presence).to_s.chomp("/")
    abort "Set APP_URL, or pass URL=https://your-sure-host. Telegram only calls public HTTPS URLs." unless base_url.start_with?("https://")

    bot = TelegramConnection::Bot.new
    bot.set_webhook("#{base_url}/webhooks/telegram")
    bot.set_commands([
      { command: "new", description: "Start a new conversation" },
      { command: "help", description: "How to use this bot" },
      { command: "disconnect", description: "Unlink your Sure account" }
    ])

    puts "Telegram webhook set to #{base_url}/webhooks/telegram"
  rescue TelegramConnection::Bot::Error => e
    abort e.message
  end
end
