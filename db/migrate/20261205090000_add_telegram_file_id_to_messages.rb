class AddTelegramFileIdToMessages < ActiveRecord::Migration[8.1]
  def change
    # A reference to a photo held by Telegram; the image itself is never stored.
    add_column :messages, :telegram_file_id, :string
  end
end
