class CreateTelegramConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :telegram_connections, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid, index: { unique: true }
      t.bigint :telegram_chat_id, null: false
      t.string :telegram_username
      t.datetime :linked_at, null: false
      t.timestamps
    end
    add_index :telegram_connections, :telegram_chat_id, unique: true

    add_column :chats, :source, :string, null: false, default: "web"
  end
end
