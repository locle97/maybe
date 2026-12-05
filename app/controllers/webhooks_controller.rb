class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token
  skip_authentication

  # Relies on `params` being parsed before the action runs (StoreLocation
  # before_action touches it); otherwise params[:account_id] would raise inside
  # the action and be caught by the generic rescue (500) instead of this 400.
  rescue_from ActionDispatch::Http::Parameters::ParseError do |error|
    render json: { success: false, error: "invalid payload" }, status: :bad_request
  end

  def plaid
    webhook_body = request.body.read
    plaid_verification_header = request.headers["Plaid-Verification"]

    client = Provider::Registry.plaid_provider_for_region(:us)

    client.validate_webhook!(plaid_verification_header, webhook_body)

    PlaidItem::WebhookProcessor.new(webhook_body).process

    render json: { received: true }, status: :ok
  rescue => error
    Sentry.capture_exception(error)
    render json: { error: "Invalid webhook: #{error.message}" }, status: :bad_request
  end

  def plaid_eu
    webhook_body = request.body.read
    plaid_verification_header = request.headers["Plaid-Verification"]

    client = Provider::Registry.plaid_provider_for_region(:eu)

    client.validate_webhook!(plaid_verification_header, webhook_body)

    PlaidItem::WebhookProcessor.new(webhook_body).process

    render json: { received: true }, status: :ok
  rescue => error
    Sentry.capture_exception(error)
    render json: { error: "Invalid webhook: #{error.message}" }, status: :bad_request
  end

  def stripe
    stripe_provider = Provider::Registry.get_provider(:stripe)

    begin
      webhook_body = request.body.read
      sig_header = request.env["HTTP_STRIPE_SIGNATURE"]

      stripe_provider.process_webhook_later(webhook_body, sig_header)

      head :ok
    rescue JSON::ParserError => error
      Sentry.capture_exception(error)
      Rails.logger.error "JSON parser error: #{error.message}"
      head :bad_request
    rescue Stripe::SignatureVerificationError => error
      Sentry.capture_exception(error)
      Rails.logger.error "Stripe signature verification error: #{error.message}"
      head :bad_request
    end
  end

  def sepay
    api_key = authenticate_sepay_key
    return render json: { success: false, error: "unauthorized" }, status: :unauthorized unless api_key

    account = api_key.user.family.accounts.find_by(id: params[:account_id])
    return render json: { success: false, error: "account not found" }, status: :not_found unless account

    result = SepayTransfer.new(account: account, payload: sepay_payload).record
    notify_discord(result.entry.transaction) if result.status == :created

    render json: { success: true }, status: :ok
  rescue SepayTransfer::InvalidPayload, JSON::ParserError => error
    render json: { success: false, error: error.message }, status: :bad_request
  rescue => error
    Sentry.capture_exception(error)
    render json: { success: false, error: "internal error" }, status: :internal_server_error
  end

  def discord
    provider = Provider::Discord.from_env
    valid = provider&.valid_signature?(
      raw_body: request.raw_post,
      signature: request.headers["X-Signature-Ed25519"],
      timestamp: request.headers["X-Signature-Timestamp"]
    )

    unless valid
      Rails.logger.warn("Discord interaction rejected: invalid signature") if provider
      return head :unauthorized
    end

    render json: DiscordInteraction.new(JSON.parse(request.raw_post)).response
  end

  private
    def notify_discord(transaction)
      DiscordNotifyTransactionJob.perform_later(transaction)
    rescue StandardError => e
      Sentry.capture_exception(e)
      Rails.logger.error("Discord notify enqueue failed: #{e.message}")
    end

    def authenticate_sepay_key
      match = request.headers["Authorization"].to_s.match(/\AApikey (.+)\z/)
      return unless match

      api_key = ApiKey.find_by_value(match[1])
      return unless api_key&.active? && api_key.scopes&.include?("read_write")

      api_key.update_last_used!
      api_key
    end

    def sepay_payload
      payload = request.media_type.to_s.include?("json") ? JSON.parse(request.raw_post) : request.request_parameters
      raise SepayTransfer::InvalidPayload, "payload must be an object" unless payload.is_a?(Hash)

      payload.to_h.stringify_keys
    end
end
