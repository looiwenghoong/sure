# Links a Telegram account from the bot's "Connect" Mini App button. Telegram
# signs the opening account's data and the user signs in to Sure. Signing in
# from the Mini App links straight away; an already signed-in user confirms.
class TelegramLinksController < ApplicationController
  PENDING_COOKIE = :telegram_link_pending
  layout "auth"

  # Signed-out visitors get a sign-in prompt instead of a bare redirect, so
  # they know to come back to Telegram afterwards.
  skip_authentication only: %i[show sign_in]
  before_action :set_login
  # The CSP script nonce is the session id, which a first-time visitor (such as
  # Telegram's in-app browser) only gets once the session is loaded. Without it
  # the page's scripts are blocked. update({}) loads it without storing data.
  before_action -> { session.update({}) }, only: :show

  def show
    Current.session ||= find_session_by_cookie
    @bot_username = TelegramConnection::Bot.username
    # Read once and clear, so a stale cookie can't keep redirecting a signed-in user.
    pending_init_data = cookies.signed[PENDING_COOKIE]
    cookies.delete(PENDING_COOKIE) if Current.user

    if params[:status] == "linked"
      render :linked
    elsif params[:init_data].blank?
      # Telegram passes initData in the URL fragment; the launch page moves it
      # into the query so it reaches the server.
      render :launch
    elsif @login.nil?
      render :invalid, status: :unprocessable_entity
    elsif Current.user.nil?
      render :sign_in
    elsif TelegramConnection.linked_elsewhere?(user: Current.user, telegram_id: @login.id)
      render :linked_elsewhere, status: :conflict
    elsif pending_init_data.present? && ActiveSupport::SecurityUtils.secure_compare(pending_init_data, @login.init_data)
      # Only this page sets the signed cookie, so the sign-in that just
      # happened was for this Telegram account: no extra confirm needed.
      complete_link
    end
  end

  # The user's click on "Sign in" (CSRF-protected, on a page naming the
  # Telegram account) is their confirmation. A GET never sets this, so a
  # crafted link can't make a later, unrelated sign-in link someone's account.
  # Every sign-in path resets the session and lands on root, where
  # ApplicationController#resume_telegram_link sends the user back here.
  def sign_in
    return redirect_to(telegram_link_path) if @login.nil?

    cookies.signed[PENDING_COOKIE] = { value: @login.init_data, expires: TelegramConnection::Login::MAX_AGE.from_now, httponly: true }
    redirect_to new_session_path
  end

  def create
    return redirect_to(telegram_link_path, alert: t(".invalid")) if @login.nil?
    return redirect_to(root_path, alert: t(".linked_elsewhere")) if TelegramConnection.linked_elsewhere?(user: Current.user, telegram_id: @login.id)

    complete_link
  end

  private
    def complete_link
      connection = TelegramConnection.link!(user: Current.user, telegram_id: @login.id, username: @login.username)
      announce(connection)
      redirect_to telegram_link_path(status: "linked")
    rescue ActiveRecord::RecordNotUnique
      redirect_to root_path, alert: t("telegram_links.create.linked_elsewhere")
    end

    def set_login
      @login = TelegramConnection::Login.verify(params[:init_data].to_s)
    end

    def announce(connection)
      TelegramConnection::Bot.new.send_text(connection.telegram_chat_id, I18n.t("telegram.replies.linked", locale: connection.locale))
    rescue TelegramConnection::Bot::Error => e
      Rails.logger.warn("Telegram link confirmation not sent: #{e.message}")
    end
end
