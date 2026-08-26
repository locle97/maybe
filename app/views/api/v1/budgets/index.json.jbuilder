# frozen_string_literal: true

json.budgets @budgets do |budget|
  json.partial! "api/v1/budgets/budget", budget: budget
end
