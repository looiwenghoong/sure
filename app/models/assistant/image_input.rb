# An image sent with the current user message, held in memory for one
# response only. Images are never persisted, so anything that logs a request
# payload (tracing) must pass it through .redact first.
class Assistant::ImageInput < Data.define(:media_type, :data)
  # Flat estimate used for history budgeting; a phone photo is ~1.5k tokens.
  TOKENS = 1_600
  OMITTED = "[image omitted]".freeze

  def self.redact(value)
    case value
    when Hash
      redacted = value.to_h { |key, item| [ key, redact(item) ] }
      # Anthropic image source: { type: "base64", media_type:, data: }
      if (value[:type] || value["type"]).to_s == "base64"
        redacted.merge((value.key?(:data) ? :data : "data") => OMITTED)
      else
        redacted
      end
    when Array then value.map { |item| redact(item) }
    when String then value.start_with?("data:image/") ? OMITTED : value
    else value
    end
  end

  def data_url
    "data:#{media_type};base64,#{data}"
  end
end
