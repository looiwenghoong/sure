class AssistantResponseJob < ApplicationJob
  queue_as :ai_high_priority

  def perform(message, assistant_message = nil)
    ChatReservation.while_chat_runs { message.request_response(assistant_message: assistant_message) }
    TelegramReplyJob.perform_later(message.chat) if message.chat.telegram?
  ensure
    # Hold background AI jobs back so a reply to this answer runs next.
    message.chat.hold_reservation
  end
end
