class AddDiscordSummaryToAccounts < ActiveRecord::Migration[7.2]
  def change
    add_column :accounts, :discord_summary_enabled, :boolean, null: false, default: false
    add_column :accounts, :discord_summary_channel_id, :string
  end
end
