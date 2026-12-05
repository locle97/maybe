# Discord "Save as rule" — Design (short)

## Intent

When the user categorizes a SePay transfer in Discord, they should be able to turn that choice into a Maybe Rule in one or two clicks, so the next transfer from the same merchant is categorized automatically and never shows up as "❓ Uncategorized". The rule is a normal Maybe rule, visible and editable at Settings → Rules.

Builds on `2026-12-05-sepay-webhook-discord-design.md`.

## Goals / non-goals

- Goal: from a categorized Discord message, create "name contains `<keyword>` → set category `<category>`" with a guessed keyword the user can correct.
- Non-goal: editing or deleting rules from Discord (use the Rules page).
- Non-goal: amount conditions, tags, multiple conditions.
- Anti-goal: rules that match far too much (e.g. keyword `chuyen`): the guess skips filler words, and the user always confirms the keyword.

## Approaches

1. **Discord button + modal — chosen.** Same mechanics as the existing "Add note" button. One click plus confirm, no browser trip, no schema change. Limitation: Discord modals only hold text fields, so the category is the one currently on the message.
2. Link to a prefilled Maybe rule editor. Full editor, but leaves Discord and needs a form each time.
3. `/rule <keyword> <category>` slash command. No guess, no link to the transaction, so doesn't fit "guess then edit".

## Design

**Button.** `DiscordTransactionMessage` adds a **Save as rule** button (`custom_id: "rule:<transaction_id>"`) to the buttons row when the transaction has a category and the state isn't `:skipped`.

**Modal.** `DiscordInteraction` handles `rule:<id>` by opening a modal (`custom_id: "rule_modal:<id>"`, title "Save as rule") with one short text input `keyword`, `required`, `max_length: 50`, `value` pre-filled with the guess. The modal's label shows the target category (e.g. "Keyword → Market").

**Keyword guess** (a method on Transaction or a small PORO, builder's call). Source: `entry.notes` (the original SePay memo; `entry.name` may have been replaced by "Add note"), falling back to `entry.name`. Split on whitespace and punctuation, drop tokens that are purely digits or are in a filler list (`chuyen`, `tien`, `thanh`, `toan`, `ck`, `ct`, `tt`, `nhan`, `tu`, `den`, `gd`, `ft`, plus diacritic forms — builder may extend), take the first remaining token. If none, pre-fill empty (the user must type one).

**Submit.** `rule_modal:<id>`:
- Strip the keyword; blank → ephemeral "Keyword is required".
- Transaction has no category any more → ephemeral "Choose a category first".
- A family rule already has a `transaction_name` / `like` condition with the same value (case-insensitive) → ephemeral "A rule for `<kw>` already exists" — nothing created.
- Otherwise create on the transaction's family: `resource_type: "transaction"`, `active: true`, `name: "<kw> → <category>"`, one condition `transaction_name like <kw>`, one action `set_transaction_category <category_id>`. Respond ephemeral "📌 Rule saved: name contains `<kw>` → <category>".
- The original message is left as is (ephemeral reply, not an update).

**Not applied to past transactions.** The rule is not run on existing transactions at creation. (Note: `Family::Syncer` runs all rules on each family sync, so it will reach older unlocked transactions eventually — existing behaviour, accepted.)

**Validation / errors.** Rule creation failure → ephemeral error message, logged, no 500 to Discord. Keep the handler synchronous and fast (Discord's 3 s limit).

## Tests (Minitest + fixtures)

- Keyword guess: `"Thanh toan BHX 12345"` → `BHX`; `"QAHZUY6890 chuyen tien"` → `QAHZUY6890`; all filler/digits → blank; prefers `notes` over `name`.
- Message: button present only with a category and not skipped.
- `rule:<id>` opens modal pre-filled with the guess.
- Modal submit creates one active rule with the right condition/action; duplicate keyword creates nothing; blank keyword creates nothing.

## Left to the builder

Exact filler list, where the guess method lives, exact message wording.
