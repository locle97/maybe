# Categories API Documentation

The Categories API lets external applications list the categories that belong to a user's family. Categories classify transactions as income or expense and can be nested one level deep (a category may have a parent).

Use this endpoint to discover valid `category_id` values for the [Transactions API](transactions.md) (e.g. when creating or updating a transaction).

## Authentication

All category endpoints require authentication via OAuth2 or API keys. See the [Chat API documentation](chats.md#authentication) for general authentication details. Provide credentials using either:

- `Authorization: Bearer <access_token>` (OAuth2), or
- `X-Api-Key: <api_key>` (API key)

## Endpoints

### List Categories
```
GET /api/v1/categories
```

**Required Scope:** `read`

Returns all of the family's categories, ordered alphabetically by name. The list is flat — both top-level categories and subcategories appear as entries, distinguished by `parent_id`.

**Response:**
```json
{
  "categories": [
    {
      "id": "uuid",
      "name": "Food & Drink",
      "parent_id": null,
      "classification": "expense",
      "color": "#eb5429",
      "icon": "utensils",
      "created_at": "2024-01-01T00:00:00Z",
      "updated_at": "2024-01-01T00:00:00Z"
    },
    {
      "id": "uuid",
      "name": "Restaurants",
      "parent_id": "uuid",
      "classification": "expense",
      "color": "#eb5429",
      "icon": "utensils",
      "created_at": "2024-01-01T00:00:00Z",
      "updated_at": "2024-01-01T00:00:00Z"
    }
  ]
}
```

This endpoint is not paginated; all categories are returned in a single response.

**Field Reference:**

| Field            | Type           | Description                                                              |
|------------------|----------------|--------------------------------------------------------------------------|
| `id`             | string         | Unique category identifier (UUID).                                       |
| `name`           | string         | Display name of the category.                                            |
| `parent_id`      | string \| null | UUID of the parent category, or `null` for a top-level category.         |
| `classification` | string         | `income` or `expense`.                                                   |
| `color`          | string         | Hex color used for the category in the UI.                               |
| `icon`           | string         | Lucide icon name for the category.                                       |
| `created_at`     | string (ISO)   | Creation timestamp.                                                      |
| `updated_at`     | string (ISO)   | Last update timestamp.                                                   |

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

Category API endpoints are subject to the standard API rate limits based on your API key tier. Rate limit information is returned in the `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset` response headers.
