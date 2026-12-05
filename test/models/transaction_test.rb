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
end
