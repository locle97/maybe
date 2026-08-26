# Budget API — Design

**Date:** 2026-08-26
**Status:** Approved

## Goal

Add read-only external API endpoints that let clients query a family's monthly budgets:

- `GET /api/v1/budgets` — list all persisted budget months (newest first), top-level figures only.
- `GET /api/v1/budgets/:month` — a single month (e.g. `jun-2025`), including its per-category breakdown.

Budgets in Maybe are monthly and unique per family per month. A `Budget` row is created lazily (`find_or_bootstrap`) only once a month has been visited in the app. The API stays **side-effect-free**: it never persists a budget.

Scope is deliberately limited to these two read endpoints. No create/update/delete.

## Endpoints & Authorization

- Routes, inside the existing `namespace :api { namespace :v1 }` block in `config/routes.rb`:
  ```ruby
  resources :budgets, only: [ :index, :show ], param: :month
  ```
- Authentication inherited from `Api::V1::BaseController` (OAuth2 bearer token or `X-Api-Key`).
- Scope: requires `read` (satisfied by `read` or `read_write`), enforced with `before_action :ensure_read_scope` → `authorize_scope!(:read)`, same pattern as `CategoriesController` / `AccountsController`.

## Controller

`app/controllers/api/v1/budgets_controller.rb`

```ruby
class Api::V1::BudgetsController < Api::V1::BaseController
  before_action :ensure_read_scope

  def index
    family = current_resource_owner.family
    @budgets = family.budgets.order(start_date: :desc)
    render :index
  rescue => e
    render_internal_error(e)
  end

  def show
    family = current_resource_owner.family
    @budget = find_or_build_budget(family, params[:month])
    return render_not_found if @budget.nil?

    render :show
  rescue Date::Error, ArgumentError
    render json: { error: "invalid_parameters",
                   message: "Invalid month format. Expected e.g. 'jun-2025'." },
           status: :unprocessable_entity
  rescue => e
    render_internal_error(e)
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end

    # Returns a persisted budget, an unpersisted (in-memory) budget for a valid
    # month with no row yet, or nil for an out-of-range month.
    def find_or_build_budget(family, month_param)
      start_date = Budget.param_to_date(month_param) # raises on bad format
      return nil unless Budget.budget_date_valid?(start_date, family: family)

      family.budgets.find_by(start_date: start_date) ||
        Budget.new(
          family: family,
          start_date: start_date,
          end_date: start_date.end_of_month,
          currency: family.currency
        )
    end

    def render_internal_error(e)
      Rails.logger.error "BudgetsController error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      render json: { error: "internal_server_error", message: "Error: #{e.message}" },
             status: :internal_server_error
    end
end
```

- `render_not_found` / the base controller's `handle_not_found` produces the standard `404 not_found` body.
- No pagination (matches `CategoriesController`). Budget count grows one row per month; acceptable for v1.

## Empty (unpersisted) budget behavior

For a valid month with no persisted row, an in-memory `Budget.new(...)` is serialized:

- **Allocation fields** (`budgeted_spending`, `expected_income`, and everything derived from them: `allocated_spending`, `available_to_spend`, `available_to_allocate`, `remaining_expected_income`) are `null` — the budget is uninitialized (`budgeted_spending` is `nil`).
- **Actuals** (`actual_spending`, `actual_income`, `estimated_spending`, `estimated_income`) are still computed from the period's transactions via the family income statement — meaningful even without a set budget.
- `id` is `null`; `initialized` is `false`.

## Per-category breakdown

Added on the `show` response only. Implemented with a model helper so the controller/view stay skinny:

`Budget#api_budget_categories` returns:
- the persisted `budget_categories` (with `category`) when the budget is persisted;
- otherwise an in-memory list — `family.categories.expenses.alphabetically.map { |c| BudgetCategory.new(budget: self, category: c, budgeted_spending: nil, currency: family.currency) }`.

Each entry serializes `category` (`id`, `name`), `budgeted_spending` (money, `null` when uninitialized), `actual_spending` (money), and `available_to_spend` (money, `null` when uninitialized). `actual_spending` works for in-memory budget categories because `Budget#budget_category_actual_spending` derives from the period's expense totals.

