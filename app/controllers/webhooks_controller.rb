class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token
  skip_authentication

  def plaid
    webhook_body = request.body.read
    plaid_verification_header = request.headers["Plaid-Verification"]

    client = Provider::Registry.plaid_provider_for_region(:us)

    client.validate_webhook!(plaid_verification_header, webhook_body)

    PlaidItem::WebhookProcessor.new(webhook_body).process

    render json: { received: true }, status: :ok
  rescue => error
    Sentry.capture_exception(error)
    Rails.logger.error("Webhook error: #{error.class} - #{error.message}")
    render json: { error: "Invalid webhook" }, status: :bad_request
  end

  def plaid_eu
    webhook_body = request.body.read
    plaid_verification_header = request.headers["Plaid-Verification"]

    client = Provider::Registry.plaid_provider_for_region(:eu)

    client.validate_webhook!(plaid_verification_header, webhook_body)

    PlaidItem::WebhookProcessor.new(webhook_body).process

    render json: { received: true }, status: :ok
  rescue => error
    Sentry.capture_exception(error)
    Rails.logger.error("Webhook error: #{error.class} - #{error.message}")
    render json: { error: "Invalid webhook" }, status: :bad_request
  end

  # Telegram signs nothing; it echoes the secret_token given to setWebhook in
  # this header. The update is handled in a job so Telegram gets its 200 fast
  # and does not redeliver.
  def telegram
    unless TelegramConnection::Bot.valid_webhook_secret?(request.headers["X-Telegram-Bot-Api-Secret-Token"])
      head :unauthorized
      return
    end

    TelegramUpdateJob.perform_later(request.raw_post, telegram_link_url)
    head :ok
  end

  # Gmail pushes only "something changed in this mailbox"; the sync job reads
  # what. Any 2xx acknowledges the push, so unknown mailboxes are acked too.
  def gmail
    audience = EmailConnection::Gmail.push_audience || webhooks_gmail_url
    unless EmailConnection::Gmail.valid_push?(request.authorization, audience: audience)
      head :unauthorized
      return
    end

    address = EmailConnection::Gmail.push_email_address(request.raw_post)
    if address
      EmailConnection.gmail.listening.where(email_address: address).find_each do |connection|
        GmailSyncJob.perform_later(connection)
      end
    end
    head :no_content
  end

  def stripe
    stripe_provider = Provider::Registry.get_provider(:stripe)

    begin
      webhook_body = request.body.read
      sig_header = request.env["HTTP_STRIPE_SIGNATURE"]

      stripe_provider.process_webhook_later(webhook_body, sig_header)

      head :ok
    rescue JSON::ParserError => error
      Sentry.capture_exception(error)
      Rails.logger.error "JSON parser error: #{error.message}"
      head :bad_request
    rescue Stripe::SignatureVerificationError => error
      Sentry.capture_exception(error)
      Rails.logger.error "Stripe signature verification error: #{error.message}"
      head :bad_request
    end
  end
end
