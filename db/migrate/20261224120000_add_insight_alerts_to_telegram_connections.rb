class AddInsightAlertsToTelegramConnections < ActiveRecord::Migration[8.1]
  def change
    add_column :telegram_connections, :insight_alerts_enabled, :boolean, null: false, default: true
  end
end
