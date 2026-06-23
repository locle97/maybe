# Accounts API Documentation

The Accounts API lets external applications list the financial accounts that belong to a user's family. Accounts represent things like checking, savings, credit cards, investments, crypto, loans, and properties.

## Authentication

All account endpoints require authentication via OAuth2 or API keys. See the [Chat API documentation](chats.md#authentication) for general authentication details. Provide credentials using either:

- `Authorization: Bearer <access_token>` (OAuth2), or
- `X-Api-Key: <api_key>` (API key)

## Endpoints

### List Accounts
```
GET /api/v1/accounts
```

**Required Scope:** `read`

Returns the family's visible accounts, ordered alphabetically by name.

**Query Parameters:**

| Parameter  | Type    | Default | Description                                  |
|------------|---------|---------|----------------------------------------------|
| `page`     | integer | `1`     | Page number to retrieve.                     |
| `per_page` | integer | `25`    | Results per page. Valid range is `1`–`100`; values outside this range fall back to `25`. |

**Response:**
```json
{
  "accounts": [
    {
      "id": "uuid",
      "name": "Main Checking",
      "balance": "$1,234.56",
      "currency": "USD",
      "classification": "asset",
      "account_type": "depository"
    }
  ],
  "pagination": {
    "page": 1,
    "per_page": 25,
    "total_count": 8,
    "total_pages": 1
  }
}
```

**Field Reference:**

| Field            | Type   | Description                                                                 |
|------------------|--------|-----------------------------------------------------------------------------|
| `id`             | string | Unique account identifier (UUID).                                           |
| `name`           | string | Display name of the account.                                                |
| `balance`        | string | Current balance, pre-formatted in the account's currency (e.g. `"$1,234.56"`). |
| `currency`       | string | ISO 4217 currency code for the account.                                     |
| `classification` | string | High-level classification: `asset` or `liability`.                          |
| `account_type`   | string | Underscored accountable type, e.g. `depository`, `credit_card`, `investment`, `crypto`, `loan`, `property`, `vehicle`, `other_asset`, `other_liability`. |

> **Note:** Only visible (non-archived) accounts are returned.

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
- `rate_limit_exceeded` - Too many requests
- `internal_server_error` - Unexpected server error

## Rate Limits

Account API endpoints are subject to the standard API rate limits based on your API key tier. Rate limit information is returned in the `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset` response headers.
