require "test_helper"

class DiscordDailySummaryJobTest < ActiveJob::TestCase
  def with_discord(&block)
    ClimateControl.modify(DISCORD_BOT_TOKEN: "t", DISCORD_PUBLIC_KEY: "ab", DISCORD_CHANNEL_ID: "1", &block)
  end

  test "no-op when discord is not configured" do
    accounts(:depository).update!(discord_summary_enabled: true)
    Provider::Discord.any_instance.expects(:create_message).never

    ClimateControl.modify(DISCORD_BOT_TOKEN: nil, DISCORD_PUBLIC_KEY: nil, DISCORD_CHANNEL_ID: nil) do
      DiscordDailySummaryJob.perform_now
    end
  end

  test "posts only for enabled accounts with their channel" do
    account = accounts(:depository)
    account.update!(discord_summary_enabled: true, discord_summary_channel_id: "555")
    payload = DiscordDailySummaryMessage.new(account, date: Date.current).to_h

    Provider::Discord.any_instance.expects(:create_message).with(payload, channel_id: "555").once

    with_discord { DiscordDailySummaryJob.perform_now }
  end

  test "blank channel passes through for default fallback" do
    accounts(:depository).update!(discord_summary_enabled: true, discord_summary_channel_id: "")

    Provider::Discord.any_instance.expects(:create_message).with(anything, channel_id: "").once

    with_discord { DiscordDailySummaryJob.perform_now }
  end

  test "continues after one account fails" do
    accounts(:depository).update!(discord_summary_enabled: true)
    accounts(:credit_card).update!(discord_summary_enabled: true)

    Provider::Discord.any_instance.expects(:create_message).twice
      .raises(Provider::Discord::Error.new("boom")).then.returns({})

    with_discord do
      assert_nothing_raised { DiscordDailySummaryJob.perform_now }
    end
  end

  test "uses family timezone for today, falls back when nil" do
    account = accounts(:depository)
    account.update!(discord_summary_enabled: true)
    Provider::Discord.any_instance.stubs(:create_message).returns({})

    travel_to Time.utc(2026, 12, 12, 18, 0) do
      account.family.update!(timezone: "Asia/Ho_Chi_Minh")
      DiscordDailySummaryMessage.expects(:new).with(account, date: Date.new(2026, 12, 13)).returns(stub(to_h: {}))
      with_discord { DiscordDailySummaryJob.perform_now }

      account.family.update!(timezone: nil)
      DiscordDailySummaryMessage.expects(:new).with(account, date: Date.new(2026, 12, 12)).returns(stub(to_h: {}))
      with_discord { DiscordDailySummaryJob.perform_now }
    end
  end

  test "schedule entry exists" do
    entry = YAML.load_file(Rails.root.join("config/schedule.yml"))["discord_daily_summary"]

    assert_equal "DiscordDailySummaryJob", entry["class"]
    assert_equal "0 23 * * * Asia/Ho_Chi_Minh", entry["cron"]
  end

  test "sends for given account even when not enabled" do
    account = accounts(:depository)
    account.update!(discord_summary_enabled: false, discord_summary_channel_id: "555")

    Provider::Discord.any_instance.expects(:create_message).with(anything, channel_id: "555").once

    with_discord { DiscordDailySummaryJob.perform_now(account) }
  end
end
