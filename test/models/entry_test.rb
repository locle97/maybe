require "test_helper"

class EntryTest < ActiveSupport::TestCase
  test "external_id is unique per account" do
    account = accounts(:depository)
    attrs = { date: Date.current, amount: 10, currency: "USD", name: "x", entryable: Transaction.new, external_id: "sepay:1" }
    account.entries.create!(attrs)
    assert_raises(ActiveRecord::RecordNotUnique) { account.entries.create!(attrs.merge(entryable: Transaction.new)) }
    assert accounts(:credit_card).entries.create!(attrs.merge(entryable: Transaction.new)).persisted?
  end
end
