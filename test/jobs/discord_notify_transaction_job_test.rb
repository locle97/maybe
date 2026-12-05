require "test_helper"

class DiscordNotifyTransactionJobTest < ActiveJob::TestCase
  include EntriesTestHelper

  setup do
    @transaction = create_transaction(account: accounts(:depository), amount: 100).transaction
  end

  test "no-op when discord is not configured" do
    Provider::Discord.any_instance.expects(:create_message).never

    ClimateControl.modify(DISCORD_BOT_TOKEN: nil, DISCORD_PUBLIC_KEY: nil, DISCORD_CHANNEL_ID: nil) do
      DiscordNotifyTransactionJob.perform_now(@transaction)
    end
  end

  test "posts message when configured" do
    Provider::Discord.any_instance.expects(:create_message).with(DiscordTransactionMessage.new(@transaction).to_h).once

    ClimateControl.modify(DISCORD_BOT_TOKEN: "t", DISCORD_PUBLIC_KEY: "ab", DISCORD_CHANNEL_ID: "1") do
      DiscordNotifyTransactionJob.perform_now(@transaction)
    end
  end
end
