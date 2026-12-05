# SePay Webhook + Discord Categorization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** SePay POSTs bank transfers straight to Maybe, which records each one exactly once, categorizes it with the family's Rules, and posts it to Discord where the user can categorize, add a note, or skip it by clicking.

**Architecture:** Two new actions on the existing `WebhooksController` (`sepay`, `discord`). Domain logic in POROs under `app/models/`: `SepayTransfer` (records a payload), `DiscordTransactionMessage` (renders a Discord message), `DiscordInteraction` (handles a click). `Provider::Discord` wraps Discord REST + Ed25519 verification. A job posts the message so SePay's acknowledgement never depends on Discord.

**Tech Stack:** Rails 7, Postgres, Sidekiq/ActiveJob, Faraday (existing), Ruby OpenSSL Ed25519, Minitest + fixtures + mocha + webmock + climate_control.

**Spec:** `docs/superpowers/specs/2026-12-05-sepay-webhook-discord-design.md`

## Global Constraints

- No new gems; no long-running processes.
- Use `Current.user` / `Current.family` conventions only where a session exists; these webhook endpoints have none — derive family from the API key / record.
- Do not run migrations against the dev database (project rule). Write the migration **and** update `db/schema.rb` by hand so the test DB picks it up; the user runs `bin/rails db:migrate` themselves.
- Hardcode English/Vietnamese strings; no i18n.
- Minitest + fixtures + mocha only. No real HTTP in tests (webmock is on).
- SePay success response body is exactly `{"success": true}` with status 200.
- ENV names: `DISCORD_BOT_TOKEN`, `DISCORD_PUBLIC_KEY`, `DISCORD_CHANNEL_ID`.
- Discord API base: `https://discord.com/api/v10`.
- Dedup key stored as `"sepay:#{payload["id"]}"` in `entries.external_id`.

## Review Focus

1. **Concurrent SePay retries of the same `id`** — two requests race past the existence check; expected: one entry, both get `{"success": true}` (rescue `ActiveRecord::RecordNotUnique`). Test in Task 3.
2. **Payload with `transferAmount` as a string or missing `transactionDate`** — SePay can be configured for form-encoded bodies; expected: numeric strings accepted, missing required fields → 400, never a 500. Tests in Tasks 3 and 5.
3. **Discord click on a transaction that was deleted in Maybe** — expected: ephemeral "Transaction not found" (type 4, flags 64), not a 500 (Discord would show "interaction failed"). Test in Task 6.
4. **Category id in a select from another family** (forged or stale) — expected: ignored with ephemeral error, category unchanged. Test in Task 6.
5. **Discord env vars unset** — expected: SePay recording still returns success; notification job does nothing; interactions endpoint returns 401. Tests in Tasks 4 and 6.

---

### Task 1: `entries.external_id` column

**Files:**
- Create: `db/migrate/20261205000000_add_external_id_to_entries.rb`
- Modify: `db/schema.rb` (entries table + `ActiveRecord::Schema[...].define(version:)`)
- Test: `test/models/entry_test.rb` (create)

**Interfaces:**
- Produces: `entries.external_id :string` (nullable), unique index `index_entries_on_account_id_and_external_id` on `[account_id, external_id]` `where: "external_id IS NOT NULL"`.

- [ ] **Step 1: Write the failing test** in `test/models/entry_test.rb`

```ruby
test "external_id is unique per account" do
  account = accounts(:depository)
  attrs = { date: Date.current, amount: 10, currency: "USD", name: "x", entryable: Transaction.new, external_id: "sepay:1" }
  account.entries.create!(attrs)
  assert_raises(ActiveRecord::RecordNotUnique) { account.entries.create!(attrs.merge(entryable: Transaction.new)) }
  assert accounts(:credit_card).entries.create!(attrs.merge(entryable: Transaction.new)).persisted?
end
```

