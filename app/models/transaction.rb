class Transaction < ApplicationRecord
  include Entryable, Transferable, Ruleable

  belongs_to :category, optional: true
  belongs_to :merchant, optional: true

  has_many :taggings, as: :taggable, dependent: :destroy
  has_many :tags, through: :taggings

  accepts_nested_attributes_for :taggings, allow_destroy: true

  enum :kind, {
    standard: "standard", # A regular transaction, included in budget analytics
    funds_movement: "funds_movement", # Movement of funds between accounts, excluded from budget analytics
    cc_payment: "cc_payment", # A CC payment, excluded from budget analytics (CC payments offset the sum of expense transactions)
    loan_payment: "loan_payment", # A payment to a Loan account, treated as an expense in budgets
    one_time: "one_time" # A one-time expense/income, excluded from budget analytics
  }

  # Overarching grouping method for all transfer-type transactions
  def transfer?
    funds_movement? || cc_payment? || loan_payment?
  end

  def apply_active_rules!
    entry.account.family.rules.where(resource_type: "transaction", active: true).each do |rule|
      rule.apply(only: self)
    end

    reload
  end

  RULE_KEYWORD_FILLER = %w[chuyen tien thanh toan ck ct tt nhan tu den gd ft qua cho mbvcb ibft].freeze

  class RuleExistsError < StandardError; end

  # Best guess at a merchant keyword in the original bank memo, for "name contains" rules
  def suggested_rule_keyword
    source = entry.notes.presence || entry.name.to_s

    source.split(/[^[:alnum:]]+/).find do |token|
      token.present? && !token.match?(/\A\d+\z/) && !RULE_KEYWORD_FILLER.include?(fold_diacritics(token))
    end.to_s
  end

  # Creates an active family rule: name contains `keyword` → this transaction's category
  def create_category_rule!(keyword)
    keyword = keyword.to_s.strip
    raise ArgumentError, "keyword is required" if keyword.blank?
    raise ArgumentError, "category is required" if category.nil?

    family = entry.account.family
    raise RuleExistsError, keyword if name_rule_exists?(family, keyword)

    family.rules.create!(
      resource_type: "transaction",
      active: true,
      name: "#{keyword} → #{category.name}",
      conditions_attributes: [ { condition_type: "transaction_name", operator: "like", value: keyword } ],
      actions_attributes: [ { action_type: "set_transaction_category", value: category.id } ]
    )
  end

  def set_category!(category)
    if category.is_a?(String)
      category = entry.account.family.categories.find_or_create_by!(
        name: category
      )
    end

    update!(category: category)
  end

  private
    def fold_diacritics(token)
      token.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").tr("đĐ", "dD").downcase
    end

    def name_rule_exists?(family, keyword)
      Rule::Condition.joins(:rule)
        .where(rules: { family_id: family.id }, condition_type: "transaction_name", operator: "like")
        .where("LOWER(rule_conditions.value) = ?", keyword.downcase)
        .exists?
    end
end
