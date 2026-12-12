# Discord Daily Summary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A nightly job (23:00 Asia/Ho_Chi_Minh) posts a Vietnamese daily summary to Discord for every account that opts in, replacing the n8n "Summary money" workflow.

**Architecture:** Two new columns on `accounts` (on/off toggle plus optional channel). A PORO `DiscordDailySummaryMessage` builds the payload. `DiscordDailySummaryJob`, run by a fixed sidekiq-cron entry, loops over enabled accounts and posts through `Provider::Discord#create_message` with an optional channel override.

**Tech Stack:** Rails, Minitest + fixtures + mocha, WebMock, ClimateControl, sidekiq-cron.

**Spec:** `docs/superpowers/specs/2026-12-12-discord-daily-summary-design.md`

## Global Constraints

- Do NOT run migrations automatically. Write the migration, and run `bin/rails db:migrate` only in the test DB if needed for tests (`bin/rails test:db` resets it). The user runs dev migrations.
- Hardcode strings (no i18n). Message copy is Vietnamese, exactly as written in Task 2.
- Use `Current.family`, never `current_family`. Use design-system tokens in the form.
- No new dependencies.
- Discord message `content` must be ≤ 2000 characters.
- Each commit ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Family with nil `timezone`:** "today" must still resolve (fall back to `Time.zone`), not raise. Test in Task 3.
2. **Budget is nil** (`Budget.find_or_bootstrap` returns nil when the date is outside the valid range, e.g. a family with no entries): the message must still render, with the monthly lines as 0. Test in Task 2.
3. **Excluded transactions, and transactions on other days or other accounts:** none of them appear in "today". Test in Task 2.
4. **One account's Discord call raises:** the other accounts still get their summaries. Test in Task 3.
5. **Blank `discord_summary_channel_id` (`""` from the form):** treated as no override, so it posts to the env channel. Test in Task 3.

---

### Task 1: Account settings (migration, scope, form, params) + provider channel override

**Files:**
- Create: `db/migrate/20261212000000_add_discord_summary_to_accounts.rb`
- Modify: `db/schema.rb` (by running the migration in the test env, or by hand-editing to match)
- Modify: `app/models/account.rb` (scope)
- Modify: `app/controllers/concerns/accountable_resource.rb:82-85` (`account_params`)
- Modify: `app/views/accounts/_form.html.erb` (new section after `<%= yield form %>`)
- Modify: `app/models/provider/discord.rb` (`create_message`)
- Test: `test/models/account_test.rb`, `test/controllers/depositories_controller_test.rb`, `test/models/provider/discord_test.rb`

**Interfaces:**
- Produces: `accounts.discord_summary_enabled` (boolean, `null: false`, `default: false`), `accounts.discord_summary_channel_id` (string, nullable)
- Produces: `Account.discord_summary_enabled` scope = `visible.where(discord_summary_enabled: true)`
- Produces: `Provider::Discord#create_message(payload, channel_id: nil) -> Hash`. A blank `channel_id` means use `@channel_id`.

- [ ] **Step 1: Write the failing tests**

```ruby
# test/models/account_test.rb
test "discord_summary_enabled scope returns only enabled visible accounts" do
  accounts(:depository).update!(discord_summary_enabled: true)
  accounts(:credit_card).update!(discord_summary_enabled: true, status: "disabled")

  assert_equal [ accounts(:depository) ], Account.discord_summary_enabled.to_a
end

# test/controllers/depositories_controller_test.rb
test "updates discord summary settings" do
  patch depository_path(@account), params: { account: { discord_summary_enabled: "1", discord_summary_channel_id: "999" } }

  @account.reload
  assert @account.discord_summary_enabled
  assert_equal "999", @account.discord_summary_channel_id
end

# test/models/provider/discord_test.rb
test "create_message posts to override channel when given" do
  stub = stub_request(:post, "https://discord.com/api/v10/channels/777/messages").to_return(status: 200, body: { id: "1" }.to_json)
  @discord.create_message({ content: "hi" }, channel_id: "777")
  assert_requested stub
end

test "create_message falls back to default channel when override blank" do
  stub = stub_request(:post, "https://discord.com/api/v10/channels/123/messages").to_return(status: 200, body: { id: "1" }.to_json)
  @discord.create_message({ content: "hi" }, channel_id: "")
  assert_requested stub
end
```