- [ ] **Step 2: Run** `bin/rails test test/models/entry_test.rb -n "/external_id/"` — Expected: FAIL (`unknown attribute 'external_id'`).
- [ ] **Step 3: Write the migration** (`add_column :entries, :external_id, :string` + the partial unique index) and mirror it in `db/schema.rb`: add `t.string "external_id"` and `t.index ["account_id", "external_id"], name: "index_entries_on_account_id_and_external_id", unique: true, where: "(external_id IS NOT NULL)"` in the `entries` block; bump the schema version to `2026_12_05_000000`. Do **not** run `db:migrate`.
- [ ] **Step 4: Run** the test again — Expected: PASS (test DB reloads from schema.rb; if not, `bin/rails db:test:prepare`).
- [ ] **Step 5: Commit** — `git commit -m "Add external_id to entries for webhook dedup"`

---

### Task 2: Apply rules to a single transaction

**Files:**
- Modify: `app/models/rule.rb` (`apply`, `matching_resources_scope`)
- Modify: `app/models/transaction.rb`
- Test: `test/models/rule_test.rb`, `test/models/transaction_test.rb` (create)

**Interfaces:**
- Produces: `Rule#apply(ignore_attribute_locks: false, only: nil)` — `only` is a `Transaction` or array of ids; when given, the matching scope gets `.where(id: only)`. Existing callers unchanged.
- Produces: `Transaction#apply_active_rules!` → runs `entry.account.family.rules.where(resource_type: "transaction", active: true).each { |r| r.apply(only: self) }`, then `reload`s.

- [ ] **Step 1: Write failing tests**

```ruby
# rule_test.rb
test "apply with only: touches just that transaction" do
  family = families(:dylan_family); account = accounts(:depository)
  category = categories(:food_and_drink)
  a = create_transaction(account: account, name: "BHX 1"); b = create_transaction(account: account, name: "BHX 2")
  rule = Rule.create!(family: family, resource_type: "transaction", active: true,
    conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: "BHX") ],
    actions: [ Rule::Action.new(action_type: "set_transaction_category", value: category.id) ])
  rule.apply(only: a.transaction)
  assert_equal category, a.transaction.reload.category
  assert_nil b.transaction.reload.category
end

# transaction_test.rb
test "apply_active_rules! ignores inactive rules" do
  # same setup, one active rule (category A) and one inactive rule (category B) both matching
  # assert category == A after entry.transaction.apply_active_rules!
end
```
(`create_transaction` is the existing helper in `test/support/entries_test_helper.rb`; check its signature.)

- [ ] **Step 2: Run** `bin/rails test test/models/rule_test.rb test/models/transaction_test.rb` — Expected: FAIL (`unknown keyword: :only`).
- [ ] **Step 3: Implement** both methods as specified.
- [ ] **Step 4: Run** the same command — Expected: PASS. Also run `bin/rails test test/models/rule_test.rb test/jobs/rule_job_test.rb` to confirm existing callers still pass.
- [ ] **Step 5: Commit** — `git commit -m "Allow applying rules to a single transaction"`

---

### Task 3: `SepayTransfer` — record a SePay payload

**Files:**
- Create: `app/models/sepay_transfer.rb`
- Test: `test/models/sepay_transfer_test.rb`

**Interfaces:**
- Consumes: `entries.external_id` (Task 1), `Transaction#apply_active_rules!` (Task 2).
- Produces:
  - `SepayTransfer.new(account:, payload:)` — `payload` is a Hash with string keys (SePay JSON).
  - `#record → Result` where `Result = Data.define(:status, :entry)`, `status` ∈ `:created`, `:duplicate`, `:ignored`.
  - `SepayTransfer::InvalidPayload < StandardError` raised when `id`, `transactionDate`, `transferType` (must be `in`/`out`) or `transferAmount` (must be a positive integer, numeric strings allowed) is missing/invalid.

