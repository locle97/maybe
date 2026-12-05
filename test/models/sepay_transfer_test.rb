require "test_helper"

class SepayTransferTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:depository)
  end

  def payload(overrides = {})
    {
      "id" => 92704,
      "transactionDate" => "2024-07-02 11:08:33",
      "content" => "BHX 1234",
      "transferType" => "out",
      "transferAmount" => 50000,
      "description" => "x"
    }.merge(overrides)
  end

  def record(overrides = {})
    SepayTransfer.new(account: @account, payload: payload(overrides)).record
  end

  test "records an outgoing transfer" do
    result = record

    assert_equal :created, result.status
    entry = result.entry
    assert_equal 50000, entry.amount
    assert_equal "BHX 1234", entry.name
    assert_equal "BHX 1234", entry.notes
    assert_equal Date.new(2024, 7, 2), entry.date
    assert_equal "sepay:92704", entry.external_id
    assert_equal @account.currency, entry.currency
  end

  test "incoming transfer is negative" do
    result = record("transferType" => "in", "transferAmount" => 5000000)

    assert_equal(-5000000, result.entry.amount)
  end

  test "duplicate id records nothing" do
    record

    assert_no_difference "Entry.count" do
      assert_equal :duplicate, record.status
    end
  end

  test "race on unique index is a duplicate" do
    Entry.any_instance.stubs(:save!).raises(ActiveRecord::RecordNotUnique)

    assert_equal :duplicate, record.status
  end

  test "test ping id 0 is ignored" do
    assert_no_difference "Entry.count" do
      result = record("id" => 0)
      assert_equal :ignored, result.status
      assert_nil result.entry
    end
  end

  test "numeric string amount accepted" do
    assert_equal 50000, record("transferAmount" => "50000").entry.amount
  end

  test "invalid payload raises" do
    [
      payload.except("transactionDate"),
      payload("transferType" => "sideways"),
      payload("transferAmount" => 0)
    ].each do |bad|
      assert_raises SepayTransfer::InvalidPayload do
        SepayTransfer.new(account: @account, payload: bad).record
      end
    end
  end

  test "applies active rules and syncs" do
    Transaction.any_instance.expects(:apply_active_rules!).once
    Entry.any_instance.expects(:sync_account_later).once

    record
  end

  test "post-save failures still return created" do
    Transaction.any_instance.stubs(:apply_active_rules!).raises(StandardError, "boom")
    Sentry.expects(:capture_exception).once

    result = record

    assert_equal :created, result.status
    assert Entry.exists?(result.entry.id)
  end

  test "rule failure does not skip account sync" do
    Transaction.any_instance.stubs(:apply_active_rules!).raises(StandardError, "boom")
    Entry.any_instance.expects(:sync_account_later).once

    assert_equal :created, record.status
  end
end
