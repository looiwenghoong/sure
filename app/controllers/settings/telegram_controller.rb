class Settings::TelegramController < ApplicationController
  layout "settings"

  before_action :require_preview_features!

  def show
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.telegram"), nil ]
    ]
    @configured = TelegramConnection::Bot.configured?
    @connection = Current.user.telegram_connection
    @bot_username = TelegramConnection::Bot.username
  end

  def update
    connection = Current.user.telegram_connection
    return redirect_to settings_telegram_path unless connection

    connection.update!(params.require(:telegram_connection).permit(:daily_summary_enabled, :daily_summary_time, :insight_alerts_enabled))
    redirect_to settings_telegram_path, notice: t(".updated")
  end

  def destroy
    Current.user.telegram_connection&.destroy!
    redirect_to settings_telegram_path, notice: t(".disconnected")
  end
end
