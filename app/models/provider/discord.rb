class Provider::Discord
  class Error < Provider::Error; end

  API_BASE = "https://discord.com/api/v10".freeze

  attr_reader :channel_id

  def self.from_env
    token = ENV["DISCORD_BOT_TOKEN"]
    public_key = ENV["DISCORD_PUBLIC_KEY"]
    channel_id = ENV["DISCORD_CHANNEL_ID"]
    return nil if token.blank? || public_key.blank? || channel_id.blank?

    new(bot_token: token, public_key: public_key, channel_id: channel_id)
  end

  def initialize(bot_token:, public_key:, channel_id:)
    @bot_token = bot_token
    @public_key = public_key
    @channel_id = channel_id
  end

  def create_message(payload, channel_id: nil)
    response = client.post("channels/#{channel_id.presence || @channel_id}/messages") do |req|
      req.headers["Authorization"] = "Bot #{@bot_token}"
      req.headers["Content-Type"] = "application/json"
      req.body = payload.to_json
    end

    unless response.success?
      raise Error.new("Discord API error (#{response.status})", details: response.body)
    end

    JSON.parse(response.body)
  end

  def valid_signature?(raw_body:, signature:, timestamp:)
    return false if raw_body.nil? || signature.blank? || timestamp.blank?

    key = OpenSSL::PKey.new_raw_public_key("ED25519", [ @public_key ].pack("H*"))
    key.verify(nil, [ signature ].pack("H*"), timestamp.to_s + raw_body)
  rescue OpenSSL::PKey::PKeyError, ArgumentError
    false
  end

  private
    def client
      @client ||= Faraday.new(url: API_BASE + "/")
    end
end
