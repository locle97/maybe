class DiscordDailySummaryMessage
  CONTENT_BUDGET = 1900

  attr_reader :account, :date

  def initialize(account, date:)
    @account = account
    @date = date
  end

  def to_h
    { content: content, allowed_mentions: { parse: [] } }
  end

  private
    def content
      lines = summary_lines + [ "", "📂 Giao dịch hôm nay (#{entries.size}):" ]
      return (lines + [ "  Không có giao dịch nào" ]).join("\n") if entries.empty?

      text = lines.join("\n")
      entries.each_with_index do |entry, index|
        line = transaction_line(entry)

        if text.length + line.length + 1 > CONTENT_BUDGET
          return text + "\n…và #{entries.size - index} giao dịch khác"
        end

        text += "\n" + line
      end
      text
    end

    def summary_lines
      [
        "📊 Tổng kết ngày #{date.strftime("%d/%m/%Y")} — #{account.name}",
        "💰 Số dư còn lại (tháng): #{money(monthly_income - monthly_spending, family_currency)}",
        "📈 Thu nhập tháng: #{money(monthly_income, family_currency)}",
        "📉 Chi tiêu tháng: #{money(monthly_spending, family_currency)}",
        "🔴 Tổng chi hôm nay: #{money(entries.select { |e| e.amount.positive? }.sum(&:amount))}",
        "🟢 Tổng thu hôm nay: #{money(entries.select { |e| e.amount.negative? }.sum(&:amount).abs)}"
      ]
    end

    def transaction_line(entry)
      category = entry.entryable.category&.name || "Uncategorized"
      "- #{entry.name} (#{category}): #{money(entry.amount.abs)}"
    end

    def entries
      @entries ||= account.entries
        .where(entryable_type: "Transaction", date: date, excluded: false)
        .includes(entryable: :category)
        .order(:created_at)
        .to_a
    end

    def budget
      return @budget if defined?(@budget)

      @budget = Budget.find_or_bootstrap(account.family, start_date: date.beginning_of_month)
    end

    def monthly_income
      budget ? budget.actual_income.to_d : 0
    end

    def monthly_spending
      budget ? budget.actual_spending.to_d : 0
    end

    # Monthly budget totals are family-wide, in the family's currency.
    def family_currency
      account.family.currency
    end

    def money(value, currency = account.currency)
      return Money.new(value, currency).format unless currency == "VND"

      digits = value.abs.round.to_i.to_s.reverse.scan(/\d{1,3}/).join(".").reverse
      "#{"-" if value.negative?}#{digits} ₫"
    end
end
