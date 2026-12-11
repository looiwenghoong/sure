class AddDailySummaryToTelegramConnections < ActiveRecord::Migration[8.1]
  def change
    add_column :telegram_connections, :daily_summary_enabled, :boolean, null: false, default: false
    add_column :telegram_connections, :daily_summary_time, :time, null: false, default: "20:00"
    add_column :telegram_connections, :daily_summary_sent_on, :date
  end
end
