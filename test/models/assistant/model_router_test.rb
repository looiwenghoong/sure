require "test_helper"

class Assistant::ModelRouterTest < ActiveSupport::TestCase
  include ProviderTestHelper

  FAST = "fast-model".freeze
  STRONG = "strong-model".freeze

  setup do
    @chat = chats(:one)
    @llm = mock("llm")
    Chat.stubs(:default_model).returns(FAST)
    Setting.stubs(:chat_strong_model).returns(STRONG)
    Assistant::ModelRouter.any_instance.stubs(:get_model_provider).with(FAST).returns(@llm)
  end

  test "keeps the message's model without asking when no strong model is set" do
    Setting.stubs(:chat_strong_model).returns(nil)
    @llm.expects(:chat_response).never

    assert_equal FAST, route("log $5 coffee")
  end

  test "keeps an explicitly chosen model" do
    @llm.expects(:chat_response).never

    assert_equal "picked-model", route("what is my net spending?", ai_model: "picked-model")
  end

  test "routes to the fast model when the classifier says FAST" do
    @llm.expects(:chat_response).with { |_prompt, **kwargs| kwargs[:model] == FAST }.returns(reply("FAST"))

    assert_equal FAST, route("log $5 coffee")
  end

  test "routes to the strong model when the classifier says STRONG" do
    @llm.stubs(:chat_response).returns(reply("STRONG"))

    assert_equal STRONG, route("what is my net spending after repayments?")
  end

  test "falls back to the strong model when the classifier fails" do
    @llm.stubs(:chat_response).returns(Provider::Response.new(success?: false, data: nil, error: StandardError.new("down")))
    assert_equal STRONG, route("log $5 coffee")

    @llm.stubs(:chat_response).raises(StandardError, "boom")
    assert_equal STRONG, route("log $5 coffee")
  end

  test "shows the classifier the previous exchange so a correction can be spotted" do
    @llm.expects(:chat_response).with { |prompt, **| prompt.include?("Previous messages:") && prompt.include?("New message: I asked for net") }.returns(reply("STRONG"))

    route("I asked for net")
  end

  test "the assistant answers with the routed model" do
    @llm.stubs(:chat_response).returns(reply("STRONG"))
    message = message_for("what is my net spending?")
    assistant = Assistant::Builtin.for_chat(@chat)
    assistant.expects(:get_model_provider).with(STRONG).returns(nil)

    assistant.respond_to(message) # no provider for STRONG: recorded as a chat error, not raised
    assert_equal STRONG, message.reload.ai_model
  end

  private
    def route(question, ai_model: FAST)
      Assistant::ModelRouter.new(message_for(question, ai_model: ai_model)).model
    end

    def message_for(question, ai_model: FAST)
      UserMessage.create!(chat: @chat, content: question, ai_model: ai_model)
    end

    def reply(text)
      provider_success_response(Provider::LlmConcept::ChatResponse.new(
        id: "1", model: FAST,
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: text) ],
        function_requests: []
      ))
    end
end
