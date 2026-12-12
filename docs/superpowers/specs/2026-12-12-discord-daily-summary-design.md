# Discord daily summary — design (short)

## Intent
Replace the n8n "Summary money" workflow with a job built into Maybe. Any account can opt in to a nightly summary posted to Discord. This removes the dependency on n8n, the hardcoded account ID and the API key stored in the workflow.

## Goals
- One nightly job at a fixed time (23:00 Asia/Ho_Chi_Minh) that sends one summary for each opted-in account.
- Per-account settings: on/off, plus an optional Discord channel ID.
- The message matches today's n8n output (Vietnamese, VND formatting).

## Non-goals
- No per-account send time (option 1 was rejected in favor of a fixed time).
- No interactive buttons on the summary message.
- No weekly or monthly summaries.

## Approaches
1. A job every 15 minutes that sends to accounts that are due (allows a per-account time). Not picked: more moving parts than needed.
2. **Picked:** a fixed daily cron entry in `config/schedule.yml` that loops over the enabled accounts. Simplest, and matches how n8n works today.
3. One sidekiq-cron entry per account, created at runtime. Rejected: the schedules live in Redis and drift out of sync with the database.

## Design
- **Migration** (written, not run): add `accounts.discord_summary_enabled` (boolean, null: false, default: false) and `accounts.discord_summary_channel_id` (string, nullable).
- **Account:** add the scope `Account.discord_summary_enabled` (enabled and visible/active accounts only).
- **`Provider::Discord#create_message(payload, channel_id: nil)`:** when given, `channel_id` overrides the channel from the environment. Existing callers are unchanged.
- **`DiscordDailySummaryMessage.new(account, date:)`:** a PORO with a `to_h` method, alongside `DiscordTransactionMessage`. Content:
  ```
  📊 Tổng kết ngày dd/MM/yyyy — <account name>
  💰 Số dư còn lại (tháng): <family income − spending>
  📈 Thu nhập tháng: <budget actual_income>
  📉 Chi tiêu tháng: <budget actual_spending>
  🔴 Tổng chi hôm nay: <this account's expenses today>
  🟢 Tổng thu hôm nay: <this account's income today>

  📂 Giao dịch hôm nay (N):
  - <name> (<category or Uncategorized>): <amount>
  (or "  Không có giao dịch nào")
  ```
  The monthly lines come from `Budget.find_or_bootstrap(family, start_date: date.beginning_of_month)` and cover the whole family. The "today" lines cover only this account's non-excluded transactions on `date`. Amounts are formatted like `DiscordTransactionMessage` (VND uses dot separators; any other currency uses `Money#format`). Messages are cut off to stay under Discord's 2000-character limit, ending with "…và N giao dịch khác" ("…and N more transactions").
- **`DiscordDailySummaryJob`:** returns early if `Provider::Discord.from_env` is nil. For each enabled account, it computes `date` as today in the family's timezone, then sends the message to the account's channel or the default one. A failure on one account is logged and does not stop the others.
- **Schedule:** `config/schedule.yml` entry `discord_daily_summary`, cron `"0 23 * * * Asia/Ho_Chi_Minh"`, queue `scheduled`.
- **UI:** a "Discord summary" section on the shared account edit form (`accounts/_form.html.erb`), with a checkbox and a channel ID text field. Both attributes are permitted in `AccountableResource#account_params`.
- **Manual send (added 2026-12-12 at the user's request):** a "Send Discord summary" item in the account menu (`accounts/show/_menu.html.erb`), shown only when Discord is configured, posts to `POST /accounts/:id/discord_summary` (`AccountsController#discord_summary`). That enqueues `DiscordDailySummaryJob.perform_later(account)` and redirects back with the notice "Discord summary queued". A manual send ignores the nightly toggle and uses the same channel fallback.
- **Tests:** test the message content (budget lines, today's lines, the empty day, the cutoff) and the job (only enabled accounts, channel override, one failure doesn't block the others, a no-op without env config).

## Calls I made (correct if wrong)
- The send time is set once in `schedule.yml` (23:00 Vietnam time), not in the UI.
- Quiet days still send a message.
- A blank channel falls back to `DISCORD_CHANNEL_ID`.
- Today's income is shown alongside today's expenses.

## Left to the builder
- Exact form markup, using the existing design-system tokens.
- Query details for today's transactions.
