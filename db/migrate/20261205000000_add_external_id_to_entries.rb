class AddExternalIdToEntries < ActiveRecord::Migration[7.2]
  def change
    add_column :entries, :external_id, :string
    add_index :entries, [ :account_id, :external_id ],
              unique: true,
              where: "external_id IS NOT NULL",
              name: "index_entries_on_account_id_and_external_id"
  end
end
