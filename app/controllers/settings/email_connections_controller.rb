class Settings::EmailConnectionsController < ApplicationController
  layout "settings"

  before_action :require_preview_features!
  before_action :set_connection, only: %i[emails update destroy]

  RECENT_MESSAGES = 5
  MESSAGES_PER_PAGE = 10

  def index
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.email_connections"), nil ]
    ]
    @gmail_configured = EmailConnection::Gmail.configured?
    @connections = Current.user.email_connections.includes(email_senders: :account).order(:created_at)
    @accounts = Current.family.accounts.writable_by(Current.user).visible.alphabetically
  end

  # Every email Sure has seen from this mailbox's watched senders, newest first.
  def emails
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.email_connections"), settings_email_connections_path ],
      [ @connection.email_address, nil ]
    ]
    @pagy, @messages = pagy(@connection.email_messages.recent, limit: safe_per_page(MESSAGES_PER_PAGE))
  end

  # Sends the user to Google's consent screen.
  def new
    return redirect_to settings_email_connections_path, alert: t(".not_configured") unless EmailConnection::Gmail.configured?

    session[:gmail_oauth_state] = SecureRandom.hex(24)
    redirect_to EmailConnection::Gmail.authorize_url(redirect_uri: gmail_callback_settings_email_connections_url, state: session[:gmail_oauth_state]),
      allow_other_host: true
  end

  def gmail_callback
    expected_state = session.delete(:gmail_oauth_state)
    unless expected_state.present? && ActiveSupport::SecurityUtils.secure_compare(params[:state].to_s, expected_state)
      return redirect_to settings_email_connections_path, alert: t(".invalid_state")
    end
    # The user declined on Google's consent screen.
    return redirect_to settings_email_connections_path, alert: t(".declined") if params[:code].blank?

    connection = EmailConnection.connect_gmail!(user: Current.user, code: params[:code], redirect_uri: gmail_callback_settings_email_connections_url)
    redirect_to settings_email_connections_path, notice: t(".connected", email: connection.email_address)
  rescue EmailConnection::Gmail::Error => e
    DebugLogEntry.capture(
      category: "email_import",
      level: "error",
      message: e.message,
      source: self.class.name,
      provider_key: "gmail",
      user: Current.user,
      family: Current.family,
      metadata: { step: "connect", error_class: e.class.name }
    )
    redirect_to settings_email_connections_path, alert: t(".failed")
  end

  def update
    enabled = ActiveModel::Type::Boolean.new.cast(params.require(:email_connection)[:enabled])
    enabled ? @connection.start_watch! : @connection.stop_watch!
    @connection.update!(enabled: enabled)

    redirect_to settings_email_connections_path,
      notice: t(enabled ? ".resumed" : ".paused", email: @connection.email_address)
  rescue EmailConnection::Gmail::Error
    redirect_to settings_email_connections_path, alert: t(".failed", email: @connection.email_address)
  end

  def destroy
    @connection.disconnect!
    redirect_to settings_email_connections_path, notice: t(".disconnected", email: @connection.email_address)
  end

  private
    def set_connection
      @connection = Current.user.email_connections.find(params[:id])
    end
end
