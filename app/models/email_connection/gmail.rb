# Minimal Google OAuth + Gmail API client for one mailbox.
#
# Endpoints and parameters follow Google's web-server OAuth guide
# (developers.google.com/identity/protocols/oauth2/web-server) and the Gmail
# REST reference. Errors carry Google's error code, never tokens.
require "googleauth"

class EmailConnection::Gmail
  Error = Class.new(StandardError)
  # The refresh token was revoked or expired (Google's `invalid_grant`): the
  # user has to connect again.
  AuthError = Class.new(Error)
  # The message is gone, or (for history) the start position is too old.
  NotFoundError = Class.new(Error)
  # Network failures, 5xx and 429: worth retrying.
  TransientError = Class.new(Error)

  AUTHORIZE_URL = "https://accounts.google.com/o/oauth2/v2/auth".freeze
  TOKEN_URL = "https://oauth2.googleapis.com/token".freeze
  REVOKE_URL = "https://oauth2.googleapis.com/revoke".freeze
  API_URL = "https://gmail.googleapis.com/gmail/v1/users/me/".freeze
  SCOPE = "https://www.googleapis.com/auth/gmail.readonly".freeze

  class << self
    def configured?
      client_id.present? && client_secret.present? && pubsub_topic.present? && push_service_account.present?
    end

    # The service account the push subscription authenticates as.
    def push_service_account
      ENV["GMAIL_PUBSUB_PUSH_SERVICE_ACCOUNT"].presence
    end

    # The audience set on the push subscription, if not the webhook URL.
    def push_audience
      ENV["GMAIL_PUBSUB_AUDIENCE"].presence
    end

    # Pub/Sub signs each push with a Google OIDC token for the subscription's
    # service account; anything else is rejected.
    def valid_push?(authorization, audience:)
      token = authorization.to_s[/\ABearer (\S+)\z/, 1]
      return false if token.nil? || push_service_account.nil?

      claims = Google::Auth::IDTokens.verify_oidc(token, aud: audience)
      claims["email"] == push_service_account && claims["email_verified"].to_s == "true"
    rescue Google::Auth::IDTokens::VerificationError, Google::Auth::IDTokens::KeySourceError
      false
    end

    # The mailbox a push is about: the message data is base64 JSON
    # { "emailAddress", "historyId" }.
    def push_email_address(raw_body)
      data = JSON.parse(raw_body.to_s).dig("message", "data")
      JSON.parse(Base64.decode64(data.to_s))["emailAddress"].to_s.strip.downcase.presence
    rescue JSON::ParserError, TypeError
      nil
    end

    def client_id
      ENV["GMAIL_OAUTH_CLIENT_ID"].presence
    end

    def client_secret
      ENV["GMAIL_OAUTH_CLIENT_SECRET"].presence
    end

    # projects/<project-id>/topics/<topic>, with publish rights granted to
    # gmail-api-push@system.gserviceaccount.com.
    def pubsub_topic
      ENV["GMAIL_PUBSUB_TOPIC"].presence
    end

    # offline access returns a refresh token; prompt=consent asks again on a
    # reconnect, since Google returns the refresh token only on a consent.
    def authorize_url(redirect_uri:, state:)
      query = {
        client_id: client_id,
        redirect_uri: redirect_uri,
        response_type: "code",
        scope: SCOPE,
        access_type: "offline",
        prompt: "consent",
        state: state
      }
      "#{AUTHORIZE_URL}?#{query.to_query}"
    end

    # Returns the refresh token for an authorization code.
    def exchange_code(code:, redirect_uri:)
      body = token_request(grant_type: "authorization_code", code: code, redirect_uri: redirect_uri)
      body["refresh_token"].presence || raise(Error, "Google returned no refresh token")
    end

    def token_request(params)
      response = http.post(TOKEN_URL, params.merge(client_id: client_id, client_secret: client_secret))
      body = parse(response.body)
      return body if response.success?

      error = body["error"].presence || "HTTP #{response.status}"
      raise AuthError, "Google token request failed: #{error}" if error == "invalid_grant"
      raise error_class(response.status), "Google token request failed: #{error}"
    rescue Faraday::Error => e
      raise TransientError, "Google is unavailable (#{e.class})"
    end

    # Lowercased header name => value.
    def headers(message)
      Array(message.dig("payload", "headers")).to_h { |header| [ header["name"].to_s.downcase, header["value"] ] }
    end

    def received_at(message)
      Time.zone.at(message["internalDate"].to_i / 1000)
    end

    # Whether Google verified the From domain: DMARC passed for it, or DKIM
    # passed for it or a parent domain. Only the topmost Authentication-Results
    # header is Google's own; a sender can add more below it.
    def authenticated?(mail)
      results = mail.header.fields.find { |field| field.name.casecmp?("Authentication-Results") }&.value.to_s
      domain = mail.from&.first.to_s.split("@").last.to_s.downcase
      return false if domain.empty? || !results.match?(/\A\s*mx\.google\.com\s*;/i)

      dmarc = results[/\bdmarc=pass\b[^;]*?header\.from=([^\s;]+)/i, 1]&.downcase
      dkim = results.scan(/\bdkim=pass\b[^;]*?header\.i=\S*@([^\s;]+)/i).flatten.map(&:downcase)
      dmarc == domain || dkim.any? { |signer| domain == signer || domain.end_with?(".#{signer}") }
    end

    # The readable text of an email, preferring its plain-text part.
    def body_text(mail)
      part = mail.multipart? ? (mail.text_part || mail.html_part) : mail
      text = part&.decoded.to_s
      text = Nokogiri::HTML(text).text if part&.mime_type.to_s.include?("html") || text.match?(/<(html|body|table|div)\b/i)
      text.squish
    end

    # The parsed From header, or nil when it is missing or malformed.
    def sender(from_header)
      address = Mail::Address.new(from_header.to_s)
      address if address.address.present?
    rescue Mail::Field::ParseError
      nil
    end

    def error_class(status)
      status == 429 || status >= 500 ? TransientError : Error
    end

    def parse(raw)
      parsed = JSON.parse(raw.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def http
      Faraday.new do |faraday|
        faraday.request :url_encoded
        faraday.options.open_timeout = 5
        faraday.options.timeout = 15
      end
    end
  end

  def initialize(refresh_token)
    @refresh_token = refresh_token
  end

  # { "emailAddress", "historyId", ... }
  def profile
    api(:get, "profile")
  end

  # Push notifications for new INBOX mail; returns { "historyId", "expiration" (epoch ms) }.
  def watch
    api(:post, "watch", topicName: self.class.pubsub_topic, labelIds: [ "INBOX" ], labelFilterBehavior: "INCLUDE")
  end

  def stop
    api(:post, "stop")
  end

  # INBOX messages added since start_history_id; raises NotFoundError when
  # Gmail no longer has history that far back.
  def history(start_history_id:, page_token: nil)
    get("history", startHistoryId: start_history_id, labelId: "INBOX", historyTypes: "messageAdded", pageToken: page_token)
  end

  # Newest first, optionally narrowed by a Gmail search query; each entry has
  # only "id" and "threadId".
  def inbox_message_ids(max:, query: nil)
    get("messages", labelIds: "INBOX", q: query, maxResults: max)
  end

  # The whole message, parsed.
  def raw_message(id)
    Mail.new(Base64.urlsafe_decode64(message(id, format: "raw").fetch("raw")))
  end

  def message(id, format:, headers: [])
    get("messages/#{ERB::Util.url_encode(id)}", format: format, metadataHeaders: headers)
  end

  def revoke
    response = self.class.http.post(REVOKE_URL, token: @refresh_token)
    raise self.class.error_class(response.status), "Google revoke failed: HTTP #{response.status}" unless response.success?
  rescue Faraday::Error => e
    raise TransientError, "Google is unavailable (#{e.class})"
  end

  private
    def get(path, params)
      query = URI.encode_www_form(params.compact.flat_map { |key, value| Array(value).map { |item| [ key, item ] } })
      api(:get, "#{path}?#{query}")
    end

    def api(method, path, payload = nil)
      response = connection.run_request(method, path, payload, { "Authorization" => "Bearer #{access_token}" })
      body = self.class.parse(response.body)
      return body if response.success?

      message = "Gmail #{path.split("?").first} failed: #{body.dig("error", "message").presence || "HTTP #{response.status}"}"
      raise AuthError, message if response.status == 401
      raise NotFoundError, message if response.status == 404
      raise self.class.error_class(response.status), message
    rescue Faraday::Error => e
      raise TransientError, "Gmail is unavailable (#{e.class})"
    end

    def access_token
      @access_token ||= self.class.token_request(grant_type: "refresh_token", refresh_token: @refresh_token)["access_token"]
    end

    def connection
      @connection ||= Faraday.new(url: API_URL) do |faraday|
        faraday.request :json
        # Gmail takes repeated keys (metadataHeaders=From&metadataHeaders=Subject);
        # Faraday's default encoder would keep only the last one.
        faraday.options.params_encoder = Faraday::FlatParamsEncoder
        faraday.options.open_timeout = 5
        faraday.options.timeout = 15
      end
    end
end
