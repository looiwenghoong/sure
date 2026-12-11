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
    assert_empty entry.locked_attributes, "rules must be able to rename email transactions"
    assert_empty entry.transaction.locked_attributes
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

  test "records into the account chosen for the card the email names" do
    email_connections(:gmail).email_senders.create!(pattern: "alerts@bank.example", account_last4: "4321", account: accounts(:credit_card))
    @gmail.expects(:raw_message).returns(alert_email(body: "Your credit card ending 4321 was charged USD 23.50 at Coffee Shop."))
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Coffee Shop", date: "2026-12-09")

    @email.import!

    assert @email.reload.recorded?
    assert_equal accounts(:credit_card), @email.entry.account
  end

  test "holds an unknown card for an account instead of guessing one" do
    email_connections(:gmail).email_senders.create!(pattern: "alerts@bank.example", account_last4: "4321", account: accounts(:credit_card))
    @gmail.expects(:raw_message).returns(alert_email(body: "Your debit card ending 9999 was charged USD 23.50 at Coffee Shop."))
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Coffee Shop", date: "2026-12-09")

    assert_no_difference "Entry.count" do
      @email.import!
    end

    assert @email.reload.low_confidence?
    assert_equal [ "no_route", "9999", "alerts@bank.example" ], @email.extracted.values_at("reason", "account_last4", "route_pattern")
    assert_equal({ [ "alerts@bank.example", "9999" ] => 1 }, email_connections(:gmail).waiting_cards)
  end

  test "records money sent to the user's own account as a transfer" do
    email_connections(:gmail).email_payees.create!(pattern: "alerts@bank.example", last4: "6387", account: accounts(:credit_card))
    @gmail.expects(:raw_message).returns(alert_email(body: "Amount: USD 23.50 From: Me A/C ending 0016 To: Looi cimb A/C ending 6387"))
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Looi cimb", date: "2026-12-09")

    @email.import!

    transfer = @email.reload.entry.transaction.transfer
    assert @email.recorded?
    assert_equal [ accounts(:depository), accounts(:credit_card) ], [ transfer.from_account, transfer.to_account ]
  end

  test "records money sent to the user's account outside Sure as not spending" do
    email_connections(:gmail).email_payees.create!(pattern: "alerts@bank.example", last4: "2293")
    @gmail.expects(:raw_message).returns(alert_email(body: "Amount: USD 23.50 From: Me A/C ending 0016 To: standard chartered A/C ending 2293"))
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Standard Chartered", date: "2026-12-09")

    @email.import!

    assert @email.reload.recorded?
    assert_equal [ accounts(:depository), "funds_movement" ], [ @email.entry.account, @email.entry.transaction.kind ]
  end

  test "records money sent to an unknown payee as spending" do
    @gmail.expects(:raw_message).returns(alert_email(body: "Amount: USD 23.50 From: Me A/C ending 0016 To: Jane A/C ending 4444"))
    reply(is_transaction: true, amount: 23.5, currency: "USD", direction: "expense", merchant: "Jane", date: "2026-12-09")

    @email.import!

    assert_equal [ "standard", "4444" ], [ @email.reload.entry.transaction.kind, @email.extracted["payee_last4"] ]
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

    def alert_email(auth: "mx.google.com; dkim=pass header.i=@bank.example header.s=s1; dmarc=pass (p=REJECT) header.from=bank.example",
                    body: "Your card was charged USD 23.50 at Coffee Shop.")
      Mail.new(<<~EMAIL)
        Authentication-Results: #{auth}
        From: Bank <alerts@bank.example>
        Subject: Card used
        Content-Type: text/plain

        #{body}
      EMAIL
    end
end