Behavior (from spec §1): `id` `0` → `:ignored`, nothing written. Existing entry with `external_id "sepay:#{id}"` on the account → `:duplicate`. Otherwise create Entry: `name` = `content` (fallback `description`, then `"SePay transfer"` if both blank — `name` is NOT NULL), `notes` = `content`, `date` = `Date.parse(transactionDate[0, 10])`, `amount` = `+transferAmount` for `out` / `-transferAmount` for `in`, `currency` = `account.currency`, `external_id`, `entryable: Transaction.new`. Do not lock attributes. After save: `entry.transaction.apply_active_rules!`, `entry.sync_account_later`. Rescue `ActiveRecord::RecordNotUnique` on save → `:duplicate`.

- [ ] **Step 1: Write failing tests** (one `test` each):
  - `"records an outgoing transfer"` — payload `{"id"=>92704,"transactionDate"=>"2024-07-02 11:08:33","content"=>"BHX 1234","transferType"=>"out","transferAmount"=>50000,"description"=>"x"}` → status `:created`; entry `amount == 50000`, `name == "BHX 1234"`, `notes == "BHX 1234"`, `date == Date.new(2024,7,2)`, `external_id == "sepay:92704"`, `currency == account.currency`.
  - `"incoming transfer is negative"` — `transferType "in"`, `5000000` → `amount == -5000000`.
  - `"duplicate id records nothing"` — record twice → second status `:duplicate`, `assert_no_difference "Entry.count"`.
  - `"race on unique index is a duplicate"` — `Entry.any_instance.stubs(:save!).raises(ActiveRecord::RecordNotUnique)` (or whichever persist call you use) → `:duplicate`.
  - `"test ping id 0 is ignored"` → `:ignored`, no entry.
  - `"numeric string amount accepted"` — `"transferAmount" => "50000"` → `amount == 50000`.
  - `"invalid payload raises"` — for each of: missing `transactionDate`; `transferType "sideways"`; `transferAmount 0` → `assert_raises SepayTransfer::InvalidPayload`.
  - `"applies active rules and syncs"` — `Transaction.any_instance.expects(:apply_active_rules!).once`; `Entry.any_instance.expects(:sync_account_later).once`.
- [ ] **Step 2: Run** `bin/rails test test/models/sepay_transfer_test.rb` — Expected: FAIL (`uninitialized constant SepayTransfer`).
- [ ] **Step 3: Implement** `SepayTransfer` as specified.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -m "Add SepayTransfer to record SePay webhook payloads"`

---

### Task 4: Discord provider, message, and notification job

**Files:**
- Create: `app/models/provider/discord.rb`, `app/models/discord_transaction_message.rb`, `app/jobs/discord_notify_transaction_job.rb`
- Modify: `.env.example` and `.env.local.example` (add the three `DISCORD_*` vars with a comment)
- Test: `test/models/provider/discord_test.rb`, `test/models/discord_transaction_message_test.rb`, `test/jobs/discord_notify_transaction_job_test.rb`

**Interfaces:**
- Produces `Provider::Discord`:
  - `Provider::Discord.from_env → Provider::Discord or nil` (nil unless all three ENV vars present).
  - `#initialize(bot_token:, public_key:, channel_id:)`; readers `channel_id`.
  - `#create_message(payload) → Hash` — `POST https://discord.com/api/v10/channels/{channel_id}/messages`, headers `Authorization: Bot <token>`, `Content-Type: application/json`, JSON body; raises `Provider::Discord::Error` on non-2xx (so the job retries).
  - `#valid_signature?(raw_body:, signature:, timestamp:) → Boolean` — Ed25519 over `timestamp + raw_body`; `public_key` is hex; `OpenSSL::PKey.new_raw_public_key("ED25519", [public_key].pack("H*")).verify(nil, [signature].pack("H*"), timestamp + raw_body)`; returns false (never raises) on blank/malformed input.
- Produces `DiscordTransactionMessage.new(transaction, state: :pending)` with `state` ∈ `:pending`, `:categorized`, `:skipped`; `#to_h → { content:, components: }`.
- Produces `DiscordNotifyTransactionJob.perform_later(transaction)` — no-op if `Provider::Discord.from_env` is nil; else `create_message(DiscordTransactionMessage.new(transaction).to_h)`.

