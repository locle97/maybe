# frozen_string_literal: true

json.id budget.id
json.month budget.to_param
json.name budget.name
json.start_date budget.start_date.iso8601
json.end_date budget.end_date.iso8601
json.currency budget.currency
json.initialized budget.initialized?

# Allocation figures — null until the budget is initialized (budgeted_spending set)
json.budgeted_spending budget.budgeted_spending_money&.as_json
json.expected_income budget.expected_income_money&.as_json
json.available_to_spend budget.initialized? ? budget.available_to_spend_money.as_json : nil
json.available_to_allocate budget.initialized? ? budget.available_to_allocate_money.as_json : nil

# Actuals — always derived from the period's transactions
json.actual_spending budget.actual_spending_money.as_json
json.actual_income budget.actual_income_money.as_json
