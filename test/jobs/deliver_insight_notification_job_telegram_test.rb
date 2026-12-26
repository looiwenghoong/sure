require "test_helper"

class DeliverInsightNotificationJobTelegramTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @insight = insights(:cash_flow_warning)
    @connection = TelegramConnection.link!(user: @user, telegram_id: 42, username: nil)
    TelegramConnection::Bot.stubs(:configured?).returns(true)
  end

  test "sends the insight's title and body to the linked chat" do
    delivery = enqueue_delivery
    TelegramConnection::Bot.any_instance.expects(:send_markdown)
      .with(42, "You have a new insight\n\n**#{@insight.title}**\n\n#{@insight.body}")

    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)

    assert_equal "accepted", delivery.reload.status
  end

  test "users who turned insight alerts off get none" do
    @connection.update!(insight_alerts_enabled: false)

    PushDelivery.record_for_insight!(@insight)

    assert_not PushDelivery.exists?(subscription: @connection)
  end

  test "a refused send is recorded as rejected and keeps the connection" do
    delivery = enqueue_delivery
    TelegramConnection::Bot.any_instance.stubs(:send_markdown)
      .raises(TelegramConnection::Bot::Error, "Forbidden: bot was blocked by the user")

    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)

    assert_equal "rejected", delivery.reload.status
    assert TelegramConnection.exists?(@connection.id)
  end

  test "a Telegram outage is retried" do
    delivery = enqueue_delivery
    TelegramConnection::Bot.any_instance.stubs(:send_markdown)
      .raises(TelegramConnection::Bot::TransientError, "Telegram is unavailable")

    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    end
    assert_not_equal "accepted", delivery.reload.status
  end

  private
    def enqueue_delivery
      PushDelivery.record_for_insight!(@insight)
      PushDelivery.enqueue_insight_deliveries(@insight)
      PushDelivery.find_by!(subscription: @connection, insight: @insight,
        insight_version: @insight.notification_version)
    end
end
