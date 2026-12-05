class SepayTransfer
  class InvalidPayload < StandardError; end

  Result = Data.define(:status, :entry)

  def initialize(account:, payload:)
    @account = account
    @payload = payload
  end

  def record
    raise InvalidPayload, "id is required" if payload["id"].blank?
    return Result.new(status: :ignored, entry: nil) if payload["id"].to_s == "0"

    validate!

    return Result.new(status: :duplicate, entry: nil) if account.entries.exists?(external_id: external_id)

    entry = account.entries.new(
      name: name,
      notes: payload["content"],
      date: date,
      amount: amount,
      currency: account.currency,
      external_id: external_id,
      entryable: Transaction.new
    )

    begin
      entry.save!
    rescue ActiveRecord::RecordNotUnique
      return Result.new(status: :duplicate, entry: nil)
    end

    begin
      entry.transaction.apply_active_rules!
    rescue StandardError => e
      Sentry.capture_exception(e)
      Rails.logger.error("SepayTransfer rules failure: #{e.message}")
    end

    begin
      entry.sync_account_later
    rescue StandardError => e
      Sentry.capture_exception(e)
      Rails.logger.error("SepayTransfer sync enqueue failure: #{e.message}")
    end

    Result.new(status: :created, entry: entry)
  end

  private
    attr_reader :account, :payload

    def validate!
      raise InvalidPayload, "transactionDate is required" if payload["transactionDate"].blank?
      raise InvalidPayload, "transferType must be in or out" unless %w[in out].include?(payload["transferType"])
      raise InvalidPayload, "transferAmount must be a positive integer" unless transfer_amount.positive?
      date
    end

    def external_id
      "sepay:#{payload["id"]}"
    end

    def name
      payload["content"].presence || payload["description"].presence || "SePay transfer"
    end

    def date
      @date ||= Date.parse(payload["transactionDate"].to_s[0, 10])
    rescue Date::Error
      raise InvalidPayload, "transactionDate is invalid"
    end

    def transfer_amount
      @transfer_amount ||= begin
        Integer(payload["transferAmount"].to_s, 10)
      rescue ArgumentError
        raise InvalidPayload, "transferAmount must be a positive integer"
      end
    end

    def amount
      payload["transferType"] == "out" ? transfer_amount : -transfer_amount
    end
end
