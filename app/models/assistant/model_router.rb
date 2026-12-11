# Picks the model that answers a chat message (web or Telegram): the default
# (fast) model for logging and simple lookups, Setting.chat_strong_model for
# anything that needs reasoning. The fast model itself classifies the message.
class Assistant::ModelRouter
  include Assistant::Provided

  INSTRUCTIONS = <<~PROMPT.freeze
    You route messages sent to a personal finance assistant. Reply with exactly one word: FAST or STRONG.

    FAST: recording, editing, deleting or categorising a transaction; a receipt photo; greetings;
    a single lookup that needs no arithmetic (a balance, one category's total, recent transactions).

    STRONG: anything that combines or compares numbers (net, offset, minus, after, compare, trend,
    average, savings), planning or advice, questions spanning several periods, and any message where
    the user corrects, rephrases or repeats a question because the previous answer was wrong.

    When unsure, reply STRONG.
  PROMPT

  def initialize(message)
    @message = message
  end

  # Only messages on the default model are routed, so an explicitly chosen model is kept.
  def model
    fast = Chat.default_model
    strong = Setting.chat_strong_model.presence
    return message.ai_model if strong.nil? || strong == fast || message.ai_model != fast

    classify(fast) == "FAST" ? fast : strong
  end

  private
    attr_reader :message

    # Any failure answers STRONG: a slower right answer beats a fast wrong one.
    def classify(fast)
      response = get_model_provider(fast)&.chat_response(prompt, model: fast, instructions: INSTRUCTIONS, family: message.chat.user.family)
      return "STRONG" unless response&.success?

      response.data.messages.map(&:output_text).join.strip.upcase.start_with?("FAST") ? "FAST" : "STRONG"
    rescue StandardError => e
      Rails.logger.warn("[Assistant::ModelRouter] #{e.class}: #{e.message}")
      "STRONG"
    end

    # The previous exchange lets a short correction ("I asked for net") count as one.
    def prompt
      recent = message.chat.conversation_messages.where(created_at: ...message.created_at)
        .where.not(content: [ nil, "" ]).order(created_at: :desc).limit(2).reverse
      history = recent.map { |m| "#{m.role}: #{m.content.to_s.truncate(400)}" }.join("\n")

      [ ("Previous messages:\n#{history}" if history.present?), "New message: #{message.content}" ].compact.join("\n\n")
    end
end
