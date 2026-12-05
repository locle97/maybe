# SePay Webhook + Discord Categorization — Design

**Date:** 2026-12-05
**Status:** Draft

## Intent

Today an n8n workflow ("SePay to Misa") sits between SePay and Maybe. SePay (a Vietnamese bank-transfer watcher) POSTs every bank transfer to n8n; n8n routes it by hardcoded "memo contains X" rules to one of seven near-identical HTTP nodes that call `POST /api/v1/transactions`, and asks a human in Discord to categorize anything it can't match. Every merchant rule, category UUID and account UUID is copy-pasted across nodes, which makes the workflow painful to change, and it has no duplicate protection.

We replace n8n entirely: SePay calls Maybe directly, Maybe records the transaction, categorizes it with its own **Rules**, and posts it to Discord where the user can (re)categorize, add a note, or skip it — by clicking in Discord, as today.

## Goals

- SePay webhooks land directly in Maybe and become transactions, exactly once per SePay transaction.
- Merchant → category routing is done by Maybe Rules (editable in the UI), not code or workflow nodes.
- Every recorded transfer is posted to a Discord channel with a category dropdown, an **Add note** button and a **Skip** button; clicks update the transaction in Maybe.

## Non-goals

- MISA MoneyKeeper sync (dropped).
- Receipt image → AI line-item splitting (was MISA-only).
- HMAC-SHA256 or OAuth webhook auth from SePay (API key only for now; HMAC can be added later).
- Balance reconciliation using SePay's `accumulated` field.
- Multiple Discord channels / multiple families sharing one Discord bot.
- Any change to the existing `/api/v1/transactions` endpoint.

## Anti-goals

- Missing or duplicating a bank transfer. SePay retries up to 7 times over ~33 min and gives up after; every retry must be acknowledged without double-recording.
- Making SePay's acknowledgement depend on Discord being up. Discord failures must never cause SePay retries.
- New gems or long-running processes.

## Constraints (from SePay and Discord docs)

