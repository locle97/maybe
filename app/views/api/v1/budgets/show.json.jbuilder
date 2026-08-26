# frozen_string_literal: true

json.partial! "api/v1/budgets/budget", budget: @budget

# Additional detail figures, only on the show response
json.allocated_spending @budget.initialized? ? @budget.allocated_spending_money.as_json : nil
json.remaining_expected_income @budget.initialized? ? @budget.remaining_expected_income_money.as_json : nil
json.estimated_spending @budget.estimated_spending_money.as_json
json.estimated_income @budget.estimated_income_money.as_json

json.budget_categories @budget.api_budget_categories do |budget_category|
  json.id budget_category.id
  json.category do
    json.id budget_category.category.id
    json.name budget_category.category.name
  end
  json.budgeted_spending budget_category.budgeted_spending_money&.as_json
  json.actual_spending budget_category.actual_spending_money.as_json
  json.available_to_spend budget_category.budgeted_spending.present? ? budget_category.available_to_spend_money.as_json : nil
end
