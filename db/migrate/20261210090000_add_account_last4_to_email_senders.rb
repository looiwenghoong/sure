class AddAccountLast4ToEmailSenders < ActiveRecord::Migration[8.1]
  def change
    add_column :email_senders, :account_last4, :string
    remove_index :email_senders, [ :email_connection_id, :pattern ], unique: true
    add_index :email_senders, [ :email_connection_id, :pattern, :account_last4 ], unique: true, nulls_not_distinct: true,
      name: "index_email_senders_on_connection_pattern_last4"
  end
end
