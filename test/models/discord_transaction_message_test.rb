require "test_helper"

class DiscordTransactionMessageTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @account = @family.accounts.create!(name: "VND", balance: 0, currency: "VND", accountable: Depository.new)
  end

  def build(amount: 50000, name: "BHX 1234", category: nil)
    create_transaction(account: @account, amount: amount, currency: "VND", name: name, category: category).transaction
  end

  def select_of(message)
    message[:components][0][:components][0]
  end

  test "pending message without category" do
    t = build
    message = DiscordTransactionMessage.new(t).to_h

    assert_equal "💰 Giao dịch mới — 50.000 ₫ (out)\n📋 BHX 1234\n❓ Uncategorized", message[:content]
    assert_equal "category:#{t.id}", select_of(message)[:custom_id]
    assert_equal [ "note:#{t.id}", "skip:#{t.id}" ], message[:components][1][:components].map { |b| b[:custom_id] }
  end

  test "categorized message marks default option" do
    category = categories(:food_and_drink)
    t = build(category: category)
    message = DiscordTransactionMessage.new(t, state: :categorized).to_h

    assert_equal "✅ Food & Drink", message[:content].lines.last
    assert select_of(message)[:options].find { |o| o[:value] == category.id }[:default]
  end

  test "save as rule button only when categorized" do
    t = build(category: categories(:food_and_drink))
    ids = DiscordTransactionMessage.new(t).to_h[:components][1][:components].map { |b| b[:custom_id] }
    assert_equal [ "note:#{t.id}", "rule:#{t.id}", "skip:#{t.id}" ], ids
  end

  test "skipped message has no components" do
    message = DiscordTransactionMessage.new(build, state: :skipped).to_h

    assert_equal "⏭ Skipped", message[:content].lines.last
    assert_equal [], message[:components]
  end

  test "income direction" do
    message = DiscordTransactionMessage.new(build(amount: -5000000)).to_h

    assert_includes message[:content], "5.000.000 ₫ (in)"
  end

  test "limits to 25 options filtered by classification" do
    30.times { |i| @family.categories.create!(name: "Inc #{i}", classification: "income", color: "#fd7f6f", lucide_icon: "shapes") }
    30.times { |i| @family.categories.create!(name: "Exp #{i}", classification: "expense", color: "#fd7f6f", lucide_icon: "shapes") }

    options = select_of(DiscordTransactionMessage.new(build(amount: -100)).to_h)[:options]
    assert_equal 25, options.size
    ids = @family.categories.where(classification: "income").pluck(:id)
    assert options.all? { |o| ids.include?(o[:value]) }
  end

  test "disables mention parsing" do
    assert_equal({ parse: [] }, DiscordTransactionMessage.new(build).to_h[:allowed_mentions])
  end

  test "falls back to first 25 alphabetical when classification filter yields none" do
    @family.categories.destroy_all
    30.times { |i| @family.categories.create!(name: "Exp #{format('%02d', i)}", classification: "expense", color: "#fd7f6f", lucide_icon: "shapes") }

    options = select_of(DiscordTransactionMessage.new(build(amount: -100)).to_h)[:options]
    assert_equal 25, options.size
    assert_equal "Exp 00", options.first[:label]
  end

  test "omits select row when family has no categories" do
    @family.categories.destroy_all
    t = build
    message = DiscordTransactionMessage.new(t).to_h

    assert_equal 1, message[:components].size
    assert_equal [ "note:#{t.id}", "skip:#{t.id}" ], message[:components][0][:components].map { |b| b[:custom_id] }
  end
end
