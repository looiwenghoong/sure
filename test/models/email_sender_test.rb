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
end
