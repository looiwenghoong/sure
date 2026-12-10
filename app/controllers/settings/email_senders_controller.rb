class Settings::EmailSendersController < ApplicationController
  layout "settings"

  before_action :require_preview_features!
  before_action :set_connection
  before_action :set_sender, only: %i[update destroy]

  NO_NUMBER = "none".freeze
  OUTSIDE_SURE = "outside".freeze

  # Renders into the sender search frame on the settings page.
  def search
    @senders = @connection.find_senders(params[:q])
  rescue EmailConnection::Gmail::Error
    @senders = nil
  end

  # Finds the cards in the sender's recent emails so each can be given an
  # account at once.
  def new
    @sender = @connection.email_senders.new(pattern: params[:pattern].to_s)
    @sender.validate
    if @sender.errors.include?(:pattern)
      return redirect_to settings_email_connections_path, alert: @sender.errors.full_messages_for(:pattern).to_sentence
    end

    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.email_connections"), settings_email_connections_path ],
      [ @sender.pattern, nil ]
    ]
    @accounts = Current.family.accounts.writable_by(Current.user).visible.alphabetically
    @routes = @connection.email_senders.where(pattern: @sender.pattern).index_by(&:account_last4)
    @cards = begin
      @connection.find_cards(@sender.pattern)
    rescue EmailConnection::Gmail::Error
      nil
    end

    # Cards found, then cards already routed but not seen lately, then the
    # row for emails without a number.
    found = Array(@cards&.cards).index_by(&:last4)
    @rows = (found.keys | @routes.keys.compact).map { |last4| [ last4, found[last4] ] } << [ nil, nil ]

    payees = @connection.email_payees.where(pattern: @sender.pattern).index_by(&:last4)
    found_payees = Array(@cards&.payees).index_by(&:last4)
    @payee_rows = (found_payees.keys | payees.keys).map { |last4| [ last4, found_payees[last4], payees[last4] ] }
  end

  # Saves one route per card chosen, as routes[<last4 or "none">] = account id.
  # Rows left blank are not changed.
  def create
    pattern = params.require(:pattern)
    chosen = params.fetch(:routes, {}).to_unsafe_h.select { |_, account_id| account_id.present? }
    return redirect_to settings_email_connections_path, alert: t(".none_chosen") if chosen.empty?

    EmailSender.transaction do
      chosen.each do |last4, account_id|
        route = @connection.email_senders.find_or_initialize_by(pattern: pattern, account_last4: last4 == NO_NUMBER ? nil : last4)
        route.update!(account_id: account_id, enabled: true)
      end
      save_payees(pattern)
    end

    redirect_to settings_email_connections_path, notice: t(".added", pattern: pattern.strip.downcase)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to settings_email_connections_path, alert: e.record.errors.full_messages.to_sentence
  end

  def update
    @sender.update!(params.require(:email_sender).permit(:enabled))
    redirect_to settings_email_connections_path
  end

  def destroy
    @sender.destroy!
    redirect_to settings_email_connections_path, notice: t(".removed", pattern: @sender.label)
  end

  private
    def set_connection
      @connection = Current.user.email_connections.find(params[:email_connection_id])
    end

    # payees[<last4>] = account id, OUTSIDE_SURE, or blank to count money
    # sent there as spending again.
    def save_payees(pattern)
      params.fetch(:payees, {}).to_unsafe_h.each do |last4, choice|
        payee = @connection.email_payees.find_or_initialize_by(pattern: pattern.strip.downcase, last4: last4)
        next payee.destroy! if choice.blank?

        payee.update!(account_id: choice == OUTSIDE_SURE ? nil : choice)
      end
    end

    def set_sender
      @sender = @connection.email_senders.find(params[:id])
    end
end
