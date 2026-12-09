require "test_helper"

class TelegramConnection::MarkdownTest < ActiveSupport::TestCase
  test "renders emphasis, code and safe links as Telegram HTML" do
    html = TelegramConnection::Markdown.render("**Total** is *about* `$120` — [details](https://example.com)")

    assert_equal %(<b>Total</b> is <i>about</i> <code>$120</code> — <a href="https://example.com">details</a>), html
  end

  test "escapes HTML in text so Telegram can always parse the message" do
    html = TelegramConnection::Markdown.render("Fees < 5 & <script>alert(1)</script>")

    assert_includes html, "Fees &lt; 5 &amp;"
    assert_not_includes html, "<script>"
  end

  test "drops links with unsafe schemes but keeps their text" do
    assert_equal "click", TelegramConnection::Markdown.render("[click](javascript:alert(1))")
  end

  test "renders lists with bullets and numbers" do
    assert_equal "• Rent\n• Food", TelegramConnection::Markdown.render("- Rent\n- Food")
    assert_equal "1. Rent\n2. Food", TelegramConnection::Markdown.render("1. Rent\n2. Food")
  end

  test "renders headers as bold and tables as preformatted text" do
    html = TelegramConnection::Markdown.render("## Spending\n\n| Category | Amount |\n| --- | --- |\n| **Food** | $50 |")

    assert html.start_with?("<b>Spending</b>")
    assert_includes html, "<pre>Category | Amount\nFood | $50\n</pre>"
  end

  test "splits long answers into chunks within the limit without breaking code fences" do
    markdown = ([ "Paragraph #{"x" * 40}" ] * 5 + [ "```\nline one\n\nline two\n```" ]).join("\n\n")

    chunks = TelegramConnection::Markdown.chunks(markdown, limit: 120)

    assert_operator chunks.size, :>, 1
    assert chunks.all? { |chunk| chunk.length <= 120 }
    assert_includes chunks.last, "<pre>line one\n\nline two</pre>"
  end

  test "a single block over the limit falls back to escaped plain pieces" do
    chunks = TelegramConnection::Markdown.chunks("a&b " * 50, limit: 50)

    assert chunks.all? { |chunk| chunk.length <= 50 }
    assert chunks.none? { |chunk| chunk.match?(/&(?!amp;)/) }
  end
end
