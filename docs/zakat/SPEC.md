# Zakat feature: shared implementation spec

Status: **approved for implementation.** This is the source of truth for everything that is the same for every madhhab: goals, categories, data model, engine, page, tests and general rules.

**Madhhab rulings live in their own files** under [`madhhabs/`](madhhabs/):
- [`madhhabs/shafii.md`](madhhabs/shafii.md): Shafi'i (v1, built).
- [`madhhabs/hanbali.md`](madhhabs/hanbali.md): Hanbali (built; lists what differs from Shafi'i).
- Hanafi: coming later as `madhhabs/hanafi.md`.

Always read this file first, then **only** the madhhab file you are working on. Section numbers are kept stable: §2 and §4 (rulings) are in each madhhab file under the same numbers, so code comments like "spec §4.7" still point to the right place.

Language: the whole feature is **English only** (UI, locale strings, docs, code). Islamic terms are transliterated (Zakat, Nisab, Hawl) with a short English meaning on first use.

If anything in this spec is unclear, ASK. Don't guess. List your questions before planning.

Each madhhab is a rule class `Zakat::Madhhab::<Name>` (§8). Adding one must not change the calculator, except for new engine options the madhhab file asks for (each with a default that keeps the current behavior).

---

## 1. Goals (from the hackathon brief)

1. Show each user their **expected zakat**, computed from their records in Sure.
2. **Explain every number**: the amount, the rule applied, and the source.
3. **Stay correct after add, edit, delete or import** of records, including backdated ones.
4. (Optional, planned) a **monthly breakdown**.

**Deliverables:** code, migrations, Minitest tests, and `docs/zakat.md` (rules, sources, assumptions, limits), all on a feature branch of the public fork.

---

## 2. Core rules (constants)

**Per madhhab.** See §2 of the madhhab file: rate, hawl, gold and silver nisab, cash nisab basis, nisab check during the hawl, debts, new money, jewelry, combining, early payment.

---

## 3. Zakat categories

Every account maps to **at most one** category, or to "exempt". The madhhab decides the mapping (§4) and the nisab check for each category (§8).

| Key | Includes (typical) | Nisab unit |
|---|---|---|
| `cash` | Depository accounts, `cash_management`, crypto, withdrawable retirement accounts, receivables from solvent debtors | money (gold or silver basis) |
| `gold` | `gold_savings`, `hoarded_jewelry` | **grams of pure gold** |
| `silver` | `silver_savings` | **grams of pure silver** |
| `trade` | brokerage held for trading, property or vehicle bought with trade intent, `inventory` | money |
| `shares` | brokerage held long-term | money |

---

## 4. Account rulings

**Per madhhab.** See §4.1–§4.8 of the madhhab file. The shared parts are below.

Legend used in the madhhab files: ✅ zakatable · ❌ exempt · ⚙️ depends on a user setting · ➖ liability.

### 4.6 Trade-intent settings (property and vehicle)
Settings: `acquisition_method` (`purchase` | `inheritance` | `gift`), `intent` (`trade` | `personal`), `intent_changed_on` (date), `new_intent`. What each combination means is in the madhhab file.

### 4.7 OtherAsset: new subtypes
Add `SUBTYPES` to `app/models/other_asset.rb`. No migration is needed, because `accounts.subtype` already exists.

| Subtype | Extra settings |
|---|---|
| `gold_savings` | `weight_grams`, `karat` (24/22/21/18) |
| `silver_savings` | `weight_grams`, `purity` (per mille, default 999) |
| `worn_jewelry` | – |
| `hoarded_jewelry` | `weight_grams`, `karat` |
| `collectibles` | – |
| `receivable` | `debtor_status` (`solvent` default, `insolvent`) |
| `inventory` | – |
| none (legacy) | `zakatable_percent` |

The ruling for each subtype is in the madhhab file §4.7.

**Weight-based value.**
- Pure gold grams = `weight_grams × karat / 24`.
- Pure silver grams = `weight_grams × purity / 1000`.
- The nisab is checked on pure grams.
- Zakat = rate × pure grams × price per gram (24k gold or pure silver) **on the calculation day**.
- If weight is missing, fall back to the account balance (money value) and show "add weight for accurate nisab".
- If the weight is entered but that metal has no price, the value is unknown: the balance is never used. When the account held a positive balance on any day in the window, the category (Hanbali: the combined assessment) is "price needed", the price alert names the metal, and the account row says the price is needed rather than an exchange rate. A weighed account with no positive balance in the window needs no price. Hanbali still walks the pool when the cash nisab and the nisab parts are known: hawls completed before the metal's first held day stay as the known part (`known_due`), as for a rate gap (DECISIONS.md T35).

### 4.9 Technical cases
- A negative asset balance counts as 0, with a warning on that line.
- Foreign currency: use `Zakat::CurrencyConverter` for the stored direct rate to the family currency on the valuation date or the latest valid prior date. Batch load one series per pair including a pre-window seed. Never fall forward or fetch during rendering.
- Status `disabled`, `pending_deletion` or `draft`: excluded.
- `exclude_from_reports`: **included**. Zakat is a religious duty, not a report, and the user can mark the account exempt.
- Account scope: `Current.user.finance_accounts` only.

---

## 5. User inputs

**Profile** (one per user):
- `madhhab` (`shafii` or `hanbali` today; one value per class in `Zakat::Madhhab::REGISTRY`)
- `nisab_basis` (`gold` | `silver`; a madhhab may add a value, for example Hanbali `lowest`). The default comes from the madhhab.
- `gold_price_per_gram`, `silver_price_per_gram`, `price_currency` (default: the family currency)
- `hawl_start_date` (optional; cannot be after today, since a future start would skip every day)

The user selects manual or automatic mode in their preferences. [Current metal prices](../zakat.md#current-metal-prices) describes the shared Metals.Dev snapshot and fallback. The selected prices apply to the entire window, so refreshes can change previous results. Missing required prices leave dependent calculations incomplete and prompt for manual input.

**Per account** (all optional; defaults come from the madhhab's §4): `intent`, `acquisition_method`, `intent_changed_on`, `new_intent`, `withdrawable`, `zakatable_percent`, `company_zakatable_percent`, `debtor_status`, `weight_grams`, `karat`, `purity`.

---

## 6. Calculation algorithm

**Inputs:**
- daily balances from `balances` (`end_balance`, `currency`, `date`, `net_market_flows`);
- settings;
- the madhhab object (§8);
- today = `Date.current`.

The calculation is **compute-on-read**. Never store zakat results.

### 6.1 Daily series per category
For each zakatable account `a` and each day `d` in the window:
- `v(a,d) = max(end_balance(a,d), 0) × fx(a.currency → family, d) × pct(a, d)`
- `pct(a, d)` comes from `percent_for(account, setting, date)`. It is 0 on days the account is not zakatable (for example before or after an intent change, §4.6).
- A day with no balance row carries the previous row forward. A day before the first row counts as 0.
- Gold and silver use **pure grams**, constant over the days the account has a positive balance.

`W(c, d) = Σ v(a, d)` over the accounts in category `c`.

**Window:** from `today − 3 Hijri years` (about 1,063 days) to `today`. Load balances in **one query** for all accounts in the window, and cache FX rates per (currency, date). Avoid N+1.

### 6.2 Nisab
- Money categories (`cash`, `trade`, `shares`): `N = gold_nisab_grams × gold_price_per_gram`, or `silver_nisab_grams × silver_price_per_gram` when the basis is silver. N is constant across the window (documented limit).
- `gold` and `silver`: the madhhab's nisab in pure grams.
- The gram values and the default basis come from the madhhab file §2.
- **Shared nisab between categories.** A madhhab can join money categories for the nisab check only, with `nisab_partners(category)`. The value compared with the nisab is then the category's own value plus its partners' values that day; the category's hawl, lots and amounts stay its own, and each keeps its own `nisab_rule` timing. A category that meets the nisab alone ignores its partners, so an unknown partner value never blocks it. When it needs a partner whose value is unknown, the check is unavailable (never zero) and the FX warning names the partner's currency. A category that holds nothing has no hawl and no hawl start, even while its partners meet the nisab; its hawl starts the day money arrives. The calculator passes the joint values to `Zakat::HawlTracker` as `nisab_values` (used by both `:every_day` and `:end_of_hawl`). Shafi'i joins `cash` and `trade` (`madhhabs/shafii.md` §3.1).

### 6.3 Hawl start
Depends on `nisab_rule(category)`:
- `:every_day`: the hawl starts the day after the **last day in the window with `W < N`**. If no day is below, use the start of the window or the user's `hawl_start_date`, whichever is later.
  - If the user's `hawl_start_date` is set and no break followed it, use it.
  - If the wealth is at or above nisab on the first window day and `hawl_start_date` is **earlier than the window**, that lot is anchored to `hawl_start_date`: its due date is the first Hijri anniversary of the anchor strictly after the window start, and its start is the anniversary before that. The anniversaries then stay fixed as the window moves (Z02). A break inside the window still ends the hawl, and the new hawl starts on its real restart date.
  - If the wealth is there on the first window day and no older `hawl_start_date` is set, the window start is used and the category is marked `start_unknown`. The page says the dates are estimates and asks for the hawl start date.
  - If a break followed it, emit the alert: "hawl broke on X; new start Y".
- `:end_of_hawl`: the first day `W > 0` after the last day with `W = 0`. No mid-year break. Stock already held on the first window day is marked `start_unknown`; `hawl_start_date` does not apply to trade, so its dates stay estimates.
- Due date = Hijri anniversary of the hawl start (§6.7). For continuous eligibility, each anniversary closes one year and starts the next on that same date. Compute anniversary N by shifting the original start by N Hijri years. Each independent lot has its own anchor. A genuine interruption clears it.
- The tabular calendar clips a missing day to month end for that year only. For example, 30 Dhu al-Hijjah 1442 renews on day 29 in 1443 and 1444, then day 30 in 1445. This is a technical calendar convention. No universal religious ruling is implied.

### 6.4 Lots (new money gets its own hawl), when `lots?` is true
For categories with `nisab_rule == :every_day`, walk the days from the hawl start to today:
1. Day 0: one lot = `W(hawl_start)`.
2. For each day, split the change into **flow** and **market**:
   - per-account flow, native currency: `f(a,d) = end_balance(d) − end_balance(d−1) − net_market_flows(d)`
   - converted: `F(c,d) = Σ f(a,d) × fx(d) × pct`
   - market: `M(c,d) = W(c,d) − W(c,d−1) − F(c,d)`. M covers FX moves, price moves and manual valuations.

   Transfers between accounts in the same category cancel out.
3. `F > 0` → a new lot (date d, amount F).
   `F < 0` → reduce the **newest lots first** (LIFO). This is a documented assumption: it protects the hawl of older money.
4. `M ≠ 0` → spread across the open lots in proportion to their size.
5. A hawl break resets everything (§6.3).

For `gold` and `silver`, the same lot walk applies (DECISIONS.md T16), on the money value of the metal (pure grams × price per gram, or the balance when no weight is entered). The nisab check still uses pure grams:
- an account whose value turns positive brings new metal: a new lot for its whole value;
- an account that empties takes its last value from the **newest lots first**;
- any other change (price, FX) is a market move, spread across the open lots by size.

With `pooled_lots?` (Hanbali) all zakatable money is one walk, and its flows are the accounts' balance flows, so exchanging one kind of money for another keeps its hawl. The balance of weighed gold or silver is only a book value, so its flow follows its weighed value (DECISIONS.md H11, H12). On the day such an account goes from zero to positive:
- if cash, trade and shares have **no net outflow** that day, the metal came from outside: its flow is its weighed value, a new lot with its own hawl;
- if another gold or silver account empties that day, the flow is also its weighed value: the emptied account leaves at its own weighed value, so an exchange of equal value is the same wealth;
- otherwise, with a net outflow, the metal is read as bought with that money: the book flow is kept, and the difference from its weighed value is a market move on the lots that paid for it.

On the day it goes from positive to zero, its flow is minus the previous day's weighed value. On every other day its flow is zero: the weight did not change, and a balance edit is not money. If an amount needed for this choice is unknown, the day's flow is unknown and the result is unavailable. **Known limit:** metal from outside that arrives on the same day as an unrelated net cash outflow is read as a purchase, so when its balance differs from its weighed value the difference goes to the older lots.

### 6.5 Amounts
- **A completed hawl stays owed.** When a lot (or an `:end_of_hawl` category) reaches its due date and is at or above nisab, zakat is fixed at `rate × value on the due date`. It stays owed even if the money is spent or the hawl breaks later. The lot then starts its next year. Each completed year is owed separately.
- **Due now** = Σ over all completed years in the window.
- **A gap** (a missing rate or price on a day the walk needs it) makes the category's total unavailable. The years it completed strictly before the gap do not depend on it, so they stay owed and are shown as its known part (`known_due`), never as the total (DECISIONS.md T34).
- **Upcoming:** each open lot with its due date and an estimate (`rate × current value`).
- **Early payment estimate** (shown as "Thinking of paying early?"; earlier drafts called it "Pay everything now") = `rate × W(today)` for every category with `W(today) ≥ N`. It is optional and never added to the remaining amount.
- **Below nisab:** "No zakat on {category}: {N − W} short of nisab."
- **Debts:** if `deduct_debts?` is false, liabilities are listed and marked "not deducted ({madhhab})". If true, the madhhab file says how they are deducted.

### 6.6 Paid zakat
- Resolve the family default by `categories.zakat_role = primary`. Initialize it during category bootstrap or a successful settings save. Page reads do not create categories.
- Paid = Σ of settled, non-excluded transactions in the family’s primary, legacy and unresolved Zakat categories, from `finance_accounts`, dated from the start of the earliest hawl still owed or running to today, converted to the family currency on their dates.
- **Remaining** = max(due now − paid, 0). Overpayment is shown as "advance credit".

### 6.7 Hijri dates
`Zakat::HijriDate` implements the **tabular (arithmetic) Islamic calendar**:
- civil epoch, 16 July 622 Julian;
- 30-year cycle with leap years 2, 5, 7, 10, 13, 16, 18, 21, 24, 26 and 29;
- round trip Gregorian ↔ Hijri.

No new gem. It may differ by ±1 day from moon sighting, which is a documented limit.

### 6.8 Output (value objects)
- `Zakat::Result`:
  - totals: due, paid, remaining, early-payment;
  - `categories` (each with nisab, W today, hawl start, due date in Gregorian and Hijri, lots, status, and `known_due` when it is unavailable but completed years before the gap);
  - `line_items`;
  - `liabilities`;
  - `alerts`;
  - `monthly`.
- `Zakat::LineItem`: account, balance, currency, FX rate, category, rule key, percent, zakatable amount, source key.
- **Monthly breakdown:** the last 12 months. For each month: W at month end per category, nisab, lots that matured in the month, due, and paid.

---

## 7. Data model

**Migration 1: `zakat_profiles`**
- `user_id` uuid, FK, **unique**, not null
- `madhhab` string, not null, default `"shafii"`
- `nisab_basis` string, not null, default `"gold"`
- `gold_price_per_gram` decimal(19,4)
- `silver_price_per_gram` decimal(19,4)
- `price_currency` string
- `hawl_start_date` date
- timestamps

**Migration 2: `zakat_account_settings`**
- `zakat_profile_id` uuid, FK, not null
- `account_id` uuid, FK, not null
- unique index on (`zakat_profile_id`, `account_id`)
- `intent`, `acquisition_method`, `new_intent`, `debtor_status`: string
- `intent_changed_on`: date
- `withdrawable`: boolean
- `zakatable_percent`, `company_zakatable_percent`: decimal(5,2), each 0–100
- `weight_grams`: decimal(12,3)
- `karat`, `purity`: integer
- timestamps

Use the current migration version (`ActiveRecord::Migration[8.1]`), uuid primary keys like the rest of the schema, and DB-level null and unique constraints. Settings are per user, because the family members may each owe their own zakat.

**Models:**
- `ZakatProfile` (`belongs_to :user`, `has_many :account_settings`)
- `ZakatAccountSetting` (`belongs_to :zakat_profile`, `belongs_to :account`)
- `User has_one :zakat_profile`

---

## 8. Code layout

Follow the architecture guide: business logic in models and POROs, thin controllers.

```
app/models/zakat_profile.rb
app/models/zakat_account_setting.rb
app/models/zakat/calculator.rb        # entry: Zakat::Calculator.new(user:, profile:, today:).result
app/models/zakat/madhhab.rb           # REGISTRY and Zakat::Madhhab.for(name)
app/models/zakat/madhhab/shafii.rb    # madhhabs/shafii.md §2–§4
app/models/zakat/madhhab/<name>.rb    # one class per madhhab file
app/models/zakat/hawl_tracker.rb      # §6.1–§6.5 series, hawl start, lots
app/models/zakat/hijri_date.rb        # §6.7
app/models/zakat/result.rb, line_item.rb, lot.rb   # value objects (Data.define)
app/controllers/zakats_controller.rb  # show, update (profile)
app/controllers/zakat/account_settings_controller.rb  # update
app/views/zakats/…                    # DS components only, t() for all strings
config/locales/views/zakats/en.yml
docs/zakat.md                         # rules, sources, assumptions, limits (required deliverable)
```

**Routes:**
- `resource :zakat, only: %i[show update]`
- `namespace :zakat { resources :account_settings, only: :update }`

**Other edits:**
- `app/models/other_asset.rb`: `SUBTYPES`.
- The OtherAsset form gets a subtype select, with locale keys for the subtypes.
- `Category.default_categories` gets "Zakat", with its locale key.
- The sidebar nav gets a "Zakat" item through a helper like `portfolio_nav_item`, with icon `hand-coins` or a similar Lucide icon via the `icon` helper.
- **Not preview-gated**, so the demo shows it by default.
- The nav item is desktop-only, because the mobile bottom bar is full. On phones, Zakat is a link in the user menu (DECISIONS T32).

**Madhhab interface.** `Zakat::Calculator` asks `Zakat::Madhhab.for(profile.madhhab)` for:
- `category_for(account, setting)`
- `percent_for(account, setting, date)`
- `ruling_for(account, setting, date:)` (category, percent, rule key, source key, notes)
- `nisab_rule(category)`, either `:every_day` or `:end_of_hawl`
- `nisab_partners(category)`, the categories whose value counts toward this category's nisab (§6.2); none by default
- `nisab_grams(category)`, `money_nisab(basis:, gold_price_per_gram:, silver_price_per_gram:)`, `rate`
- `deduct_debts?`
- `lots?`
- `setting_fields(account)` (which per-account settings the page shows)

Each madhhab file has a table with its answers to these. A madhhab may need a new question (for example Hanbali `combined_nisab?` and `pooled_lots?`). Add it to every class, with a default that keeps the current behavior, so existing madhhabs do not change.

---

## 9. Auto-update (no extra code expected)

- Entry create, update and destroy call `sync_account_later(window_start_date: earliest changed date)`. Imports sync the family.
- Sync rebuilds `balances`, and the zakat page reads from `balances`, so the page is always current, including for backdated records.
- Changes to zakat settings or "Zakat" category transactions apply immediately, because the page computes on read.
- While a family or account sync runs, show a banner: "Balances are updating; figures may change."
- **Test this explicitly** (§11, test 11).

---

## 10. UI (DS components, functional tokens, `t()`, `icon` helper)

The page, from top to bottom (as built):

1. **Header** with a "Settings" link, and in automatic price mode a **metal price notice** when the prices are missing, stale or unsupported.
2. **Alerts:** sync running, price missing, hawl broke, hawl dates are estimates, insolvent receivable balance dropped, negative balance, missing exchange rate.
3. **Summary cards:**
   - one sentence for the state (left to pay, fully paid, hawl running, below nisab, nothing zakatable, remaining unknown), then due now − paid = remaining, and a "Record a payment" link;
   - cash nisab, with W today (and fresh automatic prices);
   - nearest due date, Gregorian and Hijri, with about how much falls due then.
4. **"Why this amount?"**:
   - **per-category cards:** status, nisab, hawl start and due date, completed years and open lots with their due dates;
   - **"Account by account" table:** one row per account (§6.8), plus a liabilities section marked "not deducted ({madhhab})" or "deducted ({madhhab})".
5. **"Thinking of paying early?"** (the early payment estimate, a closed disclosure, hidden when zero).
6. **Monthly breakdown table** (12 months, a closed disclosure).
7. **Settings form** (profile) and **per-account settings** (an inline expandable card per account).
8. **Rules, sources and limits** (a closed disclosure) with the links from the madhhab file.

---

## 11. Tests (Minitest + fixtures)

Model tests go under `test/models/zakat/`, plus a controller test and a sync integration test. Keep fixtures minimal. Build edge cases inside each test, for example with `EntriesTestHelper`.

The numbers are shared across files: the tests below are engine tests that hold for every madhhab. Ruling tests (1, 3–9, 13–16 for Shafi'i) are in the madhhab file §11.

2. Above nisab, hawl not complete → expected due date, Gregorian and Hijri.
10. FX at the same day's rate; a negative balance counts as 0.
11. **A backdated transaction plus sync changes the result.**
12. Permissions: a user never sees another member's unshared accounts. The settings update rejects a foreign account.
17. A "Zakat" category transaction reduces the remaining amount.
18. Hijri conversion (tabular, civil epoch): 1 Ramadan 1447 = 2026-02-18; 1 Muharram 1447 = 2025-06-27; round trip is identity.
19. Disabled, draft and pending-deletion accounts are excluded. `exclude_from_reports` is included.

---

## 12. Assumptions, limits and sources (copy into `docs/zakat.md`)

**Assumptions (all madhhabs):**
- Current gold and silver prices are used for the whole window.
- Withdrawals come from the newest lot first.
- The Hijri calendar is tabular (±1 day).
- The weight of gold and silver is constant on the days the account has a positive balance; gold and silver lots use the same walk as cash (§6.4).
- Once a hawl completes, zakat stays owed at the value on the due date (§6.5).

**Not supported:**
- crops, livestock and rikaz;
- full company zakat;
- zakat al-fitr;
- historical metal prices;
- moon sighting.

**Not yet confirmed by a scholar** (implemented as described, pending review):
- Hanbali: deducting long deferred loans (such as a mortgage) in full;
- counting 100% of long-term shares;
- Shafi'i: whether paper money should also be combined with gold;
- crypto treated as cash.

**Known limit:** goods bought with cash that had already reached the nisab should continue that cash's hawl (https://dorar.net/feqhia/2180). The engine starts a new hawl for the goods.

**Sources:** each madhhab file §12 lists its own.

---

## 13. Decisions made during the build

These are recorded in `docs/zakat.md` ("Decisions made during the build"). They apply to the engine for every madhhab, unless a madhhab file says otherwise:
- A completed hawl stays owed at its due-date value (§6.5), for every category.
- Manual value updates (valuations) count as market moves, not new money.
- Prices entered in another currency are converted at today's rate.
- Missing FX is unknown. Skip unused flows, zero contributions and days before an applicable manual start. For trade, positive stock establishes presence even when its price in family currency is unavailable. Check monetary value on anniversaries and for today's open lot. Convert deductible liabilities on due dates and for today's estimate.
- Derive status from independent assessments, excluding combined display rows. Missing assessments yield partial or incomplete results. An unavailable assessment keeps the years it completed before its gap as `known_due` (Hanbali: only those whose debts are known on their due date); any known amount makes the result partial, and the "subtotal, before payments" adds them. Paid, remaining, the nearest due date and the early payment estimate stay unavailable (DECISIONS.md T34). A known gross with gaps in settlement, current debt or month-end data is partial. Suppress only dependent totals. Alerts identify the pair, purpose and outer bounds of affected dates, which may be nonconsecutive.
- No maximum rate age, triangulation or historical metal quotes are assumed. Manual metal prices use today's applicable FX throughout the window. Recalculating after a price change or historical backfill may change past dues.
- Gold without a weight (or without a karat) uses its balance, converted to grams at today's price for the nisab check, and the page asks for the weight.
- Drops in an insolvent receivable's balance over the window raise an alert. A drop does not prove collection, so the alert says the zakat for past years may be due if the money was received, and that nothing is due if it was a correction or write-off (DECISIONS T31).
- Payments count from the start of the earliest hawl still owed or running, but never from before the window start.
- A `hawl_start_date` older than the window is trusted for the time before the window: balances before the window are not checked for breaks.
- All wealth held on the first window day is treated as one lot, with one start date.
- Shafi'i cash and trade goods share the nisab check only; amounts, hawls and lots stay per category (owner, 2026-12-15; DECISIONS R10).
- All three roles count new assignments. Only the migration assigns unresolved to ambiguous old matches. Names never identify payments at runtime. See [upgrade and UUID reconciliation](../zakat.md#payment-category-identity-and-upgrades).
