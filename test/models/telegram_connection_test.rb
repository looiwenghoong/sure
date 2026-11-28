require "test_helper"

class TelegramConnectionTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
  end

  test "link! creates the connection, and re-linking moves it to the new Telegram account" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: "bob")

    assert_equal 42, connection.telegram_chat_id
    assert_equal "bob", connection.telegram_username
    assert connection.linked_at.present?

    assert_no_difference "TelegramConnection.count" do
      TelegramConnection.link!(user: @user, telegram_id: 43, username: nil)
    end
    assert_equal 43, @user.reload.telegram_connection.telegram_chat_id
  end

  test "a Telegram account links to at most one user" do
    TelegramConnection.link!(user: users(:family_member), telegram_id: 42, username: nil)

    assert TelegramConnection.linked_elsewhere?(user: @user, telegram_id: 42)
    assert_not TelegramConnection.linked_elsewhere?(user: users(:family_member), telegram_id: 42)
    assert_raises(ActiveRecord::RecordNotUnique) do
      TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    end
  end

  test "active chat is the user's newest Telegram chat, never a web chat" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    @user.chats.create!(title: "Old", source: "telegram", created_at: 2.days.ago)
    newer = @user.chats.create!(title: "New", source: "telegram")
    @user.chats.create!(title: "Web", source: "web", created_at: 1.minute.from_now)

    assert_equal newer, connection.active_chat
  end

  test "active_chat rolls over after a quiet spell" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    chat = @user.chats.create!(title: "Earlier", source: "telegram", created_at: 1.day.ago)
    message = chat.messages.create!(type: "AssistantMessage", content: "Hi", ai_model: "gpt-4.1", status: :complete, created_at: 5.hours.ago)

    assert_equal chat, connection.active_chat

    message.update!(created_at: 7.hours.ago)
    assert_nil connection.active_chat
    assert_equal chat, connection.latest_chat

    with_env_overrides("TELEGRAM_CHAT_IDLE_HOURS" => "12") do
      assert_equal chat, connection.active_chat
    end
  end

  test "active_chat rolls over once a chat is long" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    chat = @user.chats.create!(title: "Busy", source: "telegram")
    (TelegramConnection::MAX_CHAT_MESSAGES - 1).times do |i|
      chat.messages.create!(type: "AssistantMessage", content: "A#{i}", ai_model: "gpt-4.1", status: :complete)
    end

    assert_equal chat, connection.active_chat

    chat.messages.create!(type: "AssistantMessage", content: "A", ai_model: "gpt-4.1", status: :complete)
    assert_nil connection.active_chat
  end

  test "deliver_reply sends the latest assistant answer as Markdown" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    chat = @user.chats.create!(title: "Q", source: "telegram")
    chat.messages.create!(type: "AssistantMessage", content: "You spent **$120**.", ai_model: "gpt-4.1", status: :complete)
    bot = mock
    bot.expects(:send_markdown).with(42, "You spent **$120**.")

    connection.deliver_reply(chat, bot: bot)
  end

  test "deliver_reply sends the chat's error when the turn failed" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    chat = @user.chats.create!(title: "Q", source: "telegram", error: { message: "The AI provider is busy." }.to_json)
    bot = mock
    bot.expects(:send_markdown).with(42, "The AI provider is busy.")

    connection.deliver_reply(chat, bot: bot)
  end

  test "deliver_reply says so when there is no answer to send" do
    connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    chat = @user.chats.create!(title: "Q", source: "telegram")
    bot = mock
    bot.expects(:send_text).with(42, I18n.t("telegram.replies.no_reply"))

    connection.deliver_reply(chat, bot: bot)
  end
end
