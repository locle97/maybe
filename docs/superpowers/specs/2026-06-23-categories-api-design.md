# Categories API — Design

**Date:** 2026-06-23
**Status:** Approved

## Goal

Add a single read-only external API endpoint that lists the categories belonging to the authenticated user's family: `GET /api/v1/categories`. This lets API clients discover valid `category_id` values to use when creating or updating transactions via the existing transactions API.

Scope is deliberately limited to **one endpoint** (list/index). No create, update, or delete.

## Endpoint & Authorization

- Route: `resources :categories, only: [:index]` inside the existing `namespace :api { namespace :v1 }` block in `config/routes.rb`.
- Path: `GET /api/v1/categories`.
- Authentication: inherited from `Api::V1::BaseController` (OAuth2 bearer token or `X-Api-Key`).
- Scope: requires `read` (satisfied by `read` or `read_write`), enforced with `before_action :ensure_read_scope` calling `authorize_scope!(:read)` — same pattern as `Api::V1::AccountsController`.

## Controller

`app/controllers/api/v1/categories_controller.rb`

```ruby
class Api::V1::CategoriesController < Api::V1::BaseController
  before_action :ensure_read_scope

  def index
    family = current_resource_owner.family
    @categories = family.categories.alphabetically
    render :index
  rescue => e
    Rails.logger.error "CategoriesController error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    render json: {
      error: "internal_server_error",
      message: "Error: #{e.message}"
    }, status: :internal_server_error
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end
end
```

- No pagination, no Pagy include.
- Uses the same `rescue => e` → `internal_server_error` wrapper as the other API controllers.

## Response

View: `app/views/api/v1/categories/index.json.jbuilder`

Flat list — every category is a top-level entry. `parent_id` is `null` for root categories and the parent's UUID for subcategories. Clients can reconstruct the hierarchy if needed.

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
    }
  ]
}
```

Field mapping:

| Field            | Source                       | Notes                                            |
|------------------|------------------------------|--------------------------------------------------|
| `id`             | `category.id`                | UUID                                             |
| `name`           | `category.name`              |                                                  |
| `parent_id`      | `category.parent_id`         | `null` for top-level categories                  |
| `classification` | `category.classification`    | `income` or `expense`                            |
| `color`          | `category.color`             | Hex string                                       |
| `icon`           | `category.lucide_icon`       | Mirrors how categories are serialized in the transactions payload |
| `created_at`     | `category.created_at.iso8601`|                                                  |
| `updated_at`     | `category.updated_at.iso8601`|                                                  |

## Testing

`test/controllers/api/v1/categories_controller_test.rb` (follow `accounts_controller_test.rb` patterns):

1. Returns the family's categories for a request with the `read` scope (200, correct body shape).
2. Rejects a request whose token/key lacks the `read` scope (`403 insufficient_scope`).
3. Rejects an unauthenticated request (`401 unauthorized`).
4. Does not return categories belonging to a different family (family isolation).

## Documentation

Add `docs/api/categories.md` in the same style as `accounts.md` / `transactions.md`:
- Auth & `read` scope.
- `GET /api/v1/categories` with response shape and a field reference.
- Error handling and rate-limit notes.

## Out of Scope (YAGNI)

- Create / update / delete category endpoints.
- Pagination.
- Nested `subcategories` arrays in the response.
- Filtering (by classification, parent, etc.).
