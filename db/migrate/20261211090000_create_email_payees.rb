class CreateEmailPayees < ActiveRecord::Migration[8.1]
  def change
    create_table :email_payees, id: :uuid do |t|
      t.references :email_connection, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.string :pattern, null: false
      t.string :last4, null: false
      t.references :account, type: :uuid, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :email_payees, [ :email_connection_id, :pattern, :last4 ], unique: true, name: "index_email_payees_on_connection_pattern_last4"
  end
end