Check that `accounts(:credit_card)` isn't disabled already and that `"disabled"` is a valid status. If it isn't, use whichever non-visible status `Account` defines (for example `pending_deletion`).

- [ ] **Step 2: Run the tests to verify they fail**

Run: `bin/rails test test/models/account_test.rb test/controllers/depositories_controller_test.rb test/models/provider/discord_test.rb`
Expected: FAIL (unknown attribute / unknown keyword `channel_id`)

- [ ] **Step 3: Implement**
  - The migration (`ActiveRecord::Migration[7.2]`, or whatever version the latest migration uses) adds the two columns above. Update `db/schema.rb` to match. Applying it to the test DB (`RAILS_ENV=test bin/rails db:migrate`) is allowed. Do not migrate dev.
  - Add the scope to `Account`.
  - `account_params`: add `:discord_summary_enabled, :discord_summary_channel_id` to the permit list.
  - Form: after `<%= yield form %>`, add a `<fieldset>` with a "Discord summary" heading (`text-sm font-medium text-primary`), `form.check_box :discord_summary_enabled, label: "Send daily summary to Discord"`, and `form.text_field :discord_summary_channel_id, label: "Discord channel ID", placeholder: "Leave blank to use default channel"`. Hardcoded English.
  - `create_message`: post to `channel_id.presence || @channel_id`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: the same command as Step 2, plus `bin/rails test test/jobs/discord_notify_transaction_job_test.rb`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add db/migrate/20261212000000_add_discord_summary_to_accounts.rb db/schema.rb app/models/account.rb app/controllers/concerns/accountable_resource.rb app/views/accounts/_form.html.erb app/models/provider/discord.rb test/models/account_test.rb test/controllers/depositories_controller_test.rb test/models/provider/discord_test.rb
git commit -m "Add per-account Discord summary settings and channel override"
```

---

### Task 2: `DiscordDailySummaryMessage`

**Files:**
- Create: `app/models/discord_daily_summary_message.rb`
- Test: `test/models/discord_daily_summary_message_test.rb`

**Interfaces:**
- Consumes: `Budget.find_or_bootstrap(family, start_date:) -> Budget | nil`, `Budget#actual_income`, `Budget#actual_spending` (numeric)
- Produces: `DiscordDailySummaryMessage.new(account, date:)`, `#to_h -> { content: String, allowed_mentions: { parse: [] } }`

**Exact copy** (each line joined by `"\n"`; `<money>` uses the VND formatter below):

```
📊 Tổng kết ngày #{date.strftime("%d/%m/%Y")} — #{account.name}
💰 Số dư còn lại (tháng): <money(income - spending)>
📈 Thu nhập tháng: <money(income)>
📉 Chi tiêu tháng: <money(spending)>
🔴 Tổng chi hôm nay: <money(sum of positive entry amounts today)>
🟢 Tổng thu hôm nay: <money(abs sum of negative entry amounts today)>

📂 Giao dịch hôm nay (#{count}):
- #{entry.name} (#{category&.name || "Uncategorized"}): <money(entry.amount.abs)>
```

If there are no transactions today, the list is the single line `  Không có giao dịch nào`.

**Rules:**
- Today's transactions: `account.entries.where(entryable_type: "Transaction", date: date, excluded: false)`, ordered by `created_at`, with `includes(entryable: :category)`. A positive amount is an expense; a negative amount is income (Maybe's sign convention).
- If the budget is nil, income and spending are 0.
- Money formatting: when `account.currency == "VND"`, use dot thousands separators with ` ₫` after the number (`"432.749 ₫"`), keeping a leading `-` for negative values. Otherwise use `Money.new(value, account.currency).format`. Extract the VND formatting from `DiscordTransactionMessage#formatted_amount` into a shared private helper only if that stays trivial. Otherwise duplicate the small method; don't over-abstract.
- 2000-character limit: add transaction lines one at a time while `content.length` stays ≤ 1900. If any lines are left over, finish with `…và #{remaining} giao dịch khác`.

