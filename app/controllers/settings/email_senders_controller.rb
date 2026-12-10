class Settings::EmailSendersController < ApplicationController
  before_action :require_preview_features!
  before_action :set_connection
  before_action :set_sender, only: %i[update destroy]

  # Renders into the sender search frame on the settings page.
  def search
    @accounts = Current.family.accounts.writable_by(Current.user).visible.alphabetically
    @senders = @connection.find_senders(params[:q])
  rescue EmailConnection::Gmail::Error
    @senders = nil
  end

  def create
    sender = @connection.email_senders.new(params.require(:email_sender).permit(:pattern, :account_id))

    if sender.save
      redirect_to settings_email_connections_path, notice: t(".added", pattern: sender.pattern)
    else
      redirect_to settings_email_connections_path, alert: sender.errors.full_messages.to_sentence
    end
  end

  def update
    @sender.update!(params.require(:email_sender).permit(:enabled))
    redirect_to settings_email_connections_path
  end

  def destroy
    @sender.destroy!
    redirect_to settings_email_connections_path, notice: t(".removed", pattern: @sender.pattern)
  end

  private
    def set_connection
      @connection = Current.user.email_connections.find(params[:email_connection_id])
    end

    def set_sender
      @sender = @connection.email_senders.find(params[:id])
    end
end
