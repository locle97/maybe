require "test_helper"

class TransactionTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "Rule test", balance: 1000, currency: "USD", accountable: Depository.new)
    @category_a = @family.categories.create!(name: "Category A")
    @category_b = @family.categories.create!(name: "Category B")
  end

  test "apply_active_rules! ignores inactive rules" do
    entry = create_transaction(account: @account, name: "BHX 1")

    [ [ true, @category_a ], [ false, @category_b ] ].each do |active, category|
      Rule.create!(
        family: @family, resource_type: "transaction", active: active,
        conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: "BHX") ],
        actions: [ Rule::Action.new(action_type: "set_transaction_category", value: category.id) ]
      )
    end

    entry.transaction.apply_active_rules!

    assert_equal @category_a, entry.transaction.category
  end

  test "suggested_rule_keyword skips filler and digits" do
    t = create_transaction(account: @account, name: "x", notes: "Thanh toan BHX 12345").transaction
    assert_equal "BHX", t.suggested_rule_keyword
  end

  test "suggested_rule_keyword keeps first meaningful token" do
    t = create_transaction(account: @account, name: "x", notes: "QAHZUY6890 chuyen tien").transaction
    assert_equal "QAHZUY6890", t.suggested_rule_keyword
  end

  test "suggested_rule_keyword handles diacritics" do
    t = create_transaction(account: @account, name: "x", notes: "Chuyển tiền đến GRAB-123").transaction
    assert_equal "GRAB", t.suggested_rule_keyword
  end

  test "suggested_rule_keyword falls back to name and returns blank when nothing usable" do
    assert_equal "KFM", create_transaction(account: @account, name: "CK KFM", notes: nil).transaction.suggested_rule_keyword
    assert_equal "", create_transaction(account: @account, name: "chuyen tien 999", notes: nil).transaction.suggested_rule_keyword
  end

  test "create_category_rule! creates an active name rule" do
    t = create_transaction(account: @account, name: "BHX 1", category: @category_a).transaction
    rule = nil
    assert_difference("@family.rules.count", 1) { rule = t.create_category_rule!(" BHX ") }

    assert rule.active?
    assert_equal "BHX → Category A", rule.name
    c = rule.conditions.sole
    assert_equal [ "transaction_name", "like", "BHX" ], [ c.condition_type, c.operator, c.value ]
    a = rule.actions.sole
    assert_equal [ "set_transaction_category", @category_a.id ], [ a.action_type, a.value ]
  end

  test "create_category_rule! rejects case-insensitive duplicate" do
    family = families(:dylan_family) # fixture rule: transaction_name like "starbucks"
    account = family.accounts.create!(name: "D", balance: 0, currency: "USD", accountable: Depository.new)
    t = create_transaction(account: account, name: "x", category: categories(:food_and_drink)).transaction

    assert_no_difference("Rule.count") do
      assert_raises(Transaction::RuleExistsError) { t.create_category_rule!("Starbucks") }
    end
  end

  test "create_category_rule! does not touch existing transactions" do
    other = create_transaction(account: @account, name: "BHX old").transaction
    t = create_transaction(account: @account, name: "BHX 1", category: @category_a).transaction
    t.create_category_rule!("BHX")
    assert_nil other.reload.category
  end

  test "create_category_rule! requires keyword and category" do
    t = create_transaction(account: @account, name: "BHX 1").transaction
    assert_raises(ArgumentError) { t.create_category_rule!("BHX") }
    t.update!(category: @category_a)
    assert_raises(ArgumentError) { t.create_category_rule!("  ") }
  end
end
