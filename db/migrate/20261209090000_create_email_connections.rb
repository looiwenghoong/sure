class CreateEmailConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :email_connections, id: :uuid do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :provider, null: false
      t.string :email_address, null: false
      t.boolean :enabled, null: false, default: true
      t.text :refresh_token
      t.string :history_id
      t.datetime :watch_expires_at
      t.datetime :last_synced_at
      t.text :last_error
      t.timestamps
    end
    add_index :email_connections, [ :user_id, :email_address ], unique: true

    create_table :email_senders, id: :uuid do |t|
      t.references :email_connection, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :pattern, null: false
      t.boolean :enabled, null: false, default: true
      t.timestamps
    end
    add_index :email_senders, [ :email_connection_id, :pattern ], unique: true

    create_table :email_messages, id: :uuid do |t|
      t.references :email_connection, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :entry, foreign_key: { on_delete: :nullify }, type: :uuid
      t.string :message_id, null: false
      t.string :sender
      t.string :subject
      t.datetime :received_at
      t.string :status, null: false
      t.jsonb :extracted, null: false, default: {}
      t.timestamps
    end
    add_index :email_messages, [ :email_connection_id, :message_id ], unique: true
    add_index :email_messages, [ :email_connection_id, :created_at ]
  end
end