## Money representation

Every monetary field is rendered via `Money#as_json`, which already returns:

```json
{ "amount": "1234.56", "currency": "USD", "formatted": "$1,234.56" }
```

A money field is `null` when its `_money` accessor returns `nil` (nil value or nil currency). A shared jbuilder partial `_money.json.jbuilder` handles the nil-or-object rendering.

## Response shapes

### List — `GET /api/v1/budgets`

```json
{
  "budgets": [
    {
      "id": "uuid",
      "month": "aug-2026",
      "name": "August 2026",
      "start_date": "2026-08-01",
      "end_date": "2026-08-31",
      "currency": "USD",
      "initialized": true,
      "budgeted_spending": { "amount": "5000.0", "currency": "USD", "formatted": "$5,000.00" },
      "expected_income": { "amount": "7000.0", "currency": "USD", "formatted": "$7,000.00" },
      "actual_spending": { "amount": "...", "currency": "USD", "formatted": "..." },
      "actual_income": { "amount": "...", "currency": "USD", "formatted": "..." },
      "available_to_spend": { "amount": "...", "currency": "USD", "formatted": "..." },
      "available_to_allocate": { "amount": "...", "currency": "USD", "formatted": "..." }
    }
  ]
}
```

Not paginated; no `pagination` block.

### Show — `GET /api/v1/budgets/:month`

Same top-level fields as a list entry, plus `estimated_spending`, `estimated_income`, `allocated_spending`, `remaining_expected_income`, and a `budget_categories` array:

```json
{
  "id": "uuid",
  "month": "aug-2026",
  "name": "August 2026",
  "start_date": "2026-08-01",
  "end_date": "2026-08-31",
  "currency": "USD",
  "initialized": true,
  "budgeted_spending": { "amount": "5000.0", "currency": "USD", "formatted": "$5,000.00" },
  "expected_income": { "...": "..." },
  "actual_spending": { "...": "..." },
  "actual_income": { "...": "..." },
  "available_to_spend": { "...": "..." },
  "available_to_allocate": { "...": "..." },
  "allocated_spending": { "...": "..." },
  "estimated_spending": { "...": "..." },
  "estimated_income": { "...": "..." },
  "remaining_expected_income": { "...": "..." },
  "budget_categories": [
    {
      "id": "uuid",
      "category": { "id": "uuid", "name": "Food & Drink" },
      "budgeted_spending": { "...": "..." },
      "actual_spending": { "...": "..." },
      "available_to_spend": { "...": "..." }
    }
  ]
}
```

## Errors

Standard API error body `{ "error": ..., "message": ... }`:

- `401 unauthorized` — missing/invalid credentials.
- `403 insufficient_scope` — token/key lacks `read`.
- `404 not_found` — month is out of the valid budget range (future beyond the current month, or older than the 2-year / oldest-entry floor).
- `422 invalid_parameters` — `:month` is not a parseable `%b-%Y` value (e.g. `foo-bar`).
- `429 rate_limit_exceeded`, `500 internal_server_error` — standard.

## Testing

`test/controllers/api/v1/budgets_controller_test.rb` (follow `categories_controller_test.rb`):

1. Requires authentication (`401`) for both endpoints.
2. `index` returns the family's budgets, newest first, no `pagination` block.
3. `show` returns a persisted budget (the `budgets(:one)` fixture) with money objects and a `budget_categories` array.
4. `show` for a valid month with no budget row returns an unpersisted budget: `id` null, `initialized` false, allocation fields null, actuals present.
5. `show` for an out-of-range month returns `404`.
6. `show` for an unparseable month returns `422`.
7. Family isolation: a user never sees another family's budgets.

## Documentation

Add `docs/api/budgets.md` in the same style as `categories.md`:
- Auth & `read` scope.
- Both endpoints, response shapes, field reference, the empty-budget behavior, error handling, rate-limit notes.

## Out of Scope (YAGNI)

- Create / update / delete budget or budget-category endpoints.
- Pagination.
- Subcategory grouping / nesting in `budget_categories` (flat list, like the categories endpoint).
- Filtering.
