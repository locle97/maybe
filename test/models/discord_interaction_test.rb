require "test_helper"

class DiscordInteractionTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @account = @family.accounts.create!(name: "VND", balance: 0, currency: "VND", accountable: Depository.new)
    @transaction = create_transaction(account: @account, amount: 50000, currency: "VND", name: "BHX 1234").transaction
    @entry = @transaction.entry
  end

  def interaction(payload)
    DiscordInteraction.new(payload).response
  end

  test "ping" do
    assert_equal({ type: 1 }, interaction({ "type" => 1 }))
  end

  test "category select sets and locks category" do
    category = categories(:food_and_drink)
    response = interaction({ "type" => 3, "data" => { "custom_id" => "category:#{@transaction.id}", "values" => [ category.id ] } })

    assert_equal 7, response[:type]
    assert response[:data][:content].end_with?("✅ Food & Drink")
    assert_equal category, @transaction.reload.category
    assert @transaction.locked?(:category_id)
  end

  test "category from another family is rejected" do
    other = families(:empty).categories.create!(name: "Other", color: "#000000", lucide_icon: "shapes")
    response = interaction({ "type" => 3, "data" => { "custom_id" => "category:#{@transaction.id}", "values" => [ other.id ] } })

    assert_equal 4, response[:type]
    assert_equal 64, response[:data][:flags]
    assert_nil @transaction.reload.category
  end

  test "skip excludes entry" do
    response = interaction({ "type" => 3, "data" => { "custom_id" => "skip:#{@transaction.id}" } })

    assert_equal 7, response[:type]
    assert_equal [], response[:data][:components]
    assert @entry.reload.excluded?
  end

  test "note opens modal" do
    response = interaction({ "type" => 3, "data" => { "custom_id" => "note:#{@transaction.id}" } })

    assert_equal 9, response[:type]
    assert_equal "note_modal:#{@transaction.id}", response[:data][:custom_id]
  end

  test "modal submit renames and locks entry name" do
    payload = { "type" => 5, "data" => { "custom_id" => "note_modal:#{@transaction.id}",
      "components" => [ { "components" => [ { "custom_id" => "note", "value" => " Lunch with team " } ] } ] } }
    response = interaction(payload)

    assert_equal 7, response[:type]
    assert_equal "Lunch with team", @entry.reload.name
    assert @entry.locked?(:name)
    assert_not @transaction.reload.locked?(:name)
  end

  test "unknown transaction" do
    response = interaction({ "type" => 3, "data" => { "custom_id" => "skip:#{SecureRandom.uuid}" } })

    assert_equal 4, response[:type]
    assert_equal "Transaction not found", response[:data][:content]
  end

  def submit_rule(keyword)
    interaction({ "type" => 5, "data" => { "custom_id" => "rule_modal:#{@transaction.id}",
      "components" => [ { "components" => [ { "custom_id" => "keyword", "value" => keyword } ] } ] } })
  end

  test "rule button opens modal prefilled with guess" do
    @transaction.update!(category: categories(:food_and_drink))
    response = interaction({ "type" => 3, "data" => { "custom_id" => "rule:#{@transaction.id}" } })
    input = response[:data][:components][0][:components][0]

    assert_equal 9, response[:type]
    assert_equal "rule_modal:#{@transaction.id}", response[:data][:custom_id]
    assert_equal "BHX", input[:value]
    assert_equal "keyword", input[:custom_id]
    assert_equal "Keyword → Food & Drink", input[:label]
  end

  test "modal label is capped at 45 chars" do
    long = @family.categories.create!(name: "A" * 60, color: "#000000", lucide_icon: "shapes")
    @transaction.update!(category: long)
    response = interaction({ "type" => 3, "data" => { "custom_id" => "rule:#{@transaction.id}" } })
    assert_operator response[:data][:components][0][:components][0][:label].length, :<=, 45
  end

  test "modal prefill respects the 50 char input limit" do
    @entry.update!(notes: "X" * 80)
    @transaction.update!(category: categories(:food_and_drink))
    response = interaction({ "type" => 3, "data" => { "custom_id" => "rule:#{@transaction.id}" } })
    assert_equal 50, response[:data][:components][0][:components][0][:value].length
  end

  test "rule modal submit creates rule" do
    @transaction.update!(category: categories(:food_and_drink))
    response = nil
    assert_difference("@family.rules.count", 1) { response = submit_rule("BHX") }

    assert_equal 4, response[:type]
    assert_equal 64, response[:data][:flags]
    assert_equal "📌 Rule saved: name contains `BHX` → Food & Drink", response[:data][:content]
  end

  test "rule modal submit refuses duplicate, blank and missing category" do
    @transaction.update!(category: categories(:food_and_drink))
    assert_no_difference("Rule.count") do
      assert_equal "A rule for `Starbucks` already exists", submit_rule("Starbucks")[:data][:content]
      assert_equal "Keyword is required", submit_rule("  ")[:data][:content]
      @transaction.update!(category: nil)
      assert_equal "Choose a category first", submit_rule("BHX")[:data][:content]
    end
  end
end
