class DiscordTransactionMessage
  MAX_OPTIONS = 25

  attr_reader :transaction, :state

  def initialize(transaction, state: :pending)
    @transaction = transaction
    @state = state.to_sym
  end

  def to_h
    { content: content, components: components, allowed_mentions: { parse: [] } }
  end

  private
    def entry
      transaction.entry
    end

    def income?
      entry.amount.negative?
    end

    def direction
      income? ? "in" : "out"
    end

    def content
      [
        "💰 Giao dịch mới — #{formatted_amount} (#{direction})",
        "📋 #{entry.name}",
        status_line
      ].join("\n")
    end

    def status_line
      category = transaction.category

      case state
      when :categorized then "✅ #{category&.name}"
      when :skipped then "⏭ Skipped"
      else category ? "🏷 #{category.name}" : "❓ Uncategorized"
      end
    end

    def formatted_amount
      if entry.currency == "VND"
        "#{entry.amount.abs.to_i.to_s.reverse.scan(/\d{1,3}/).join(".").reverse} ₫"
      else
        entry.amount_money.abs.format
      end
    end

    def components
      return [] if state == :skipped

      rows = []
      rows << { type: 1, components: [ category_select ] } if category_options.any?
      rows << { type: 1, components: buttons }
      rows
    end

    def buttons
      [
        { type: 2, style: 2, label: "Add note", custom_id: "note:#{transaction.id}" },
        ({ type: 2, style: 1, label: "Save as rule", custom_id: "rule:#{transaction.id}" } if transaction.category),
        { type: 2, style: 4, label: "Skip", custom_id: "skip:#{transaction.id}" }
      ].compact
    end

    def category_select
      {
        type: 3,
        custom_id: "category:#{transaction.id}",
        placeholder: "Choose category",
        options: category_options
      }
    end

    def category_options
      @category_options ||= build_category_options
    end

    def build_category_options
      categories = entry.account.family.categories.alphabetically.to_a

      if categories.size > MAX_OPTIONS
        classification = income? ? "income" : "expense"
        matching = categories.select { |c| c.classification == classification }
        categories = (matching.presence || categories).first(MAX_OPTIONS)
      end

      categories.map do |category|
        { label: category.name, value: category.id, default: category.id == transaction.category_id }
      end
    end
end
