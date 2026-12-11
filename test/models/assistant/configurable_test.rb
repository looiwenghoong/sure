require "test_helper"

class AssistantConfigurableTest < ActiveSupport::TestCase
  test "returns dashboard configuration by default" do
    chat = chats(:one)

    config = Assistant.config_for(chat)

    assert_not_empty config[:functions]
    assert_includes config[:instructions], "You help users understand their financial data"
  end

  test "returns intro configuration without functions" do
    chat = chats(:intro)

    config = Assistant.config_for(chat)

    assert_equal [], config[:functions]
    assert_includes config[:instructions], "stage of life"
  end

  test "instructions start with the byte-stable static block and end with session context" do
    chat = chats(:one)

    instructions = Assistant.config_for(chat)[:instructions]

    assert instructions.start_with?(Assistant::Configurable::STATIC_INSTRUCTIONS)
    assert_operator instructions.index("## Session context"), :>, instructions.index("### Rules about financial advice")
    assert_includes instructions, "Today's date: #{Date.current}"
  end

  test "a family's chat_system override replaces the static block but keeps session context" do
    chat = chats(:one)
    chat.user.family.update!(ai_prompt_chat_system: "CUSTOM IDENTITY")

    instructions = Assistant.config_for(chat)[:instructions]

    assert instructions.start_with?("CUSTOM IDENTITY")
    assert_not_includes instructions, "You help users understand their financial data"
    assert_includes instructions, "## Session context"
    assert_includes instructions, "Today's date: #{Date.current}"
  end

  test "session context lists accounts and categories for a typical family" do
    chat = chats(:one)
    family = chat.user.family

    # The roster only itemizes when the model's context window is comfortable
    Setting.stubs(:llm_context_window).returns(128_000)

    instructions = Assistant.config_for(chat)[:instructions]

    visible_account = chat.user.accessible_accounts.visible.first

    assert_includes instructions, "### Accounts"
    assert_includes instructions, visible_account.name
    assert_includes instructions, "### Categories"
    assert_includes instructions, family.categories.first.name
    assert_includes instructions, "Uncategorized"
  end

  test "session context collapses to counts for large account rosters" do
    chat = chats(:one)
    user = chat.user

    Setting.stubs(:llm_context_window).returns(128_000)

    26.times do |i|
      user.family.accounts.create!(
        name: "Roster Account #{i}",
        balance: 100,
        currency: "USD",
        accountable: Depository.new
      )
    end

    instructions = Assistant.config_for(chat)[:instructions]

    assert_match(/\d+ accounts:/, instructions)
    assert_not_includes instructions, "Roster Account 1:"
  end

  test "session context collapses to counts on small context windows" do
    chat = chats(:one)

    Setting.stubs(:llm_context_window).returns(2048)

    instructions = Assistant.config_for(chat)[:instructions]

    assert_match(/\d+ accounts:/, instructions)
    assert_match(/\d+ categories\./, instructions)
  end
  # The tool caller returns {error:, hint:} instead of raising; without this
  # rule the model sees those results as opaque data and never self-corrects.
  test "instructions teach the model to follow tool error hints" do
    config = Assistant.config_for(chats(:one))

    assert_includes config[:instructions],
      %(If a tool result contains an "error" and a "hint", follow the hint and retry once)
  end

  # Function names are plumbing; a reply that says "I ran get_bill_audit"
  # reads like a stack trace, not an assistant.
  test "instructions forbid naming internal tools in responses" do
    config = Assistant.config_for(chats(:one))

    assert_includes config[:instructions],
      "Never mention internal tool or function names in your responses"
  end

  test "telegram chats get read and transaction-entry tools and channel instructions" do
    chat = chats(:one)
    chat.update!(source: "telegram")

    config = Assistant.config_for(chat)

    assert_not_empty config[:functions]
    assert config[:functions].all? { |fn| Assistant::TELEGRAM_FUNCTION_CLASSES.include?(fn) }
    assert_includes config[:functions], Assistant::Function::CreateTransfer
    assert_includes config[:functions], Assistant::Function::UpdateTransaction
    assert_includes config[:functions], Assistant::Function::CreateCategory
    assert_includes config[:functions], Assistant::Function::CreateRule
    assert_includes config[:functions], Assistant::Function::UpdateRule
    assert_includes config[:functions], Assistant::Function::ApplyRule
    assert_not_includes config[:functions], Assistant::Function::DeleteCategory
    assert_not_includes config[:functions], Assistant::Function::DeleteTransaction
    assert_not_includes config[:functions], Assistant::Function::SetOpeningBalance
    assert_includes config[:instructions], Assistant::Configurable::TELEGRAM_INSTRUCTIONS
  end

  test "telegram chats list transactions the assistant recorded or edited, newest first" do
    chat = chats(:one)
    chat.update!(source: "telegram")
    older = transactions(:one)
    newer = chat.user.family.transactions.where.not(id: older.id).first
    record_tool_call(chat, "create_transaction", older, at: 2.minutes.ago)
    record_tool_call(chat, "update_transaction", newer, at: 1.minute.ago)

    instructions = Assistant.config_for(chat)[:instructions]

    assert_includes instructions, "## Recent activity"
    assert_operator instructions.index("id #{newer.id}"), :<, instructions.index("id #{older.id}")
    assert_includes instructions, "\"#{older.entry.name}\", #{older.entry.amount_money.abs.format} #{older.entry.classification}"
  end

  test "telegram chats without recorded transactions get no recent activity" do
    chat = chats(:one)
    chat.update!(source: "telegram")

    assert_not_includes Assistant.config_for(chat)[:instructions], "## Recent activity"
  end

  test "web chats keep the full tool set without Telegram instructions" do
    config = Assistant.config_for(chats(:one))

    assert config[:functions].any? { |fn| Assistant::TELEGRAM_FUNCTION_CLASSES.exclude?(fn) }
    assert_not_includes config[:instructions], Assistant::Configurable::TELEGRAM_INSTRUCTIONS
  end

  private
    def record_tool_call(chat, name, transaction, at:)
      message = AssistantMessage.create!(chat: chat, content: "Done", ai_model: "gpt-4.1", created_at: at)
      ToolCall::Function.create!(message: message, provider_id: SecureRandom.uuid, provider_call_id: SecureRandom.uuid,
        function_name: name, function_arguments: {}, created_at: at,
        function_result: { "success" => true, "transaction" => { "id" => transaction.id } })
    end
end
