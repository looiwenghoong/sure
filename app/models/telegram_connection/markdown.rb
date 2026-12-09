# Converts assistant Markdown into the HTML subset Telegram accepts
# (b, i, u, s, a, code, pre, blockquote). Every text node is escaped, so the
# output always parses; Telegram rejects the whole message otherwise.
module TelegramConnection::Markdown
  ITEM_MARKER = "\u0000".freeze

  class Renderer < Redcarpet::Render::Base
    def normal_text(text) = escape(text)
    def entity(text) = escape(text)
    def raw_html(html) = escape(html)
    def block_html(html) = "#{escape(html)}\n\n"

    def emphasis(text) = "<i>#{text}</i>"
    def double_emphasis(text) = "<b>#{text}</b>"
    def triple_emphasis(text) = "<b><i>#{text}</i></b>"
    def strikethrough(text) = "<s>#{text}</s>"
    def underline(text) = "<u>#{text}</u>"
    def highlight(text) = "<b>#{text}</b>"
    def superscript(text) = "^#{text}"
    def codespan(code) = "<code>#{escape(code)}</code>"
    def linebreak = "\n"
    def hrule = "\n"
    def image(_link, _title, alt) = escape(alt.to_s)

    def paragraph(text) = "#{text}\n\n"
    def header(text, _level) = "<b>#{text}</b>\n\n"
    def block_code(code, _language) = "<pre>#{escape(code.to_s.chomp)}</pre>\n\n"
    def block_quote(quote) = "<blockquote>#{quote.strip}</blockquote>\n\n"

    def link(link, _title, content)
      safe_url?(link) ? %(<a href="#{escape(link)}">#{content}</a>) : content
    end

    def autolink(link, link_type)
      link_type == :url && safe_url?(link) ? %(<a href="#{escape(link)}">#{escape(link)}</a>) : escape(link)
    end

    def list_item(text, _list_type)
      first, *rest = text.strip.lines
      [ "#{ITEM_MARKER}#{first}", *rest.map { |line| "   #{line}" } ].join.chomp + "\n"
    end

    # Nested lists have already replaced their own markers, so only this
    # list's items are numbered here.
    def list(contents, list_type)
      index = 0
      numbered = contents.gsub(ITEM_MARKER) do
        index += 1
        list_type == :ordered ? "#{index}. " : "• "
      end
      "#{numbered}\n"
    end

    # Telegram has no tables; a monospaced block keeps the columns readable.
    def table(header, body) = "<pre>#{header}#{body}</pre>\n\n"
    def table_row(content) = "#{content.delete_suffix(" | ")}\n"
    def table_cell(content, *) = "#{content.gsub(/<[^>]+>/, "")} | "

    private
      def escape(text) = CGI.escapeHTML(text.to_s)

      def safe_url?(url) = url.to_s.match?(/\A(?:https?|tg|mailto):/i)
  end

  class << self
    def render(markdown)
      engine.render(markdown.to_s).gsub(/\n{3,}/, "\n\n").strip
    end

    # Splits on blank lines outside code fences and packs blocks into messages
    # whose rendered HTML fits `limit`. A single block that is still too long
    # is sent as escaped plain text in pieces.
    def chunks(markdown, limit:)
      groups = []
      blocks(markdown).each do |block|
        if groups.any? && render([ *groups.last, block ].join("\n\n")).length <= limit
          groups.last << block
        else
          groups << [ block ]
        end
      end

      groups.flat_map do |group|
        source = group.join("\n\n")
        html = render(source)
        html.length <= limit ? [ html ] : plain_pieces(source, limit)
      end.reject(&:blank?)
    end

    private
      def engine
        Redcarpet::Markdown.new(
          Renderer.new,
          autolink: true,
          tables: true,
          fenced_code_blocks: true,
          strikethrough: true,
          no_intra_emphasis: true,
          lax_spacing: true
        )
      end

      def blocks(markdown)
        in_fence = false
        markdown.to_s.each_line.each_with_object([ [] ]) do |line, blocks|
          in_fence = !in_fence if line.lstrip.start_with?("```", "~~~")

          if !in_fence && line.strip.empty?
            blocks << [] if blocks.last.any?
          else
            blocks.last << line
          end
        end.reject(&:empty?).map { |lines| lines.join.rstrip }
      end

      def plain_pieces(text, limit)
        text.each_char.each_with_object([ +"" ]) do |char, pieces|
          escaped = CGI.escapeHTML(char)
          pieces << +"" if pieces.last.length + escaped.length > limit
          pieces.last << escaped
        end
      end
  end
end
