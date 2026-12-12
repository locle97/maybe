require "test_helper"

class DiscordDailySummaryMessageTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    travel_to Date.new(2026, 12, 12)
    @family = families(:dylan_family)
    @family.update!(currency: "VND")
    @account = @family.accounts.create!(name: "VCB", balance: 0, currency: "VND", accountable: Depository.new)
    Budget.stubs(:find_or_bootstrap).returns(OpenStruct.new(actual_income: 1_000_000, actual_spending: 400_000))
  end

  def content
    DiscordDailySummaryMessage.new(@account, date: Date.current).to_h[:content]
  end

  def add(amount:, name: "Transaction", category: nil, **attrs)
    create_transaction({ account: @account, amount: amount, currency: "VND", name: name, category: category }.merge(attrs))
  end

  test "includes header with date and account name" do
    assert content.start_with?("📊 Tổng kết ngày 12/12/2026 — VCB")
  end

  test "lists today's transactions with category and VND amounts" do
    add(amount: 432_749, name: "Coffee", category: categories(:food_and_drink))

    assert_includes content, "- Coffee (#{categories(:food_and_drink).name}): 432.749 ₫"
    assert_includes content, "🔴 Tổng chi hôm nay: 432.749 ₫"
    assert_includes content, "📂 Giao dịch hôm nay (1):"
  end

  test "income transactions counted in today's income" do
    add(amount: -500_000, name: "Salary")

    assert_includes content, "🟢 Tổng thu hôm nay: 500.000 ₫"
    assert_includes content, "🔴 Tổng chi hôm nay: 0 ₫"
  end

  test "ignores excluded, other-day and other-account transactions" do
    add(amount: 1000, excluded: true)
    add(amount: 2000, date: Date.yesterday)
    create_transaction(account: accounts(:depository), amount: 3000)

    assert_includes content, "📂 Giao dịch hôm nay (0):"
    assert_includes content, "  Không có giao dịch nào"
  end

  test "uncategorized transaction labelled Uncategorized" do
    add(amount: 10_000, name: "Grab")

    assert_includes content, "- Grab (Uncategorized): 10.000 ₫"
  end

  test "monthly lines use family budget" do
    assert_includes content, "💰 Số dư còn lại (tháng): 600.000 ₫"
    assert_includes content, "📈 Thu nhập tháng: 1.000.000 ₫"
    assert_includes content, "📉 Chi tiêu tháng: 400.000 ₫"
  end

  test "negative remaining balance keeps minus sign" do
    Budget.stubs(:find_or_bootstrap).returns(OpenStruct.new(actual_income: 100_000, actual_spending: 250_000))

    assert_includes content, "💰 Số dư còn lại (tháng): -150.000 ₫"
  end

  test "nil budget renders zeros" do
    Budget.stubs(:find_or_bootstrap).returns(nil)

    assert_includes content, "📈 Thu nhập tháng: 0 ₫"
    assert_includes content, "💰 Số dư còn lại (tháng): 0 ₫"
  end

  test "non-VND account uses Money formatting" do
    @account.update!(currency: "USD")
    create_transaction(account: @account, amount: 12.5, currency: "USD", name: "Lunch")

    assert_includes content, "- Lunch (Uncategorized): $12.50"
  end

  test "truncates long lists under 2000 chars" do
    80.times { |i| add(amount: 10_000, name: "Merchant name that is forty chars #{i.to_s.rjust(3, "0")}") }

    assert content.length <= 2000
    assert_match(/…và \d+ giao dịch khác\z/, content)
  end

  test "disables mentions" do
    assert_equal({ parse: [] }, DiscordDailySummaryMessage.new(@account, date: Date.current).to_h[:allowed_mentions])
  end

  test "monthly lines use family currency even when account currency differs" do
    @account.update!(currency: "USD")

    assert_includes content, "📈 Thu nhập tháng: 1.000.000 ₫"
    assert_includes content, "💰 Số dư còn lại (tháng): 600.000 ₫"
  end

  test "renders with a real budget" do
    Budget.unstub(:find_or_bootstrap)
    add(amount: 50_000, name: "Pho")

    assert_includes content, "📈 Thu nhập tháng: "
    assert_includes content, "- Pho (Uncategorized): 50.000 ₫"
  end
end