Message rules (spec §4, §5):
- `content` = three lines joined with `"\n"`:
  1. `"💰 Giao dịch mới — #{amount} (#{direction})"` — `direction` is `"in"` if `entry.amount.negative?` else `"out"`; `amount` for VND is the absolute integer with `.` thousands separator plus `" ₫"` (e.g. `"50.000 ₫"`); other currencies use `entry.amount_money.abs.format`.
  2. `"📋 #{entry.name}"`
  3. `:pending` → `"🏷 #{category.name}"` or `"❓ Uncategorized"`; `:categorized` → `"✅ #{category.name}"`; `:skipped` → `"⏭ Skipped"`.
- `components` (empty array when `:skipped`):
  - Row 1 `{type: 1, components: [{type: 3, custom_id: "category:#{transaction.id}", placeholder: "Choose category", options: [...]}]}`; each option `{label: name, value: id, default: id == transaction.category_id}`; options = family categories `alphabetically`; if more than 25, keep those whose `classification` matches direction (`"income"` for in, `"expense"` for out), still alphabetical, first 25.
  - Row 2 `{type: 1, components: [{type: 2, style: 2, label: "Add note", custom_id: "note:#{id}"}, {type: 2, style: 4, label: "Skip", custom_id: "skip:#{id}"}]}`.

- [ ] **Step 1: Write failing tests**
  - Provider: `"create_message posts to channel with bot auth"` — `stub_request(:post, "https://discord.com/api/v10/channels/123/messages").with(headers: {"Authorization"=>"Bot tok"}, body: {content: "hi"}.to_json).to_return(status: 200, body: {id: "9"}.to_json)`; assert returned `"id" == "9"`. `"create_message raises on 500"`. `"valid_signature?"` — `key = OpenSSL::PKey.generate_key("ED25519")`, `public_key = key.raw_public_key.unpack1("H*")`, `sig = key.sign(nil, "123" + "{}").unpack1("H*")` → true; tampered body → false; `signature: "zz"` → false. `"from_env nil when unset"` / present with `ClimateControl.modify`.
  - Message: VND entry (create an account with `currency: "VND"` in the test) amount 50000 named `"BHX 1234"`, no category → content `"💰 Giao dịch mới — 50.000 ₫ (out)\n📋 BHX 1234\n❓ Uncategorized"`; select `custom_id == "category:#{transaction.id}"`; button custom_ids `note:`/`skip:`. With category Food & Drink and `state: :categorized` → last line `"✅ Food & Drink"` and that option `default: true`. `state: :skipped` → last line `"⏭ Skipped"`, `components == []`. Income entry (amount -5000000) → `"5.000.000 ₫ (in)"`. 26+ categories case → 25 options, all matching classification.
  - Job: with env unset → `Provider::Discord.any_instance.expects(:create_message).never`; with env set → `expects(:create_message).with(DiscordTransactionMessage.new(t).to_h)`.
