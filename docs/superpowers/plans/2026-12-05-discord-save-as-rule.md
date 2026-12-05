# Discord "Save as rule" Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user turn a Discord categorization into a Maybe Rule ("name contains `<keyword>` → set category") via a button and a pre-filled modal.

**Architecture:** Two new `Transaction` methods hold the domain logic (keyword guess, rule creation). `DiscordTransactionMessage` adds a button; `DiscordInteraction` opens the modal and handles its submit, replying ephemerally. No migration.

**Tech Stack:** Rails, Minitest + fixtures, Discord interactions (component type 3, modal type 9/5).

**Spec:** `docs/superpowers/specs/2026-12-05-discord-save-as-rule-design.md`

## Global Constraints

- No new gems, no migration.
- Created rule: `resource_type: "transaction"`, `active: true`, `name: "<keyword> → <category name>"`, one condition `condition_type: "transaction_name"`, `operator: "like"`, `value: <keyword>`; one action `action_type: "set_transaction_category"`, `value: <category id>`.
- Rule is not applied to existing transactions at creation.
- Custom ids: button `rule:<transaction_id>`, modal `rule_modal:<transaction_id>`, text input `keyword`.
- All replies to the modal submit are ephemeral (`{ type: 4, data: { content:, flags: 64 } }`); the original message is not updated.
- Copy (exact): `"Keyword is required"`, `"Choose a category first"`, ``"A rule for `<kw>` already exists"``, ``"📌 Rule saved: name contains `<kw>` → <category>"``, `"Could not save rule"`.
- Handler is synchronous; never raise to the controller.

## Review Focus

- Keyword differing only in case from an existing rule (fixture `starbucks` vs `Starbucks`) → treated as duplicate. Test in Task 2.
- Memo with Vietnamese diacritics (`Chuyển tiền BHX`) → filler words still skipped. Test in Task 1.
- Entry renamed via "Add note" → guess still comes from `entry.notes` (original memo). Test in Task 1.
- Category removed between button click and submit (transaction category nil) → "Choose a category first", no rule. Test in Task 3.
- Long category name → modal input label stays ≤ 45 chars (Discord limit), otherwise Discord rejects the modal. Test in Task 3.

---

### Task 1: `Transaction#suggested_rule_keyword`

**Files:**
- Modify: `app/models/transaction.rb`
- Test: `test/models/transaction_test.rb`

**Interfaces:**
- Produces: `Transaction#suggested_rule_keyword -> String` (`""` when nothing usable).

