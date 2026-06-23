# Transactions API Documentation

The Transactions API lets external applications read and manage the transactions in a user's family. Transactions belong to an account and can be categorized, assigned a merchant, tagged, and linked to other transactions as transfers.

## Authentication

All transaction endpoints require authentication via OAuth2 or API keys. See the [Chat API documentation](chats.md#authentication) for general authentication details. Provide credentials using either:

- `Authorization: Bearer <access_token>` (OAuth2), or
- `X-Api-Key: <api_key>` (API key)

Read endpoints (`index`, `show`) require the `read` scope. Write endpoints (`create`, `update`, `destroy`) require the `write` scope (granted by the `read_write` scope).

## Endpoints

### List Transactions
```
GET /api/v1/transactions
```

**Required Scope:** `read`

Returns the family's visible transactions in reverse chronological order (newest first).

**Query Parameters:**

| Parameter       | Type            | Description                                                        |
|-----------------|-----------------|--------------------------------------------------------------------|
| `page`          | integer         | Page number to retrieve. Default `1`.                              |
| `per_page`      | integer         | Results per page. Valid range `1`–`100`; otherwise defaults to `25`. |
| `account_id`    | string          | Filter by a single account.                                        |
| `account_ids`   | array           | Filter by multiple accounts.                                       |
| `category_id`   | string          | Filter by a single category.                                       |
| `category_ids`  | array           | Filter by multiple categories.                                     |
| `merchant_id`   | string          | Filter by a single merchant.                                       |
| `merchant_ids`  | array           | Filter by multiple merchants.                                      |
| `tag_ids`       | array           | Filter by tags.                                                    |
| `start_date`    | string (date)   | Only transactions on or after this date (`YYYY-MM-DD`).            |
| `end_date`      | string (date)   | Only transactions on or before this date (`YYYY-MM-DD`).           |
| `min_amount`    | number          | Only transactions with a signed amount `>=` this value.           |
| `max_amount`    | number          | Only transactions with a signed amount `<=` this value.           |
| `type`          | string          | `income` (negative amounts) or `expense` (positive amounts).      |
| `search`        | string          | Case-insensitive match against transaction name, notes, or merchant name. |

> **Amount sign convention:** Expenses (outflows) are stored as **positive** amounts and income (inflows) as **negative** amounts. Keep this in mind when using `min_amount`, `max_amount`, and `type` filters.

**Response:**
```json
{
  "transactions": [
    {
      "id": "uuid",
      "date": "2024-01-01",
      "amount": "$25.00",
      "currency": "USD",
      "name": "Coffee Shop",
      "notes": "Morning coffee",
      "classification": "expense",
      "account": {
        "id": "uuid",
        "name": "Main Checking",
        "account_type": "depository"
      },
      "category": {
        "id": "uuid",
        "name": "Food & Drink",
        "classification": "expense",
        "color": "#e99537",
        "icon": "utensils"
      },
      "merchant": {
        "id": "uuid",
        "name": "Coffee Shop"
      },
      "tags": [
        {
          "id": "uuid",
          "name": "Reimbursable",
          "color": "#4da568"
        }
      ],
      "transfer": null,
      "created_at": "2024-01-01T00:00:00Z",
      "updated_at": "2024-01-01T00:00:00Z"
    }
  ],
  "pagination": {
    "page": 1,
    "per_page": 25,
    "total_count": 142,
    "total_pages": 6
  }
}
```

### Get Transaction
```
GET /api/v1/transactions/:id
```

**Required Scope:** `read`

**Response:** A single transaction object (same shape as an entry in the `transactions` array above).

### Create Transaction
```
POST /api/v1/transactions
```

**Required Scope:** `write`

**Request Body:**
```json
{
  "transaction": {
    "account_id": "uuid",
    "date": "2024-01-01",
    "amount": 25.00,
    "name": "Coffee Shop",
    "currency": "USD",
    "nature": "expense",
    "notes": "Morning coffee",
    "category_id": "uuid",
    "merchant_id": "uuid",
    "tag_ids": ["uuid"]
  }
}
```

**Body Parameters:**

| Field         | Type            | Required | Description                                                                 |
|---------------|-----------------|----------|-----------------------------------------------------------------------------|
| `account_id`  | string          | Yes      | The account the transaction belongs to.                                     |
| `date`        | string (date)   | Yes      | Transaction date (`YYYY-MM-DD`).                                            |
| `amount`      | number          | Yes      | Transaction amount. Combined with `nature` to determine the stored sign.    |
| `name`        | string          | No       | Transaction name. Falls back to `description` if not provided.              |
| `description` | string          | No       | Alias used as the name when `name` is omitted.                              |
| `currency`    | string          | No       | ISO 4217 currency code. Defaults to the family's currency.                  |
| `nature`      | string          | No       | `income`/`inflow` stores a negative amount; `expense`/`outflow` stores a positive amount. If omitted, `amount` is stored as provided. |
| `notes`       | string          | No       | Free-text notes.                                                            |
| `category_id` | string          | No       | Category to assign.                                                         |
| `merchant_id` | string          | No       | Merchant to assign.                                                         |
| `tag_ids`     | array           | No       | Tags to assign.                                                             |

**Response:** `201 Created` with the created transaction object (same shape as Get Transaction). Creating a transaction triggers an asynchronous account sync.

### Update Transaction
```
PATCH /api/v1/transactions/:id
PUT /api/v1/transactions/:id
```

**Required Scope:** `write`

**Request Body:** Same structure as Create. All fields are optional; only provided fields are updated. `amount` is only recalculated when included in the request.

```json
{
  "transaction": {
    "name": "Updated name",
    "notes": "Updated notes",
    "category_id": "uuid"
  }
}
```

**Response:** `200 OK` with the updated transaction object.

### Delete Transaction
```
DELETE /api/v1/transactions/:id
```

**Required Scope:** `write`

**Response:**
```json
{
  "message": "Transaction deleted successfully"
}
```

Deleting a transaction triggers an asynchronous account sync.

## Field Reference

| Field            | Type           | Description                                                                 |
|------------------|----------------|-----------------------------------------------------------------------------|
| `id`             | string         | Unique transaction identifier (UUID).                                       |
| `date`           | string (date)  | Transaction date.                                                           |
| `amount`         | string         | Pre-formatted signed amount in the transaction's currency.                  |
| `currency`       | string         | ISO 4217 currency code.                                                     |
| `name`           | string         | Transaction name.                                                           |
| `notes`          | string \| null | Free-text notes.                                                            |
| `classification` | string         | `income` or `expense`, derived from the amount sign.                        |
| `account`        | object         | The account the transaction belongs to (`id`, `name`, `account_type`).      |
| `category`       | object \| null | Assigned category (`id`, `name`, `classification`, `color`, `icon`).        |
| `merchant`       | object \| null | Assigned merchant (`id`, `name`).                                           |
| `tags`           | array          | Assigned tags, each with `id`, `name`, and `color`.                         |
| `transfer`       | object \| null | Transfer details when the transaction is part of a transfer (see below).    |
| `created_at`     | string (ISO)   | Creation timestamp.                                                         |
| `updated_at`     | string (ISO)   | Last update timestamp.                                                      |

### Transfer Object

When a transaction is one side of a transfer between two accounts, the `transfer` field is populated:

```json
{
  "transfer": {
    "id": "uuid",
    "amount": "$500.00",
    "currency": "USD",
    "other_account": {
      "id": "uuid",
      "name": "Savings",
      "account_type": "depository"
    }
  }
}
```

`other_account` describes the account on the opposite side of the transfer.

## Error Handling

All endpoints return standard error responses:

```json
{
  "error": "error_code",
  "message": "Human readable error message",
  "errors": ["Additional validation details"]
}
```

Common error codes:
- `unauthorized` - Invalid or missing authentication
- `insufficient_scope` - The token/key lacks the required scope
- `not_found` - Transaction not found
- `validation_failed` - Invalid request data (see the `errors` array)
- `bad_request` - Required parameters are missing or malformed
- `rate_limit_exceeded` - Too many requests
- `internal_server_error` - Unexpected server error

## Rate Limits

Transaction API endpoints are subject to the standard API rate limits based on your API key tier. Rate limit information is returned in the `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset` response headers.
