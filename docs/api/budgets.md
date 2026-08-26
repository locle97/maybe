# Budgets API Documentation

The Budgets API lets external applications read a family's **monthly budgets** — how much the family planned to spend and earn in a given month, how much it actually spent and earned, and a per-category spending breakdown.

Budgets in Maybe are monthly and unique per family per month. A budget is created lazily the first time a month is opened in the app, so not every month has a stored budget. For months that have no stored budget yet, the API returns an **uninitialized** budget (allocation figures are `null`) with the actuals still computed from that month's transactions — see [Months without a budget](#months-without-a-budget).

## Authentication

All budget endpoints require authentication via OAuth2 or API keys. See the [Chat API documentation](chats.md#authentication) for general authentication details. Provide credentials using either:

- `Authorization: Bearer <access_token>` (OAuth2), or
- `X-Api-Key: <api_key>` (API key)

## Month identifier

A month is identified by a lowercase `%b-%Y` string: the three-letter English month abbreviation, a hyphen, and the four-digit year — for example `jun-2025`, `aug-2026`. This is the value returned in the `month` field of every budget and used in the `GET /api/v1/budgets/:month` path.

## Money fields

Every monetary value is an object rather than a bare number:

```json
{ "amount": "1234.56", "currency": "USD", "formatted": "$1,234.56" }
```

| Field       | Type   | Description                                             |
|-------------|--------|---------------------------------------------------------|
| `amount`    | string | Decimal amount in the budget's currency.                |
| `currency`  | string | ISO 4217 currency code.                                 |
| `formatted` | string | Human-readable, currency-formatted string for display.  |

A money field is `null` when the underlying value is not set (for example, allocation figures on an uninitialized budget).

## Endpoints

### List Budgets
```
GET /api/v1/budgets
```

**Required Scope:** `read`

Returns all of the family's stored budgets, **newest month first**. Only months that have a stored budget appear — this endpoint does not fabricate empty months. Each entry carries the top-level figures only (no per-category breakdown).

**Response:**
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
      "available_to_spend": { "amount": "1200.0", "currency": "USD", "formatted": "$1,200.00" },
      "available_to_allocate": { "amount": "0.0", "currency": "USD", "formatted": "$0.00" },
      "actual_spending": { "amount": "3800.0", "currency": "USD", "formatted": "$3,800.00" },
      "actual_income": { "amount": "7000.0", "currency": "USD", "formatted": "$7,000.00" }
    }
  ]
}
```

This endpoint is not paginated; all stored budgets are returned in a single response.

### Get Budget
```
GET /api/v1/budgets/:month
```

**Required Scope:** `read`

Returns a single month's budget, including a per-category breakdown. `:month` is a [month identifier](#month-identifier), e.g. `GET /api/v1/budgets/aug-2026`.

**Response:**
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
  "expected_income": { "amount": "7000.0", "currency": "USD", "formatted": "$7,000.00" },
  "available_to_spend": { "amount": "1200.0", "currency": "USD", "formatted": "$1,200.00" },
  "available_to_allocate": { "amount": "0.0", "currency": "USD", "formatted": "$0.00" },
  "actual_spending": { "amount": "3800.0", "currency": "USD", "formatted": "$3,800.00" },
  "actual_income": { "amount": "7000.0", "currency": "USD", "formatted": "$7,000.00" },
  "allocated_spending": { "amount": "5000.0", "currency": "USD", "formatted": "$5,000.00" },
  "remaining_expected_income": { "amount": "0.0", "currency": "USD", "formatted": "$0.00" },
  "estimated_spending": { "amount": "4100.0", "currency": "USD", "formatted": "$4,100.00" },
  "estimated_income": { "amount": "6900.0", "currency": "USD", "formatted": "$6,900.00" },
  "budget_categories": [
    {
      "id": "uuid",
      "category": { "id": "uuid", "name": "Food & Drink" },
      "budgeted_spending": { "amount": "600.0", "currency": "USD", "formatted": "$600.00" },
      "actual_spending": { "amount": "540.25", "currency": "USD", "formatted": "$540.25" },
      "available_to_spend": { "amount": "59.75", "currency": "USD", "formatted": "$59.75" }
    }
  ]
}
```