- [ ] **Step 1: Write the failing tests** (using `EntriesTestHelper#create_transaction`; set `accounts(:depository).update!(currency: "VND")` in tests that check VND output)
  - `"includes header with date and account name"`: content starts with `"📊 Tổng kết ngày 12/12/2026 — #{account.name}"` for `date: Date.new(2026, 12, 12)` (wrap in `travel_to` that date).
  - `"lists today's transactions with category and VND amounts"`: create an expense of 432749 VND named "Coffee" with category `categories(:food_and_drink)` dated today. Assert content includes `"- Coffee (#{categories(:food_and_drink).name}): 432.749 ₫"` and `"🔴 Tổng chi hôm nay: 432.749 ₫"`.
  - `"income transactions counted in today's income"`: amount -500000 means content includes `"🟢 Tổng thu hôm nay: 500.000 ₫"`.
  - `"ignores excluded, other-day and other-account transactions"`: create one each (an `excluded: true` entry, one dated yesterday, one on `accounts(:credit_card)`). Assert content includes `"Giao dịch hôm nay (0):"` and `"  Không có giao dịch nào"`.
  - `"uncategorized transaction labelled Uncategorized"`.
  - `"monthly lines use family budget"`: stub `Budget.stubs(:find_or_bootstrap).returns(OpenStruct.new(actual_income: 1000000, actual_spending: 400000))`. Assert it includes `"💰 Số dư còn lại (tháng): 600.000 ₫"`, `"📈 Thu nhập tháng: 1.000.000 ₫"` and `"📉 Chi tiêu tháng: 400.000 ₫"`.
  - `"nil budget renders zeros"`: `Budget.stubs(:find_or_bootstrap).returns(nil)` means it includes `"📈 Thu nhập tháng: 0 ₫"`.
  - `"truncates long lists under 2000 chars"`: create 80 transactions with 40-character names. Assert `content.length <= 2000` and that content matches `/…và \d+ giao dịch khác\z/`.
  - `"disables mentions"`: `to_h[:allowed_mentions] == { parse: [] }`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `bin/rails test test/models/discord_daily_summary_message_test.rb`
Expected: FAIL (uninitialized constant DiscordDailySummaryMessage)

- [ ] **Step 3: Implement `DiscordDailySummaryMessage` in `app/models/discord_daily_summary_message.rb`** following the rules above.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `bin/rails test test/models/discord_daily_summary_message_test.rb test/models/discord_transaction_message_test.rb`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/models/discord_daily_summary_message.rb test/models/discord_daily_summary_message_test.rb
git commit -m "Add Discord daily summary message"
```

(Include `app/models/discord_transaction_message.rb` if the formatter was shared.)

---

### Task 3: `DiscordDailySummaryJob` + schedule

**Files:**
- Create: `app/jobs/discord_daily_summary_job.rb`
- Modify: `config/schedule.yml`
- Test: `test/jobs/discord_daily_summary_job_test.rb`

**Interfaces:**
- Consumes: `Account.discord_summary_enabled`, `DiscordDailySummaryMessage.new(account, date:).to_h`, `Provider::Discord.from_env`, `Provider::Discord#create_message(payload, channel_id:)`
- Produces: `DiscordDailySummaryJob#perform` (no args), queue `:scheduled`

**Behavior:**
- If `Provider::Discord.from_env` is nil, return.
- `Account.discord_summary_enabled.includes(:family).find_each`: for each account, compute `date = Time.current.in_time_zone(account.family.timezone.presence || Time.zone).to_date`, then `discord.create_message(DiscordDailySummaryMessage.new(account, date: date).to_h, channel_id: account.discord_summary_channel_id)`.
- Rescue `StandardError` per account: `Rails.logger.error("Discord daily summary failed for account #{account.id}: #{e.message}")`, then continue.

Add this to `config/schedule.yml`:

```yaml
discord_daily_summary:
  cron: "0 23 * * * Asia/Ho_Chi_Minh"
  class: "DiscordDailySummaryJob"
  queue: "scheduled"
  description: "Posts the daily money summary to Discord for opted-in accounts"
```