- [ ] **Step 2: Run** `bin/rails test test/models/provider/discord_test.rb test/models/discord_transaction_message_test.rb test/jobs/discord_notify_transaction_job_test.rb` — Expected: FAIL (constants undefined).
- [ ] **Step 3: Implement** the three classes and add the ENV vars to `.env.example`.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -m "Add Discord provider, transaction message and notify job"`

---

### Task 5: `POST /webhooks/sepay`

**Files:**
- Modify: `config/routes.rb` (`namespace :webhooks` → add `post "sepay"`), `app/controllers/webhooks_controller.rb`
- Test: `test/controllers/webhooks_controller_test.rb` (replace the empty stub)

**Interfaces:**
- Consumes: `SepayTransfer` (Task 3), `DiscordNotifyTransactionJob` (Task 4), `ApiKey.find_by_value`.
- Produces: route helper `webhooks_sepay_url`.

Behavior (spec §1, §6): parse `Authorization` header; must match `/\AApikey (.+)\z/`; `ApiKey.find_by_value($1)` must exist and `scopes.include?("read_write")` → else `401 {"success": false, "error": "unauthorized"}`. `account = api_key.user.family.accounts.find_by(id: params[:account_id])` → nil → 404. Payload: `JSON.parse(request.raw_post)` when content type is JSON, else `request.request_parameters` (form-encoded) — normalize to string-keyed Hash. `SepayTransfer::InvalidPayload` / `JSON::ParserError` → 400. Result `:created` → `DiscordNotifyTransactionJob.perform_later(result.entry.transaction)`. For `:created`, `:duplicate`, `:ignored` → `render json: { success: true }, status: :ok`. Other exceptions → `Sentry.capture_exception`, 500.

- [ ] **Step 1: Write failing tests** (setup: fresh `ApiKey` for `users(:family_admin)` with `scopes: ["read_write"]`, pattern from `test/controllers/api/v1/transactions_controller_test.rb` setup; `@account = accounts(:depository)`; helper `post_sepay(payload, key: @api_key.display_key, account_id: @account.id)` posting JSON with `"Authorization" => "Apikey #{key}"`):
  - `"records transfer and returns exact success body"` — `assert_difference "Entry.count", 1`; `assert_response :ok`; `assert_equal({ "success" => true }, response.parsed_body)`; `assert_enqueued_with(job: DiscordNotifyTransactionJob)`.
  - `"duplicate returns success without new entry"`.
  - `"rejects missing, wrong-scheme, unknown and read-only keys"` — no header, `"Bearer #{key}"`, `"Apikey nope"`, read-only key → 401 each, no entry.
  - `"account from another family is 404"` — `account_id: accounts(:...)` belonging to another family (create one under `families(:empty)` if no fixture fits).
  - `"malformed payload is 400"` — body `"not json"`; and JSON missing `transferAmount`.
  - `"form-encoded payload is accepted"` — `post webhooks_sepay_url(account_id: ...), params: {id: "5", transactionDate: "...", transferType: "out", transferAmount: "1000", content: "x"}, headers: auth` → 200, entry created.
  - `"discord failure does not affect response"` — env unset; still 200 (job is enqueued and no-ops).
- [ ] **Step 2: Run** `bin/rails test test/controllers/webhooks_controller_test.rb` — Expected: FAIL (no route).
- [ ] **Step 3: Implement** the route and `WebhooksController#sepay` (keep it thin; auth/payload parsing in private methods).
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -m "Add SePay webhook endpoint"`

---

### Task 6: `POST /webhooks/discord` interactions

**Files:**
- Create: `app/models/discord_interaction.rb`
- Modify: `config/routes.rb` (add `post "discord"`), `app/controllers/webhooks_controller.rb`
- Test: `test/models/discord_interaction_test.rb`, `test/controllers/webhooks_controller_test.rb`

**Interfaces:**
- Consumes: `Provider::Discord#valid_signature?`, `DiscordTransactionMessage` (Task 4).
- Produces: `DiscordInteraction.new(payload).response → Hash` (the JSON body to return); route helper `webhooks_discord_url`.

`DiscordInteraction#response` (spec §5), payload is Discord's interaction JSON (string keys):
- `type 1` → `{type: 1}`.
- `type 3`, `data.custom_id`:
  - `"category:<tid>"`, `data.values[0]` = category id → category must be in the transaction's family (`entry.account.family.categories.find_by(id:)`), else ephemeral `"Category not found"`. `transaction.update!(category:)`; `transaction.lock_attr!(:category_id)`; respond `{type: 7, data: DiscordTransactionMessage.new(transaction, state: :categorized).to_h}`.
  - `"skip:<tid>"` → `entry.update!(excluded: true)`; `entry.sync_account_later`; respond type 7 with `state: :skipped`.
  - `"note:<tid>"` → `{type: 9, data: {custom_id: "note_modal:<tid>", title: "Add note", components: [{type: 1, components: [{type: 4, custom_id: "note", label: "Note", style: 1, required: true, max_length: 200}]}]}}`.
