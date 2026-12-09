# frozen_string_literal: true

# Records money moving between two of the user's accounts through
# Transfer::Creator, the same path the web transfer form uses, so both legs,
# balances and goal pledges behave as they do for a transfer entered by hand.
class Assistant::Function::CreateTransfer < Assistant::Function
  class << self
    def name
      "create_transfer"
    end

    def description
      <<~INSTRUCTIONS
        Records a transfer of money from one of the user's accounts to another,
        e.g. "moved 500 from savings to checking" or a credit card payment.
        Creates both sides at once, so don't also call create_transaction for it.

        Use get_accounts for the account ids. Both accounts must be ones the
        user can write to. amount is the positive amount leaving the source
        account, in its currency. For accounts in different currencies, pass
        exchange_rate (destination units per source unit) if the user gave one;
        otherwise the app's rate for that date is used.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[from_account_id to_account_id amount],
      properties: {
        from_account_id: { type: "string", description: "UUID of the account the money leaves." },
        to_account_id: { type: "string", description: "UUID of the account the money arrives in." },
        amount: { type: "number", description: "Positive amount leaving the source account, in its currency." },
        date: { type: "string", description: "ISO 8601 date (YYYY-MM-DD). Defaults to today." },
        exchange_rate: { type: "number", description: "Optional, for different currencies: destination units per one source unit." }
      }
    )
  end

  def call(params = {})
    from = writable_account(params["from_account_id"])
    to = writable_account(params["to_account_id"])
    return error("account_not_found", "Both accounts must exist and be writable by this user.") unless from && to
    return error("same_account", "The source and destination accounts must differ.") if from == to

    amount = BigDecimal(params["amount"].to_s, exception: false)
    return error("invalid_amount", "amount must be a positive number.") unless amount&.positive?

    date = params["date"].present? ? Date.iso8601(params["date"].to_s) : Date.current

    transfer = Transfer::Creator.new(
      family: family,
      source_account_id: from.id,
      destination_account_id: to.id,
      date: date,
      amount: amount,
      exchange_rate: params["exchange_rate"].presence
    ).create

    {
      success: true,
      transfer_id: transfer.id,
      message: "Transferred #{Money.new(amount, from.currency).format} from #{from.name} to #{to.name} on #{date.iso8601}."
    }
  rescue Date::Error
    error("invalid_date", "date must be an ISO 8601 date (YYYY-MM-DD).")
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    error("invalid_transfer", e.message)
  end

  private
    def writable_account(id)
      family.accounts.writable_by(user).find_by(id: id) if valid_uuid?(id)
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end
end