- [ ] **Step 1: Write the failing tests** (use the file's existing `@account` / `create_transaction`; pass `notes:` to set the memo)

```ruby
test "suggested_rule_keyword skips filler and digits" do
  t = create_transaction(account: @account, name: "x", notes: "Thanh toan BHX 12345").transaction
  assert_equal "BHX", t.suggested_rule_keyword
end

test "suggested_rule_keyword keeps first meaningful token" do
  t = create_transaction(account: @account, name: "x", notes: "QAHZUY6890 chuyen tien").transaction
  assert_equal "QAHZUY6890", t.suggested_rule_keyword
end

test "suggested_rule_keyword handles diacritics" do
  t = create_transaction(account: @account, name: "x", notes: "Chuyển tiền đến GRAB-123").transaction
  assert_equal "GRAB", t.suggested_rule_keyword
end

test "suggested_rule_keyword falls back to name and returns blank when nothing usable" do
  assert_equal "KFM", create_transaction(account: @account, name: "CK KFM", notes: nil).transaction.suggested_rule_keyword
  assert_equal "", create_transaction(account: @account, name: "chuyen tien 999", notes: nil).transaction.suggested_rule_keyword
end
```

- [ ] **Step 2: Run** `bin/rails test test/models/transaction_test.rb` — Expected: 4 new failures (`NoMethodError`).

- [ ] **Step 3: Implement** in `app/models/transaction.rb`:
  - `RULE_KEYWORD_FILLER = %w[chuyen tien thanh toan ck ct tt nhan tu den gd ft qua cho mbvcb ibft].freeze`
  - Source: `entry.notes.presence || entry.name`. Split on `/[^[:alnum:]]+/`. Take the first token that is not all digits and whose `ActiveSupport::Inflector.transliterate(token).downcase` is not in the filler list. Return the token as written (original case/diacritics), or `""`.

- [ ] **Step 4: Run** the same command — Expected: PASS.

- [ ] **Step 5: Commit** (include the spec and this plan in this first commit)

```bash
git add app/models/transaction.rb test/models/transaction_test.rb docs/superpowers/specs/2026-12-05-discord-save-as-rule-design.md docs/superpowers/plans/2026-12-05-discord-save-as-rule.md
git commit -m "Add suggested rule keyword for transactions"
```

### Task 2: `Transaction#create_category_rule!`

**Files:**
- Modify: `app/models/transaction.rb`
- Test: `test/models/transaction_test.rb`

**Interfaces:**
- Produces:
  - `Transaction::RuleExistsError < StandardError`
  - `Transaction#create_category_rule!(keyword) -> Rule` — strips `keyword`; raises `ArgumentError` if blank or `category` is nil; raises `RuleExistsError` if any rule of the family has a top-level condition `transaction_name` / `like` whose value equals the keyword case-insensitively; otherwise creates the rule per Global Constraints (nested `conditions_attributes` / `actions_attributes`). Does not call `rule.apply`.

- [ ] **Step 1: Write the failing tests**

```ruby
test "create_category_rule! creates an active name rule" do
  t = create_transaction(account: @account, name: "BHX 1", category: @category_a).transaction
  rule = assert_difference("@family.rules.count", 1) { t.create_category_rule!(" BHX ") }

  assert rule.active?
  assert_equal "BHX → Category A", rule.name
  c = rule.conditions.sole
  assert_equal [ "transaction_name", "like", "BHX" ], [ c.condition_type, c.operator, c.value ]
  a = rule.actions.sole
  assert_equal [ "set_transaction_category", @category_a.id ], [ a.action_type, a.value ]
end

test "create_category_rule! rejects case-insensitive duplicate" do
  family = families(:dylan_family) # fixture rule: transaction_name like "starbucks"
  account = family.accounts.create!(name: "D", balance: 0, currency: "USD", accountable: Depository.new)
  t = create_transaction(account: account, name: "x", category: categories(:food_and_drink)).transaction

  assert_no_difference("Rule.count") do
    assert_raises(Transaction::RuleExistsError) { t.create_category_rule!("Starbucks") }
  end
end

test "create_category_rule! does not touch existing transactions" do
  other = create_transaction(account: @account, name: "BHX old").transaction
  t = create_transaction(account: @account, name: "BHX 1", category: @category_a).transaction
  t.create_category_rule!("BHX")
  assert_nil other.reload.category
end

test "create_category_rule! requires keyword and category" do
  t = create_transaction(account: @account, name: "BHX 1").transaction
  assert_raises(ArgumentError) { t.create_category_rule!("BHX") }
  t.update!(category: @category_a)
  assert_raises(ArgumentError) { t.create_category_rule!("  ") }
end
```

- [ ] **Step 2: Run** `bin/rails test test/models/transaction_test.rb` — Expected: 4 new failures.
- [ ] **Step 3: Implement** as specified in Interfaces. Duplicate check: `Rule::Condition.joins(:rule).where(rules: { family_id: family.id }, condition_type: "transaction_name", operator: "like").where("LOWER(rule_conditions.value) = ?", keyword.downcase).exists?`. Use `entry.account.family`.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** `git commit -am "Add Transaction#create_category_rule!"`

### Task 3: Discord button, modal and submit

**Files:**
- Modify: `app/models/discord_transaction_message.rb`, `app/models/discord_interaction.rb`
- Test: `test/models/discord_transaction_message_test.rb`, `test/models/discord_interaction_test.rb`

**Interfaces:**
- Consumes: `Transaction#suggested_rule_keyword`, `Transaction#create_category_rule!(keyword)`, `Transaction::RuleExistsError` (Tasks 1–2).

- [ ] **Step 1: Write the failing message tests** (`discord_transaction_message_test.rb`)

```ruby
test "save as rule button only when categorized" do
  t = build(category: categories(:food_and_drink))
  ids = DiscordTransactionMessage.new(t).to_h[:components][1][:components].map { |b| b[:custom_id] }
  assert_equal [ "note:#{t.id}", "rule:#{t.id}", "skip:#{t.id}" ], ids
end
```
Existing test "pending message without category" must still assert `[note, skip]` (no rule button).

- [ ] **Step 2: Write the failing interaction tests** (`discord_interaction_test.rb`; helper below)

```ruby
def submit_rule(keyword)
  interaction({ "type" => 5, "data" => { "custom_id" => "rule_modal:#{@transaction.id}",
    "components" => [ { "components" => [ { "custom_id" => "keyword", "value" => keyword } ] } ] } })
end

test "rule button opens modal prefilled with guess" do
  @transaction.update!(category: categories(:food_and_drink))
  response = interaction({ "type" => 3, "data" => { "custom_id" => "rule:#{@transaction.id}" } })
  input = response[:data][:components][0][:components][0]

  assert_equal 9, response[:type]
  assert_equal "rule_modal:#{@transaction.id}", response[:data][:custom_id]
  assert_equal "BHX", input[:value]
  assert_equal "keyword", input[:custom_id]
  assert_equal "Keyword → Food & Drink", input[:label]
end

test "modal label is capped at 45 chars" do
  long = @family.categories.create!(name: "A" * 60, color: "#000000", lucide_icon: "shapes")
  @transaction.update!(category: long)
  response = interaction({ "type" => 3, "data" => { "custom_id" => "rule:#{@transaction.id}" } })
  assert_operator response[:data][:components][0][:components][0][:label].length, :<=, 45
end

test "rule modal submit creates rule" do
  @transaction.update!(category: categories(:food_and_drink))
  response = assert_difference("@family.rules.count", 1) { submit_rule("BHX") }
  assert_equal({ type: 4, data: { content: "📌 Rule saved: name contains `BHX` → Food & Drink", flags: 64 } }, response)
end

test "rule modal submit refuses duplicate, blank and missing category" do
  @transaction.update!(category: categories(:food_and_drink))
  assert_no_difference("Rule.count") do
    assert_equal "A rule for `Starbucks` already exists", submit_rule("Starbucks")[:data][:content]
    assert_equal "Keyword is required", submit_rule("  ")[:data][:content]
    @transaction.update!(category: nil)
    assert_equal "Choose a category first", submit_rule("BHX")[:data][:content]
  end
end
```
(The transaction is created with name `"BHX 1234"` and no notes, so the guess falls back to the name → `BHX`.)

- [ ] **Step 3: Run** `bin/rails test test/models/discord_transaction_message_test.rb test/models/discord_interaction_test.rb` — Expected: new tests fail.

- [ ] **Step 4: Implement**
  - `DiscordTransactionMessage#components`: insert `{ type: 2, style: 1, label: "Save as rule", custom_id: "rule:#{transaction.id}" }` between Add note and Skip when `transaction.category` is present.
  - `DiscordInteraction#handle_component`: allow `rule`; `handle_rule(transaction)` returns `"Choose a category first"` ephemeral if no category, else a type 9 modal: `custom_id: "rule_modal:<id>"`, `title: "Save as rule"`, one text input `{ type: 4, custom_id: "keyword", label: "Keyword → #{category.name}".truncate(45), style: 1, required: true, max_length: 50, value: transaction.suggested_rule_keyword.presence }.compact`.
  - `handle_modal`: dispatch on action (`note_modal` → existing code moved to `handle_note_modal`, `rule_modal` → `handle_rule_modal`). In `handle_rule_modal`: read the keyword the same way as the note value; check blank → `"Keyword is required"`, no category → `"Choose a category first"`; call `create_category_rule!`; rescue `Transaction::RuleExistsError` → duplicate copy; rescue `ActiveRecord::RecordInvalid` → log with `Rails.logger.error` + `Sentry.capture_exception`, reply `"Could not save rule"`. Success → saved copy using the stripped keyword and category name.

- [ ] **Step 5: Run** the same command — Expected: PASS. Then `bin/rails test`, `bin/rubocop -f github -a`, `bin/brakeman --no-pager` — all clean.

- [ ] **Step 6: Commit** `git commit -am "Add Save as rule button to Discord transaction messages"`
