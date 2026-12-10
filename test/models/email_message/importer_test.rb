require "test_helper"

class EmailMessage::ImporterTest < ActiveSupport::TestCase
  include ProviderTestHelper

  setup do
    @email = email_connections(:gmail).email_messages.create!(
      message_id: "m1", sender: "alerts@bank.example", subject: "Card used", received_at: Time.zone.parse("2026-12-09 10:00"), status: "pending"
    )
    @account = accounts(:depository)
    @gmail = mock("gmail")
    EmailConnection.any_instance.stubs(:gmail).returns(@gmail)
    Ai.stubs(:available?).with(:extract_email, anything).returns(true)
    @llm = mock("llm")
    Provider::Registry.stubs(:preferred_llm_provider).returns(@llm)
  end

  test "records the transaction in the sender's account" do
    @gmail.expects(:raw_message).with("m1").returns(alert_email)
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Coffee Shop", date: "2026-12-09", category: "food & drink")

    assert_difference "@account.entries.count", 1 do
      @email.import!
    end

    assert @email.reload.recorded?
    entry = @email.entry
    assert_equal [ @account, BigDecimal("23.5"), "Coffee Shop", "email", "m1" ], [ entry.account, entry.amount, entry.name, entry.source, entry.external_id ]
    assert_equal categories(:food_and_drink), entry.transaction.category
  end

  test "links a matching transaction that is already there instead of adding another" do
    existing = @account.entries.create!(name: "COFFEE SHOP 123", date: Date.new(2026, 12, 10), amount: 23.5, currency: "USD", entryable: Transaction.new)
    @gmail.expects(:raw_message).returns(alert_email)
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Coffee Shop", date: "2026-12-09")

    assert_no_difference "Entry.count" do
      @email.import!
    end

    assert @email.reload.matched_existing?
    assert_equal existing, @email.entry
  end

  test "records a repeat purchase rather than matching the day before's" do
    @account.entries.create!(name: "Coffee Shop", date: Date.new(2026, 12, 8), amount: 23.5, currency: "USD", entryable: Transaction.new)
    @gmail.expects(:raw_message).returns(alert_email)
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Coffee Shop", date: "2026-12-09")

    assert_difference "@account.entries.count", 1 do
      @email.import!
    end
    assert @email.reload.recorded?
  end

  test "skips mail Google couldn't verify came from the sender" do
    @gmail.expects(:raw_message).returns(alert_email(auth: "mx.google.com; dkim=fail header.i=@bank.example; dmarc=fail header.from=bank.example"))
    @llm.expects(:chat_response).never

    @email.import!

    assert @email.reload.skipped?
    assert_equal "unverified_sender", @email.extracted["reason"]
  end

  test "skips emails that don't report a transaction" do
    @gmail.expects(:raw_message).returns(alert_email)
    reply(is_transaction: false)

    assert_no_difference "Entry.count" do
      @email.import!
    end
    assert @email.reload.skipped?
  end

  test "waits while AI is off" do
    Ai.stubs(:available?).with(:extract_email, anything).returns(false)
    @gmail.expects(:raw_message).never

    @email.import!

    assert @email.reload.pending?
  end

  private
    def reply(data)
      response = Provider::LlmConcept::ChatResponse.new(
        id: "1", model: "gpt-4.1", function_requests: [],
        messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "```json\n#{data.to_json}\n```") ]
      )
      @llm.expects(:chat_response).returns(provider_success_response(response))
    end

    def alert_email(auth: "mx.google.com; dkim=pass header.i=@bank.example header.s=s1; dmarc=pass (p=REJECT) header.from=bank.example")
      Mail.new(<<~EMAIL)
        Authentication-Results: #{auth}
        From: Bank <alerts@bank.example>
        Subject: Card used
        Content-Type: text/plain

        Your card was charged USD 23.50 at Coffee Shop.
      EMAIL
    end
end
