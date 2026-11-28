require "test_helper"

class Assistant::Function::CreateTransferTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::CreateTransfer.new(@user)
    @from = accounts(:depository)
    @to = accounts(:credit_card)
  end

  test "is registered for the assistant and Telegram" do
    assert_includes Assistant.function_classes(@user), Assistant::Function::CreateTransfer
    assert_includes Assistant::TELEGRAM_FUNCTION_CLASSES, Assistant::Function::CreateTransfer
  end

  test "creates both legs of a transfer" do
    result = nil
    assert_difference "Transfer.count", 1 do
      result = @function.call("from_account_id" => @from.id, "to_account_id" => @to.id, "amount" => 500, "date" => "2026-11-20")
    end

    assert result[:success]
    transfer = Transfer.find(result[:transfer_id])
    assert_equal @from, transfer.outflow_transaction.entry.account
    assert_equal @to, transfer.inflow_transaction.entry.account
    assert_equal Date.new(2026, 11, 20), transfer.inflow_transaction.entry.date
    assert_includes result[:message], @to.name
  end

  test "defaults the date to today" do
    result = @function.call("from_account_id" => @from.id, "to_account_id" => @to.id, "amount" => 10)

    assert_equal Date.current, Transfer.find(result[:transfer_id]).outflow_transaction.entry.date
  end

  test "rejects bad input without creating anything" do
    assert_no_difference "Transfer.count" do
      assert_equal "same_account", @function.call("from_account_id" => @from.id, "to_account_id" => @from.id, "amount" => 10)[:error]
      assert_equal "invalid_amount", @function.call("from_account_id" => @from.id, "to_account_id" => @to.id, "amount" => -5)[:error]
      assert_equal "invalid_date", @function.call("from_account_id" => @from.id, "to_account_id" => @to.id, "amount" => 5, "date" => "yesterday")[:error]
      assert_equal "account_not_found", @function.call("from_account_id" => accounts(:depository).id, "to_account_id" => SecureRandom.uuid, "amount" => 5)[:error]
    end
  end

  test "refuses accounts from another family" do
    other = Assistant::Function::CreateTransfer.new(users(:empty))

    result = other.call("from_account_id" => @from.id, "to_account_id" => @to.id, "amount" => 5)

    assert_equal "account_not_found", result[:error]
  end
end