- [ ] **Step 1: Write the failing tests** (wrapping in `ClimateControl.modify(DISCORD_BOT_TOKEN: "t", DISCORD_PUBLIC_KEY: "ab", DISCORD_CHANNEL_ID: "1")`, as `discord_notify_transaction_job_test.rb` does)
  - `"no-op when discord is not configured"`: env vars nil, so `Provider::Discord.any_instance.expects(:create_message).never`.
  - `"posts only for enabled accounts with their channel"`: enable `accounts(:depository)` with channel `"555"`, and leave the others disabled. Expect `create_message` exactly once, with `(DiscordDailySummaryMessage.new(accounts(:depository), date: Date.current).to_h, channel_id: "555")`.
  - `"blank channel passes through for default fallback"`: channel `""` means `create_message` is called with `channel_id: ""` (Task 1's provider test covers the fallback).
  - `"continues after one account fails"`: enable `depository` and `credit_card`. Stub `create_message` to raise `Provider::Discord::Error.new("boom")` on the first call and return `{}` on the second (`.raises(...).then.returns({})`). Assert it is called twice and that `perform_now` does not raise.
  - `"uses family timezone for today, falls back when nil"`: `travel_to Time.utc(2026, 12, 12, 18, 0)`, then `families(:dylan_family).update!(timezone: "Asia/Ho_Chi_Minh")`. Expect `DiscordDailySummaryMessage.expects(:new).with(accounts(:depository), date: Date.new(2026, 12, 13)).returns(stub(to_h: {}))`. Then set the timezone to nil and expect `date: Date.new(2026, 12, 12)` (assuming the test `Time.zone` is UTC; check `config.time_zone`).
  - `"schedule entry exists"`: `YAML.load_file(Rails.root.join("config/schedule.yml"))["discord_daily_summary"]` has `"class" => "DiscordDailySummaryJob"` and `"cron" => "0 23 * * * Asia/Ho_Chi_Minh"`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `bin/rails test test/jobs/discord_daily_summary_job_test.rb`
Expected: FAIL (uninitialized constant DiscordDailySummaryJob)

- [ ] **Step 3: Implement the job and the schedule entry** as described above.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `bin/rails test test/jobs/discord_daily_summary_job_test.rb`
Expected: PASS

- [ ] **Step 5: Run the full pre-PR checks**

Run: `bin/rails test`, `bin/rubocop -f github -a`, `bundle exec erb_lint ./app/**/*.erb -a`, `bin/brakeman --no-pager`
Expected: all pass, with no new offenses.

- [ ] **Step 6: Commit**

```bash
git add app/jobs/discord_daily_summary_job.rb config/schedule.yml test/jobs/discord_daily_summary_job_test.rb
git commit -m "Add nightly Discord daily summary job"
```

---

### Task 4: Manual send (added mid-execution at the user's request)

**Files:**
- Modify: `app/jobs/discord_daily_summary_job.rb` (`perform(account = nil)`)
- Modify: `config/routes.rb` (accounts member `post :discord_summary`)
- Modify: `app/controllers/accounts_controller.rb` (action + `set_account`)
- Modify: `app/views/accounts/show/_menu.html.erb`
- Test: `test/jobs/discord_daily_summary_job_test.rb`, `test/controllers/accounts_controller_test.rb`

**Interfaces:**
- Consumes: Task 3's job.
- Produces: `DiscordDailySummaryJob#perform(account = nil)`. With an account, it sends only that account's summary, regardless of `discord_summary_enabled`. `discord_summary_account_path(account)`.

- [ ] **Step 1: Failing tests**
  - Job `"sends for given account even when not enabled"`: `accounts(:depository)` is disabled with channel `"555"`, so `create_message` is called once with `channel_id: "555"`, via `perform_now(accounts(:depository))`.
  - Controller `"discord_summary enqueues job and redirects"`: `assert_enqueued_with(job: DiscordDailySummaryJob, args: [ @account ])` around `post discord_summary_account_path(@account)`, then `assert_redirected_to account_path(@account)`.
- [ ] **Step 2: Run them and watch them fail** (wrong number of arguments / no route).
- [ ] **Step 3: Implement.** The menu item is `variant: "button"`, with text `"Send Discord summary"`, icon `"send"`, `href: discord_summary_account_path(account)` and `method: :post`, rendered only `if Provider::Discord.from_env`.
- [ ] **Step 4: Run them and confirm they pass**, along with the full pre-PR checks.
- [ ] **Step 5: Commit** with "Allow sending Discord summary manually".
