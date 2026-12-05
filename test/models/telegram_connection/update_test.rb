require "test_helper"

class TelegramConnection::UpdateTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  CHAT_ID = 777
  LOGIN_URL = "https://sure.example.com/telegram/link".freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @bot = mock("bot")
    @bot.stubs(:send_typing)
  end

  test "/start from an unlinked chat sends the Connect login button" do
    @bot.expects(:send_login_button).with(CHAT_ID, I18n.t("telegram.replies.login_prompt"),
      button_text: I18n.t("telegram.replies.login_button"), url: LOGIN_URL).once

    process("/start")
  end

  test "/start from a linked chat welcomes the user back" do
    link!(@user)
    expect_reply(:welcome_back)

    process("/start")
  end

  test "falls back to text when Telegram rejects the login button" do
    @bot.expects(:send_login_button).raises(TelegramConnection::Bot::Error, "Bad Request: BOT_DOMAIN_INVALID")
    expect_reply(:login_unavailable)

    process("/start")
  end

  test "a question from an unlinked chat gets the login button and creates nothing" do
    @bot.expects(:send_login_button).once

    assert_no_difference "Message.count" do
      process("How much did I spend?")
    end
  end

  test "a question starts a Telegram chat and queues the assistant" do
    link!(@user)

    assert_enqueued_with(job: AssistantResponseJob) do
      assert_difference -> { @user.chats.telegram.count } => 1 do
        process("How much did I spend?")
      end
    end

    chat = @user.chats.telegram.last
    assert_equal "How much did I spend?", chat.conversation_messages.ordered.first.content
  end

  test "a follow-up question continues the active Telegram chat" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram")

    assert_no_difference "Chat.count" do
      process("And last month?")
    end

    assert_equal "And last month?", chat.messages.where(type: "UserMessage").last.content
  end

  test "a reply to an earlier message carries the quoted text to the assistant" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram")

    process("This one", reply_to: { "message_id" => 9, "text" => "Logged: $170 expense on CIMB" })

    assert_equal "[Replying to: \"Logged: $170 expense on CIMB\"]\n\nThis one",
      chat.messages.where(type: "UserMessage").last.content
  end

  test "/new with a question starts a fresh chat" do
    link!(@user)
    @user.chats.create!(title: "Earlier", source: "telegram")

    assert_difference -> { @user.chats.telegram.count } => 1 do
      process("/new What is my net worth?")
    end

    assert_equal "What is my net worth?", @user.telegram_connection.active_chat.conversation_messages.ordered.first.content
  end

  test "a question while an answer is pending is turned away" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram")
    chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending)
    expect_reply(:busy)

    assert_no_difference "Message.count" do
      process("Hello?")
    end
  end

  test "a question after a quiet spell starts a fresh chat" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram", created_at: 1.day.ago)
    chat.messages.create!(type: "AssistantMessage", content: "Old", ai_model: "gpt-4.1", status: :complete, created_at: 1.day.ago)

    assert_difference -> { @user.chats.telegram.count } => 1 do
      process("Spent 12 on chicken rice")
    end

    assert_equal 1, chat.messages.count
  end

  test "/new while an answer is pending is turned away" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram")
    chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending)
    expect_reply(:busy)

    assert_no_difference "Chat.count" do
      process("/new What is my net worth?")
    end
  end

  test "a pending answer older than the response timeout does not block new questions" do
    link!(@user)
    chat = @user.chats.create!(title: "Earlier", source: "telegram")
    chat.messages.create!(type: "AssistantMessage", content: "", ai_model: "gpt-4.1", status: :pending, created_at: (Chat.response_timeout + 1.minute).ago)

    assert_difference -> { chat.messages.where(type: "UserMessage").count } => 1 do
      process("Hello?")
    end
  end

  test "users without preview access are told how to enable it" do
    link!(@user)
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    expect_reply(:preview_required)

    assert_no_difference "Message.count" do
      process("Hello?")
    end
  end

  test "users with AI turned off are told so" do
    link!(@user)
    @user.update!(ai_enabled: false)
    expect_reply(:ai_disabled)

    assert_no_difference "Message.count" do
      process("Hello?")
    end
  end

  test "deactivated users cannot use the bot" do
    link!(@user)
    @user.update_columns(active: false)
    expect_reply(:account_inactive)

    assert_no_difference "Message.count" do
      process("Hello?")
    end
  end

  test "messages without text get a text-only reply" do
    link!(@user)
    expect_reply(:text_only)

    assert_no_difference "Message.count" do
      process(nil)
    end
  end

  test "a photo keeps only Telegram's file id and uses the caption as the question" do
    link!(@user)

    assert_enqueued_with(job: AssistantResponseJob) do
      process(nil, caption: "Lunch receipt", photo: [ { "file_id" => "small", "file_size" => 100 }, { "file_id" => "large", "file_size" => 9_000 } ])
    end

    message = @user.chats.telegram.last.conversation_messages.ordered.first
    assert_equal "[Photo] Lunch receipt", message.content
    assert_equal "large", message.telegram_file_id
  end

  test "an image sent as a file is accepted but other documents are not" do
    link!(@user)
    process(nil, document: { "file_id" => "doc-img", "mime_type" => "image/png", "file_size" => 100 })
    assert_equal "[Photo]", @user.chats.telegram.last.conversation_messages.ordered.first.content

    expect_reply(:text_only)
    assert_no_difference "Message.count" do
      process(nil, document: { "file_id" => "doc-pdf", "mime_type" => "application/pdf", "file_size" => 100 })
    end
  end

  test "an oversized photo is refused" do
    link!(@user)
    expect_reply(:image_too_large)

    assert_no_difference "Message.count" do
      process(nil, photo: [ { "file_id" => "huge", "file_size" => TelegramConnection::Bot::MAX_IMAGE_BYTES + 1 } ])
    end
  end

  test "group chats are ignored entirely" do
    link!(@user)
    @bot.expects(:send_text).never

    assert_no_difference "Message.count" do
      process("Hello?", chat_type: "group")
    end
  end

  test "/disconnect removes the link" do
    link!(@user)
    expect_reply(:disconnected)

    process("/disconnect")

    assert_nil @user.reload.telegram_connection
  end

  test "commands addressed to the bot by name are recognized" do
    link!(@user)
    expect_reply(:help)

    process("/help@sure_bot")
  end

  test "a failed reply is logged instead of raising" do
    link!(@user)
    @bot.expects(:send_text).raises(TelegramConnection::Bot::Error, "Forbidden: bot was blocked by the user")

    assert_difference "DebugLogEntry.count", 1 do
      process("/help")
    end
  end

  private
    def link!(user)
      TelegramConnection.link!(user: user, telegram_id: CHAT_ID, username: nil)
    end

    def expect_reply(key)
      @bot.expects(:send_text).with(CHAT_ID, I18n.t("telegram.replies.#{key}")).once
    end

    def process(text, chat_type: "private", username: nil, reply_to: nil, **extra)
      message = { "message_id" => 1, "chat" => { "id" => CHAT_ID, "type" => chat_type }, "from" => { "id" => CHAT_ID, "username" => username } }
      message["text"] = text if text
      message.merge!(extra.transform_keys(&:to_s))
      message["reply_to_message"] = reply_to if reply_to

      TelegramConnection::Update.new({ "update_id" => 1, "message" => message }, login_url: LOGIN_URL, bot: @bot).process
    end
end
