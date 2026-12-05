require "test_helper"

class WebhooksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @account = accounts(:depository)
    @user.api_keys.active.destroy_all
    @api_key = ApiKey.create!(user: @user, name: "Sepay RW", scopes: [ "read_write" ], display_key: "test_rw_#{SecureRandom.hex(8)}")
  end

  def payload(overrides = {})
    {
      "id" => 92704,
      "transactionDate" => "2024-07-02 11:08:33",
      "content" => "BHX 1234",
      "transferType" => "out",
      "transferAmount" => 50000
    }.merge(overrides)
  end

  def post_sepay(body, key: @api_key.display_key, account_id: @account.id, headers: nil)
    headers ||= key ? { "Authorization" => "Apikey #{key}" } : {}
    post webhooks_sepay_url(account_id: account_id), params: body.to_json, headers: headers.merge("Content-Type" => "application/json")
  end

  test "revoked key is unauthorized" do
    @api_key.revoke!

    assert_no_difference "Entry.count" do
      post_sepay(payload)
    end
    assert_response :unauthorized
  end

  test "expired key is unauthorized" do
    @api_key.update_column(:expires_at, 1.day.ago)

    assert_no_difference "Entry.count" do
      post_sepay(payload)
    end
    assert_response :unauthorized
  end

  test "successful auth updates last_used_at" do
    post_sepay(payload)

    assert_not_nil @api_key.reload.last_used_at
  end

  test "records transfer and returns exact success body" do
    assert_difference "Entry.count", 1 do
      post_sepay(payload)
    end

    assert_response :ok
    assert_equal({ "success" => true }, response.parsed_body)
    assert_enqueued_with(job: DiscordNotifyTransactionJob)
  end

  test "duplicate returns success without new entry" do
    post_sepay(payload)

    assert_no_difference "Entry.count" do
      post_sepay(payload)
    end
    assert_response :ok
    assert_equal({ "success" => true }, response.parsed_body)
  end

  test "rejects missing, wrong-scheme, unknown and read-only keys" do
    read_only = ApiKey.create!(user: @user, name: "RO", scopes: [ "read" ], display_key: "test_ro_#{SecureRandom.hex(8)}", source: "mobile")

    [
      {},
      { "Authorization" => "Bearer #{@api_key.display_key}" },
      { "Authorization" => "Apikey nope" },
      { "Authorization" => "Apikey #{read_only.display_key}" }
    ].each do |headers|
      assert_no_difference "Entry.count" do
        post_sepay(payload, headers: headers)
      end
      assert_response :unauthorized
      assert_equal false, response.parsed_body["success"]
    end
  end

  test "account from another family is 404" do
    other = families(:empty).accounts.create!(name: "Other", balance: 0, currency: "USD", accountable: Depository.new)

    assert_no_difference "Entry.count" do
      post_sepay(payload, account_id: other.id)
    end
    assert_response :not_found
  end

  test "malformed payload is 400" do
    assert_no_difference "Entry.count" do
      post webhooks_sepay_url(account_id: @account.id), params: "not json",
        headers: { "Authorization" => "Apikey #{@api_key.display_key}", "Content-Type" => "text/plain" }
      assert_response :bad_request

      post_sepay(payload.except("transferAmount"))
      assert_response :bad_request
    end
  end

  test "form-encoded payload is accepted" do
    assert_difference "Entry.count", 1 do
      post webhooks_sepay_url(account_id: @account.id),
        params: { id: "5", transactionDate: "2024-07-02 11:08:33", transferType: "out", transferAmount: "1000", content: "x" },
        headers: { "Authorization" => "Apikey #{@api_key.display_key}" }
    end
    assert_response :ok
  end

  test "discord failure does not affect response" do
    DiscordNotifyTransactionJob.stubs(:perform_later).raises(StandardError, "redis down")
    Sentry.expects(:capture_exception).once

    assert_difference "Entry.count", 1 do
      post_sepay(payload)
    end

    assert_response :ok
    assert_equal({ "success" => true }, response.parsed_body)
  end

  test "invalid JSON body with json content type is 400" do
    assert_no_difference "Entry.count" do
      post webhooks_sepay_url(account_id: @account.id), params: "not json",
        headers: { "Authorization" => "Apikey #{@api_key.display_key}", "Content-Type" => "application/json" }
    end

    assert_response :bad_request
    assert_equal false, response.parsed_body["success"]
  end

  def post_discord(body, key:, signature: nil, timestamp: "1700000000")
    signature ||= key.sign(nil, timestamp + body).unpack1("H*")
    post webhooks_discord_url, params: body, headers: {
      "Content-Type" => "application/json", "X-Signature-Ed25519" => signature, "X-Signature-Timestamp" => timestamp
    }
  end

  def with_discord_env(key, &block)
    ClimateControl.modify(DISCORD_PUBLIC_KEY: key.raw_public_key.unpack1("H*"), DISCORD_BOT_TOKEN: "t", DISCORD_CHANNEL_ID: "1", &block)
  end

  test "discord signed ping returns pong" do
    key = OpenSSL::PKey.generate_key("ED25519")
    with_discord_env(key) { post_discord('{"type":1}', key: key) }

    assert_response :ok
    assert_equal({ "type" => 1 }, response.parsed_body)
  end

  test "discord bad signature is unauthorized" do
    key = OpenSSL::PKey.generate_key("ED25519")
    with_discord_env(key) { post_discord('{"type":1}', key: key, signature: "00" * 64) }

    assert_response :unauthorized
  end

  test "discord unconfigured is unauthorized" do
    key = OpenSSL::PKey.generate_key("ED25519")
    ClimateControl.modify(DISCORD_PUBLIC_KEY: nil, DISCORD_BOT_TOKEN: nil, DISCORD_CHANNEL_ID: nil) do
      post_discord('{"type":1}', key: key)
    end

    assert_response :unauthorized
  end
end