- `type 5`, `data.custom_id "note_modal:<tid>"`, note = `data.components[0].components[0].value.strip` → if present: `entry.update!(name: note)`; `entry.lock_attr!(:name)`; respond type 7 re-rendering with `state: :categorized` if a category is set, else `:pending`.
- Transaction not found / unknown custom_id / unknown type → `{type: 4, data: {content: "Transaction not found", flags: 64}}` (use `"Unsupported interaction"` for unknown custom_id/type).

Controller `WebhooksController#discord`: `provider = Provider::Discord.from_env`; return `head :unauthorized` unless `provider&.valid_signature?(raw_body: request.raw_post, signature: request.headers["X-Signature-Ed25519"], timestamp: request.headers["X-Signature-Timestamp"])`; `render json: DiscordInteraction.new(JSON.parse(request.raw_post)).response`.

- [ ] **Step 1: Write failing tests**
  - Model (one each): PING; select sets category **and** `transaction.locked?(:category_id)`, response `type == 7` whose content ends `"✅ Food & Drink"`; select with another family's category → type 4 flags 64, category unchanged; skip → `entry.excluded?`, type 7, `components == []`; note → type 9, `custom_id == "note_modal:#{id}"`; modal submit `"Lunch with team"` → `entry.name == "Lunch with team"`, `entry.locked?(:name)`, `transaction.locked?(:name)` is false; unknown transaction id → type 4 `"Transaction not found"`.
  - Controller: generate Ed25519 key as in Task 4; `ClimateControl.modify DISCORD_PUBLIC_KEY: hex, DISCORD_BOT_TOKEN: "t", DISCORD_CHANNEL_ID: "1"`; signed PING → 200 `{"type"=>1}`; bad signature → 401; env unset → 401. Post raw body with `headers: {"Content-Type"=>"application/json", "X-Signature-Ed25519"=>sig, "X-Signature-Timestamp"=>ts}` and `params: body_string` so the signed bytes equal `raw_post`.
- [ ] **Step 2: Run** `bin/rails test test/models/discord_interaction_test.rb test/controllers/webhooks_controller_test.rb` — Expected: FAIL.
- [ ] **Step 3: Implement** `DiscordInteraction`, route, and controller action.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Verify Ed25519 in the production base image:** `docker run --rm ruby:3.4.4-slim ruby -ropenssl -e 'k=OpenSSL::PKey.generate_key("ED25519"); p OpenSSL::PKey.new_raw_public_key("ED25519", k.raw_public_key).verify(nil, k.sign(nil,"m"), "m")'` — Expected: `true`. If Docker is unavailable, note it in the final report instead of skipping silently.
- [ ] **Step 6: Commit** — `git commit -m "Add Discord interactions endpoint for transaction categorization"`

---

### Task 7: Full verification

- [ ] **Step 1:** `bin/rails test` — Expected: 0 failures, 0 errors.
- [ ] **Step 2:** `bin/rubocop -f github -a` — Expected: no offenses remaining (commit autocorrections).
- [ ] **Step 3:** `bundle exec erb_lint ./app/**/*.erb -a` — Expected: no errors (no ERB changed; should be clean).
- [ ] **Step 4:** `bin/brakeman --no-pager` — Expected: no new warnings. (Raw-body parsing and unauthenticated webhook actions should not trigger; if they do, justify in the report.)
- [ ] **Step 5:** Commit any lint fixes — `git commit -m "Lint fixes"`.
- [ ] **Step 6:** Report to the user the manual rollout steps from spec §8 (rotate leaked secrets, run `bin/rails db:migrate`, Discord app setup + interactions URL `https://money.locle.dev/webhooks/discord`, create Rules, SePay webhook URL `https://money.locle.dev/webhooks/sepay?account_id=<uuid>` with API Key auth and auto-retry on).
