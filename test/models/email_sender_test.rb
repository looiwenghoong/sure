require "test_helper"

class EmailSenderTest < ActiveSupport::TestCase
  test "matches an exact address or a whole domain" do
    address = EmailSender.new(pattern: "alerts@bank.com")
    domain = EmailSender.new(pattern: "@bank.com")

    assert address.matches?("alerts@bank.com")
    assert_not address.matches?("other@bank.com")
    assert domain.matches?("other@bank.com")
    assert_not domain.matches?("x@evilbank.com")
  end

  setup do
    @connection = email_connections(:gmail)
  end

  test "accepts an exact address or a whole domain, normalized" do
    assert @connection.email_senders.new(pattern: " Alerts@Card.Example ", account: accounts(:credit_card)).valid?

    sender = @connection.email_senders.create!(pattern: "@Grab.com", account: accounts(:credit_card))
    assert_equal "@grab.com", sender.pattern
  end

  test "rejects patterns that are neither an address nor a domain" do
    [ "grab.com", "@grab", "not an email", "@" ].each do |pattern|
      assert_not @connection.email_senders.new(pattern: pattern, account: accounts(:depository)).valid?, pattern
    end
  end

  test "requires an account the mailbox owner can write to" do
    connection = users(:family_member).email_connections.create!(provider: "gmail", email_address: "member@example.com")
    sender = connection.email_senders.new(pattern: "alerts@bank.example", account: accounts(:depository))

    assert_not sender.valid?
    assert sender.errors.added?(:account, :invalid)
  end

  test "reads the user's own card or account number, not a payee's or a phone number" do
    {
      "Paid at Cafe on your debit card ending 1111." => "1111",
      "Sent to Mobile No. ending 3333 From: A/C ending 2222" => "2222",
      "Charged to yr credit card ****4444" => "4444",
      "Charged to your credit card 5555" => "5555",
      "Card number XXXX XXXX XXXX 6666" => "6666",
      "From: Me A/C ending 0016 To: other bank A/C ending 2293" => "0016",
      "From: Someone To: Your DBS/ POSB account ending 0016" => "0016",
      "Your account 123456789 limit changed" => nil
    }.each { |text, number| assert_equal number, EmailSender.card_number(text), text }
  end

  test "reads where a transfer went, not the account it came from" do
    assert_equal [ "Looi cimb", "6387" ], EmailSender.payee("From: Me A/C ending 0016 To: Looi cimb A/C ending 6387")
    assert_equal [ "DBS/POSB MasterCard Platinum", "1191" ],
      EmailSender.payee("From: Me (A/C ending 0316)\nTo: DBS/POSB MasterCard Platinum (Ref ending 1191)")
    assert_equal [ "OCBC Visa", "4321" ], EmailSender.payee("From: Me A/C ending 0016 To: OCBC Visa ****4321")
    assert_equal [ "UOB", "5678" ], EmailSender.payee("From: Me A/C ending 0016 To: UOB Card No. XXXX-XXXX-XXXX-5678")
    assert_equal [ "Citi Policy", "9876" ], EmailSender.payee("To: Citi Policy ending with 9876")
    assert_nil EmailSender.payee("To: SP Services ref 12345678")
    assert_nil EmailSender.payee("To: Merchant ABC\nAmount: SGD 12.00 card ending 1111")
    assert_nil EmailSender.payee("From: Someone To: Your DBS/ POSB account ending 0016")
    assert_nil EmailSender.payee("Paid at Cafe on your debit card ending 1111")
  end

  test "routes one sender to several accounts by card number" do
    @connection.email_senders.create!(pattern: "alerts@bank.example", account_last4: "9999", account: accounts(:credit_card))

    assert_not @connection.email_senders.new(pattern: "alerts@bank.example", account_last4: "9999", account: accounts(:depository)).valid?
    assert_not @connection.email_senders.new(pattern: "alerts@bank.example", account: accounts(:depository)).valid?, "fixture already has the no-number route"
    assert_not @connection.email_senders.new(pattern: "alerts@bank.example", account_last4: "12a4", account: accounts(:depository)).valid?
  end

  test "adding a route for a waiting card imports its emails again" do
    waiting = @connection.email_messages.create!(message_id: "w1", sender: "alerts@bank.example", status: "low_confidence",
      extracted: { "reason" => "no_route", "route_pattern" => "alerts@bank.example", "account_last4" => "7777" })
    other = @connection.email_messages.create!(message_id: "w2", sender: "alerts@bank.example", status: "low_confidence",
      extracted: { "reason" => "no_route", "route_pattern" => "alerts@bank.example", "account_last4" => "8888" })

    assert_enqueued_with(job: EmailImportJob, args: [ waiting ]) do
      @connection.email_senders.create!(pattern: "alerts@bank.example", account_last4: "7777", account: accounts(:credit_card))
    end
    assert waiting.reload.pending?
    assert other.reload.low_confidence?
  end
end
