class AddBillMatchingTimeToFamilies < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :bill_matching_time, :time, null: false, default: "08:00"
    add_column :families, :bill_matching_ran_on, :date
  end
end