`budget_categories` lists one entry per **expense** category. It is a flat list — subcategories appear as their own entries (reconcile hierarchy via the [Categories API](categories.md) `parent_id` if needed).

#### Months without a budget

If the requested month is valid but the family has not created a budget for it, the API returns an **uninitialized** budget without persisting anything:

- `id` is `null` and `initialized` is `false`.
- Allocation figures — `budgeted_spending`, `expected_income`, `available_to_spend`, `available_to_allocate`, `allocated_spending`, `remaining_expected_income` — are `null`.
- Actuals — `actual_spending`, `actual_income`, `estimated_spending`, `estimated_income` — are still computed from that month's transactions.
- `budget_categories` still lists every expense category, each with `budgeted_spending` and `available_to_spend` set to `null` and `actual_spending` computed.

A month is considered valid when it is no later than the current month and no earlier than the family's oldest entry (or two years ago, whichever is earlier). A request for a month outside that range returns `404 not_found`.

## Field Reference

| Field                       | Type            | Description                                                                       |
|-----------------------------|-----------------|-----------------------------------------------------------------------------------|
| `id`                        | string \| null  | Budget UUID; `null` for a month that has no stored budget.                        |
| `month`                     | string          | Month identifier, e.g. `aug-2026`.                                                |
| `name`                      | string          | Human-readable month, e.g. `August 2026`.                                         |
| `start_date`                | string (ISO)    | First day of the month.                                                           |
| `end_date`                  | string (ISO)    | Last day of the month.                                                            |
| `currency`                  | string          | ISO 4217 currency code of the budget.                                            |
| `initialized`               | boolean         | Whether a spending budget has been set for the month.                            |
| `budgeted_spending`         | money \| null   | Planned total spending.                                                          |
| `expected_income`           | money \| null   | Planned total income.                                                            |
| `available_to_spend`        | money \| null   | `budgeted_spending` minus `actual_spending`.                                      |
| `available_to_allocate`     | money \| null   | `budgeted_spending` minus what has been allocated to categories.                 |
| `actual_spending`           | money           | Actual spending for the month.                                                   |
| `actual_income`             | money           | Actual income for the month.                                                     |
| `allocated_spending`        | money \| null   | Sum of budgeted spending across top-level categories. *(Get Budget only.)*       |
| `remaining_expected_income` | money \| null   | `expected_income` minus `actual_income`. *(Get Budget only.)*                     |
| `estimated_spending`        | money           | Median monthly spending estimate. *(Get Budget only.)*                            |
| `estimated_income`          | money           | Median monthly income estimate. *(Get Budget only.)*                             |
| `budget_categories`         | array           | Per-category breakdown. *(Get Budget only.)*                                      |

**`budget_categories[]` entry:**

| Field                | Type           | Description                                             |
|----------------------|----------------|---------------------------------------------------------|
| `id`                 | string \| null | Budget-category UUID; `null` for an uninitialized month.|
| `category`           | object         | `{ "id": ..., "name": ... }` of the expense category.   |
| `budgeted_spending`  | money \| null  | Amount budgeted for this category.                      |
| `actual_spending`    | money          | Amount actually spent in this category.                 |
| `available_to_spend` | money \| null  | `budgeted_spending` minus `actual_spending`.            |

## Error Handling

All endpoints return standard error responses:

```json
{
  "error": "error_code",
  "message": "Human readable error message"
}
```

Common error codes:
- `unauthorized` - Invalid or missing authentication
- `insufficient_scope` - The token/key lacks the `read` scope
- `not_found` - The requested month is outside the valid budget range
- `invalid_parameters` - The `:month` value is not a valid `%b-%Y` month identifier
- `rate_limit_exceeded` - Too many requests
- `internal_server_error` - Unexpected server error

## Rate Limits

Budget API endpoints are subject to the standard API rate limits based on your API key tier. Rate limit information is returned in the `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset` response headers.