**SePay** (https://developer.sepay.vn/vi/sepay-webhooks/tich-hop-webhook, `/xac-thuc`, `/xu-ly-loi`):
- POST, `Content-Type: application/json`. Payload example:
  ```json
  {"id": 92704, "gateway": "Vietcombank", "transactionDate": "2024-07-02 11:08:33",
   "accountNumber": "1017588888", "subAccount": "", "code": null,
   "content": "SEVN63DC8E5C chuyen tien", "transferType": "in",
   "description": "NGUYEN VAN A chuyen tien", "transferAmount": 5000000,
   "accumulated": 105000000, "referenceCode": "FT24012345678"}
  ```
- `id` is stable across retries and replays — the dedup key. `transferAmount` is always positive integer VND; direction is `transferType` (`in`/`out`). `transactionDate` is `YYYY-MM-DD HH:mm:ss` in Vietnam time. No ordering guarantee.
- API key auth header: `Authorization: Apikey <key>`.
- Success = HTTP 200/201 **and** body exactly `{"success": true}` **and** within 30 s. Anything else is a failure and is retried (connection errors always; non-2xx only if "auto-retry on server error" is enabled in SePay).
- SePay's "send test" uses a mock `id` (e.g. `0`).

**Discord** (Interactions over HTTP):
- Interactions endpoint must verify `X-Signature-Ed25519` over `X-Signature-Timestamp + raw_body` with the app's public key, reject bad signatures with 401, answer `PING` (type 1) with `{"type": 1}`, and respond to every interaction within 3 s.
- Ruby's OpenSSL supports Ed25519 via `OpenSSL::PKey.new_raw_public_key("ED25519", key_bytes)` — no gem needed. Verified on the dev machine (OpenSSL 3.5.5); the project targets Ruby 3.4.4 / `ruby:3.4.4-slim` (Dockerfile), so the plan must include a check that this works inside the production image.

**Project:** Rails conventions in `CLAUDE.md` — fat models, Minitest + fixtures, mocha, no new dependencies, don't auto-run migrations.

## Approaches considered (for the Discord side)

1. **Discord bot app + HTTP interactions endpoint in Maybe — chosen.** Maybe posts messages with the bot token via Discord REST (Faraday, already a dependency) with a select menu and buttons; Discord POSTs clicks to Maybe. No new gem, no extra process; requires one-time Discord application setup. The only option that keeps "categorize by clicking in Discord".
2. Plain Discord webhook with signed links to a Maybe page. Cheapest (no bot), but each categorization is a browser round-trip and notes need a web form.
3. Gateway bot (`discordrb`) in its own process. Full power, but adds a dependency and an always-on process.

(Keeping n8n only for Discord was rejected: the goal is to remove n8n.)

## Design

### Overall flow

```
SePay ──POST /webhooks/sepay?account_id=…──▶ Maybe
  Maybe: auth (API key) → find account → dedupe on SePay id → create entry
         → apply family Rules to this one transaction → enqueue jobs
  Maybe ──200 {"success": true}──▶ SePay
  Job: account sync (existing)
  Job: post Discord message (category dropdown, Add note, Skip)
User clicks in Discord ──POST /webhooks/discord──▶ Maybe
  Maybe: verify Ed25519 → update transaction → respond UPDATE_MESSAGE (message shows ✅ new state)
```

### 1. SePay endpoint

- Route: `post "sepay"` and `post "discord"` added to the existing `namespace :webhooks` block in `config/routes.rb`; actions on `WebhooksController` (which already skips session auth and CSRF). Not under `/api/v1`: `Api::V1::BaseController` treats any `Authorization` header as an OAuth bearer token and would reject `Apikey …`.
- **Auth:** parse `Authorization: Apikey <value>`; `ApiKey.find_by_value(value)`; require `active?` and the `read_write` scope. The key's user determines the family. On failure: 401. The user reuses an existing Maybe API key (created in Settings → API key) in SePay's webhook config; revoking it cuts SePay off.
- **Account:** `account_id` query param in the webhook URL, looked up within the key's family (`family.accounts.find`). Missing/foreign account: 404. One SePay webhook per bank account if more are added later.
- **Test pings:** payload `id` of `0` → respond `{"success": true}` without recording. *(Builder-check call — see Calls below.)*
- **Dedup:** new column `entries.external_id` (string, nullable) with a unique index on `[account_id, external_id]` (partial: `WHERE external_id IS NOT NULL`). Value: `"sepay:#{id}"`. If an entry already exists → respond `{"success": true}`, do nothing else. A race on concurrent retries is caught by rescuing `ActiveRecord::RecordNotUnique` and treating it as a duplicate.
- **Entry created:**
  | Field | Value |
  |---|---|
  | `name` | `content` |
  | `notes` | `content` (kept so the original memo survives if a Discord note later replaces `name`) |
  | `date` | date part of `transactionDate` (first 10 chars; Vietnam local date, no TZ conversion) |
  | `amount` | `transferAmount` for `out` (positive = outflow in Maybe); `-transferAmount` for `in` |
  | `currency` | the account's currency |
  | `external_id` | `"sepay:#{id}"` |
  | entryable | `Transaction`, no category |
- Attributes are **not** locked on creation, so Rules may set category/name/merchant.
- **Rules:** after save, apply each of the family's active transaction rules to just this transaction (see §3). Synchronously, before responding — it is a handful of scoped queries.
- Then `entry.sync_account_later` (existing) and enqueue the Discord notification job (§4).
- Respond `200 {"success": true}` (rendered exactly that JSON). Malformed body / missing required fields → 400 (SePay will show a failed delivery). Unexpected errors → 500 and report to Sentry so SePay retries. (Existing Plaid/Stripe webhooks return 400 on errors; 500 is deliberate here because SePay only retries non-2xx and we want server faults retried.)
- Business logic lives in a model, not the controller — e.g. `Account#record_sepay_transfer(payload)` or a `SepayTransfer` PORO in `app/models/` returning the entry or `:duplicate`. Naming is the builder's call.

### 2. Migration

`add_column :entries, :external_id, :string` + the partial unique index above. Generate it; do not run it (project rule).

### 3. Rules on a single transaction

`Rule#apply` currently runs actions over the whole matching scope (`app/models/rule.rb`). Add a way to restrict that scope to given transaction(s) — e.g. `rule.apply(only: transaction)` merging `where(id: transaction.id)` into `matching_resources_scope`. Rule actions already respect attribute locks. Which rules run: `family.rules.where(resource_type: "transaction", active: true)` — respecting the toggle the user sees in the UI. Known mismatch: `Family::Syncer` currently applies **all** rules (no `active` filter) on every family sync, so an inactive rule can still categorize the transaction later. Not fixed here. Rules with AI actions may enqueue their existing jobs; that's fine.

Because rules re-run on every family sync, a rule may change a transaction's category after its Discord message was posted, leaving the message stale. Accepted.

### 4. Discord notification (outbound)

- Config via ENV (read in one place, e.g. a small `Provider::Discord` client following the `Provider::*` pattern): `DISCORD_BOT_TOKEN`, `DISCORD_PUBLIC_KEY`, `DISCORD_CHANNEL_ID`. If unset, the notification job is a no-op (SePay recording still works).
- Background job (Sidekiq/ActiveJob, with retries) posts `POST https://discord.com/api/v10/channels/{DISCORD_CHANNEL_ID}/messages` with `Authorization: Bot <token>`, via Faraday.
- Message content (Vietnamese labels kept as today):
  ```
  💰 Giao dịch mới — 50.000 ₫ (out)
  📋 BHX 1234 thanh toan
  🏷 Market            ← or "❓ Uncategorized"
  ```
  Amount formatted server-side as VND with `.` thousands separator.
- Components:
  - Row 1: string select, `custom_id: "category:<transaction_id>"`, options = the family's categories (value = category id, label = name), pre-selecting the current category if any. Discord allows max 25 options: if more, prefer expense or income categories according to the transfer direction, then alphabetical (builder may refine).
  - Row 2: button **Add note** (`custom_id: "note:<transaction_id>"`), button **Skip** (danger style, `custom_id: "skip:<transaction_id>"`).
- Every recorded transfer is posted, matched or not.

### 5. Discord interactions endpoint (inbound)

`POST /webhooks/discord`:
- Read raw body; verify Ed25519 signature with `DISCORD_PUBLIC_KEY`; invalid → 401.
- `type 1` (PING) → `{"type": 1}`.
- `type 3` (MESSAGE_COMPONENT), dispatch on `custom_id` prefix:
  - `category:<id>` → set `transaction.category` to the selected category (must belong to the transaction's family), lock `category_id` **on the transaction** (`transaction.lock_attr!(:category_id)`) so rules, which re-run on every family sync, never overwrite it. Respond `type 7` (UPDATE_MESSAGE) re-rendering the message showing `✅ <Category>`, components kept so it can be changed again.
  - `skip:<id>` → set `entry.excluded = true` (kept, but out of reports/budgets; undoable in Maybe). Respond `type 7` showing `⏭ Skipped`, components removed.
  - `note:<id>` → respond `type 9` (MODAL), `custom_id: "note_modal:<id>"`, one short/paragraph text input "Note".
- `type 5` (MODAL_SUBMIT) `note_modal:<id>` → set `entry.name` to the note (non-blank) and lock `name` **on the entry** (`entry.lock_attr!(:name)`; `name` lives on `Entry`, and `SetTransactionName` checks the entry's lock — a transaction-level lock does nothing); respond `type 7` re-rendering the message with the new name.
- Unknown transaction id → respond with an ephemeral message ("Transaction not found"), `type 4` with `flags: 64`.
- Updates are synchronous and must finish well within 3 s; also call `entry.sync_account_later` only when `excluded` changes (category/name don't affect balances).
- Transaction lookup is by id across all families: acceptable because only a correctly signed request from our own Discord app reaches this code, and only our bot creates these components. Single-family-per-install is a stated non-goal limitation.

### 6. Responses summary

| Endpoint | Case | Response |
|---|---|---|
| `/webhooks/sepay` | recorded / duplicate / test id 0 | 200 `{"success": true}` |
| | bad/missing key, wrong scope | 401 |
| | account not in family | 404 |
| | malformed payload | 400 |
| | unexpected error | 500 (Sentry) |
| `/webhooks/discord` | bad signature | 401 |
| | PING | 200 `{"type":1}` |
| | component/modal | 200 interaction response as above |

### 7. Testing (Minitest + fixtures + mocha)

- SePay controller: records a transfer with correct sign/date/name/notes/external_id; duplicate `id` returns success and creates nothing; bad key → 401; read-only key → 401; foreign account → 404; test id 0 records nothing; enqueues the Discord job.
- Rule application on a single transaction: a "name contains BHX → category" rule categorizes the new transaction and does not touch others.
- Discord interactions: generate an Ed25519 keypair in the test, stub `DISCORD_PUBLIC_KEY`; bad signature → 401; PING; select sets + locks category; skip sets excluded; note opens modal; modal submit sets name.
- Notification job: stubs Faraday/HTTP and asserts payload shape (custom_ids, options). No real Discord calls.

### 8. Rollout (manual, for the user)

1. Rotate the Maybe API key and MISA password that were embedded in the n8n JSON.
2. Run the migration; set the three `DISCORD_*` env vars; create a Discord application + bot, invite it to the server with send-message permission in the channel; set the app's Interactions Endpoint URL to `https://money.locle.dev/webhooks/discord`.
3. Create Rules in Maybe for the old n8n merchants (QAHZUY6890 / 83398 → Restaurant, BHX → Market, Grab, KFM — user decides categories).
4. In SePay: webhook URL `https://money.locle.dev/webhooks/sepay?account_id=<uuid>`, auth = API Key with the Maybe key, enable auto-retry on server error. Send a test, then disable the n8n workflow.

**Cutover duplicates.** Entries n8n created have no `external_id`, so dedup can't see them. The risk is small: n8n answers SePay with 200 *before* doing any work, so SePay never retries a delivery n8n received. The remaining exposure is a manual "resend" in SePay of a transfer n8n already recorded — don't replay pre-cutover transfers. No backfill or fuzzy matching is built.

## Calls made by the designer (reviewable)

- Reuse Maybe `ApiKey` (read_write) for SePay auth rather than a new secret.
- Account chosen by `account_id` URL param, not by mapping `accountNumber`.
- `notes` = SePay `content`; SePay `description` not stored.
- Rules run synchronously in the webhook request on that one transaction.
- Every transfer is posted to Discord, not only unmatched ones.
- Discord config via ENV, not in-app Settings.
- Category/name set from Discord are locked against later rule runs.
- SePay test pings (`id` 0) are acknowledged but not recorded.
- Only `active` rules run on incoming transfers (family sync's all-rules behavior left as is).
- No dedup against entries n8n created before cutover; handled by rollout order.

## Decided by the user

- Remove MISA; Maybe is the only target.
- Discord categorization by clicking in Discord (Option B), built as a Discord bot with an HTTP interactions endpoint (Approach 1).
- **Skip** marks the transaction excluded (kept, out of reports), rather than deleting it or leaving it uncategorized.

## Left to the builder

- Class/module names and file layout for the SePay recorder and Discord client.
- Exact Discord message wording/formatting beyond the shape above.
- How to choose the 25 category options when a family has more.
