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

  def destroy
    Current.user.telegram_connection&.destroy!
    redirect_to settings_telegram_path, notice: t(".disconnected")
  end
end
