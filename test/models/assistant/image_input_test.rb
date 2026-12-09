require "test_helper"

class Assistant::ImageInputTest < ActiveSupport::TestCase
  test "redact removes image data in OpenAI and Anthropic shapes and leaves text alone" do
    payload = [
      { role: "user", content: [ { type: "text", text: "hi" }, { type: "image_url", image_url: { url: "data:image/png;base64,SECRET" } } ] },
      { "role" => "user", "content" => [ { "type" => "image", "source" => { "type" => "base64", "media_type" => "image/png", "data" => "SECRET" } } ] },
      { role: "user", content: [ { type: "input_image", image_url: "data:image/jpeg;base64,SECRET" } ] }
    ]

    redacted = Assistant::ImageInput.redact(payload)

    assert_not_includes redacted.to_json, "SECRET"
    assert_equal "hi", redacted.first[:content].first[:text]
    assert_equal "image/png", redacted.second["content"].first["source"]["media_type"]
  end
end
