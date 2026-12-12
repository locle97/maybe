require "test_helper"

class Provider::DiscordTest < ActiveSupport::TestCase
  include WebMock::API
  setup do
    @discord = Provider::Discord.new(bot_token: "tok", public_key: "00", channel_id: "123")
  end

  test "create_message posts to channel with bot auth" do
    stub_request(:post, "https://discord.com/api/v10/channels/123/messages")
      .with(headers: { "Authorization" => "Bot tok" }, body: { content: "hi" }.to_json)
      .to_return(status: 200, body: { id: "9" }.to_json)

    assert_equal "9", @discord.create_message({ content: "hi" })["id"]
  end

  test "create_message raises on 500" do
    stub_request(:post, "https://discord.com/api/v10/channels/123/messages").to_return(status: 500, body: "")

    assert_raises(Provider::Discord::Error) { @discord.create_message({ content: "hi" }) }
  end

  test "valid_signature?" do
    key = OpenSSL::PKey.generate_key("ED25519")
    discord = Provider::Discord.new(bot_token: "tok", public_key: key.raw_public_key.unpack1("H*"), channel_id: "123")
    sig = key.sign(nil, "123" + "{}").unpack1("H*")

    assert discord.valid_signature?(raw_body: "{}", signature: sig, timestamp: "123")
    assert_not discord.valid_signature?(raw_body: "{ }", signature: sig, timestamp: "123")
    assert_not discord.valid_signature?(raw_body: "{}", signature: "zz", timestamp: "123")
    assert_not discord.valid_signature?(raw_body: "{}", signature: nil, timestamp: "123")
  end

  test "from_env nil when unset, present when set" do
    ClimateControl.modify(DISCORD_BOT_TOKEN: nil, DISCORD_PUBLIC_KEY: nil, DISCORD_CHANNEL_ID: nil) do
      assert_nil Provider::Discord.from_env
    end

    ClimateControl.modify(DISCORD_BOT_TOKEN: "t", DISCORD_PUBLIC_KEY: "ab", DISCORD_CHANNEL_ID: "1") do
      assert_equal "1", Provider::Discord.from_env.channel_id
    end
  end

  test "create_message posts to override channel when given" do
    stub_request(:post, "https://discord.com/api/v10/channels/777/messages")
      .with(body: { content: "override" }.to_json)
      .to_return(status: 200, body: { id: "777" }.to_json)

    assert_equal "777", @discord.create_message({ content: "override" }, channel_id: "777")["id"]
  end

  test "create_message falls back to default channel when override blank" do
    stub_request(:post, "https://discord.com/api/v10/channels/123/messages")
      .with(body: { content: "fallback" }.to_json)
      .to_return(status: 200, body: { id: "123" }.to_json)

    assert_equal "123", @discord.create_message({ content: "fallback" }, channel_id: "")["id"]
  end
end
