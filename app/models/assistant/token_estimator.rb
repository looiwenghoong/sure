module Assistant::TokenEstimator
  CHARS_PER_TOKEN = 4
  SAFETY_FACTOR = 1.25

  def self.estimate(value)
    chars = char_length(value)
    ((chars / CHARS_PER_TOKEN.to_f) * SAFETY_FACTOR).ceil
  end

  def self.char_length(value)
    case value
    when nil    then 0
    when String then value.length
    when Array  then value.sum { |v| char_length(v) }
    when Hash   then hash_length(value)
    else value.to_s.length
    end
  end

  # An image costs a flat amount, not its base64 length.
  def self.hash_length(value)
    json = Assistant::ImageInput.redact(value).to_json
    images = json.scan(Assistant::ImageInput::OMITTED).size
    json.length + images * Assistant::ImageInput::TOKENS * CHARS_PER_TOKEN
  end
end
