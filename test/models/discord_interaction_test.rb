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
end
