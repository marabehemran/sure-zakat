# Zakat

The Zakat page (`/zakat`) shows each user's expected zakat (obligatory alms),
calculated from their accounts. It explains every amount: the rule that
applied and its source. Two schools (madhhabs) are supported: Shafi'i (the
default) and Hanbali. Each user picks one under "School (madhhab)" in Zakat
settings. Each school is one `Zakat::Madhhab::*` class; Hanafi is planned.

This file describes the Shafi'i rules in detail. The Hanbali rules are in
[`docs/zakat/madhhabs/hanbali.md`](zakat/madhhabs/hanbali.md). The shared
specification is in [`docs/zakat/SPEC.md`](zakat/SPEC.md), and the decisions
log in [`docs/zakat/DECISIONS.md`](zakat/DECISIONS.md).

## What the page shows

From top to bottom:

- **Header:** the title, the school in use, and a "Settings" link that jumps
  to Zakat settings.
- **Metal price notice** (automatic price mode only): shown at the top when
  automatic prices are missing, stale or unsupported. Fresh automatic prices
  appear inside the summary instead.
- **Alerts:**
  - balances still syncing;
  - a gold or silver price is missing;
  - a hawl (one lunar year) broke after your own start date;
  - hawl dates are estimates (wealth older than the window);
  - a negative balance;
  - a missing exchange rate;
  - the balance of an insolvent receivable dropped (zakat for past years may
    be due if you received the money; nothing is due for a correction).
- **Summary:** one plain sentence for the current state (zakat left to pay,
  fully paid, nothing due yet, below the nisab, no zakatable accounts, or
  remaining unknown), then due now − paid so far (transactions in the Zakat
  payment category) = remaining, and any advance credit. A "Record a payment"
  link opens a new expense, with the payment category preselected once it
  exists. Also the cash nisab (minimum threshold) with
  today's cash and, in automatic mode, the current metal prices; and the next
  due date in Gregorian and Hijri with about how much falls due then at
  today's value (before debts for Hanbali).
- **Why this amount?** First the category cards, then the account table:
  - **Categories:** cash, gold, silver, trade goods and shares. Each card
    shows the nisab, status, hawl start and next due date, plus the money that
    completed its year and the money still completing its year. For Shafi'i,
    cash and trade goods share the nisab and their cards say so. For Hanbali,
    one "All money combined (Hanbali)" card holds the hawl and amounts, and
    each category card shows its share.
  - **Account by account:** one row per account. It shows the account with
    its category underneath, the balance, the rule with its source link
    underneath, percent counted and zakatable amount; the FX rate column
    appears only when an account uses another currency. Debts are listed
    separately: "not deducted (Shafi'i)" or "deducted (Hanbali)".
- **Thinking of paying early?** (the early payment estimate; closed by
  default, hidden when zero) uses today's balances. It is optional and is not
  added to the remaining amount. Outstanding obligations and recorded payments
  are calculated separately.
- **Monthly breakdown** (closed by default): the last 12 months. For each month: wealth per category
  at month end, zakat for years completed in that month, and payments.
- **Settings:**
  - the price source (manual or automatic), gold and silver prices per gram,
    their currency, the school (madhhab), the nisab basis and an optional
    hawl start date;
  - per-account details: intent, how the asset was acquired, intent changes,
    withdrawable, zakatable percent, company zakatable percent, debtor status,
    weight, karat and purity.
- **Rules, sources and limits:** a section you can expand at the bottom of the
  page.

## Current metal prices

Manual mode is the default. Automatic mode is an individual preference. It leaves
the manual prices and their currency in the profile as a fallback. Set
`METALS_DEV_API_KEY` in the worker environment and run the scheduled Sidekiq
queue. Selecting automatic mode queues a refresh. Reload after it completes.
Page views only read stored data.

The worker requests [Metals.Dev latest rates](https://metals.dev/docs) once for
both metals in USD per gram. It divides each price by the response's USD per
unit of the family currency, including ILS. One database snapshot serves all
families. A row lock reserves each attempt before HTTP, including failed attempts.
Scheduled checks run every 15 minutes while the request interval is at least
12 hours. This allows at most 62 requests in 31 days for one shared database.
Other deployments using the same key do not share this budget.

A missing, unsupported or stale quote falls back to the saved manual inputs
and is marked on the page. Two limits apply:

- **Requests:** at most one every 12 hours. The attempt is reserved before the
  request, so a failed request also waits 12 hours, because it still uses
  quota.
- **Validity:** a quote stays valid until either provider timestamp is 36
  hours old. One failed refresh therefore does not drop the automatic prices.

A failed refresh leaves the previous snapshot and last successful update time
intact (DECISIONS T36). Without the required inputs, independent
categories can still be shown but the total is unavailable.

**Historical limitation.** Both modes use one current price pair for the entire
three-Hijri-year window. A refresh, switching modes or falling back to manual
prices can change earlier nisab crossings, hawl dates, metal valuations and
previously displayed amounts due. The calculation is rebuilt on read. It does
not retain verified historical metal prices or freeze past results.

## How it is calculated

Everything is **computed on read** from the `balances` table, the settings and
Zakat category transactions. No result is stored. Entry create, edit and
delete, and imports, already trigger an account sync that rebuilds balances.
So the page is current after every change, including backdated ones. While a
sync runs, a banner says the figures may change.

1. **Accounts:** only `Current.user.finance_accounts` (your own accounts and
   accounts shared with you for finances). Active accounts only: disabled,
   draft and pending-deletion accounts are left out. Accounts excluded from
   reports are still included, because zakat is a religious duty, not a report.
2. **Ruling per account** (`Zakat::Madhhab::Shafii`, or
   `Zakat::Madhhab::Hanbali` for Hanbali users): every account maps to at
   most one category, with a percent, a rule and a source. See the table below.
3. **Daily series** (`Zakat::Calculator`):
   - The window is the last three Hijri years.
   - All balances are loaded in one query. A day without a balance row carries
     the previous one forward.
   - A negative balance counts as 0.
   - Foreign currency is converted to the family currency at the same day's
     rate. The rates are loaded once per currency pair.
   - Gold and silver are compared with the nisab in pure grams. Their lots use
     the same walk as cash, on the metal's money value. An account that turns
     positive brings new metal (a new lot), one that empties takes from the
     newest lots, and price changes are market moves.
4. **Hawl** (`Zakat::HawlTracker`). The points below are the Shafi'i rules.
   Hanbali pools all zakatable money into one hawl, checks the combined nisab
   every day (trade goods included) and deducts debts on the due date
   ([`hanbali.md`](zakat/madhhabs/hanbali.md) §4). In the pool, weighed gold or
   silver that appears on a day when cash, trade goods and shares have no net
   outflow came from outside: it starts its own hawl at its weighed value. On
   a day with a net outflow it is read as bought with that money and keeps its
   hawl (DECISIONS H11). Weighed metal always leaves the pool at its weighed
   value, so gold exchanged for silver of the same value is the same wealth,
   and editing the balance without changing the weight is not money
   (DECISIONS H12).
   - **Cash, gold, silver and shares** must stay at or above nisab every day.
     One day below breaks the hawl. A new hawl starts on the next day at or
     above nisab.
   - **Trade goods** are checked at the end of the hawl only.
   - **Cash and trade goods share the nisab (Shafi'i).** The value compared
     with the nisab is cash + trade goods: every day for cash, on the hawl's
     last day for trade. Each still owes zakat on its own amount, on its own
     hawl. If one meets the nisab alone, a missing exchange rate for the other
     does not block it; if it needs the other and that value is unknown, the
     result is unavailable, never zero. A category that holds nothing has no
     hawl, even while the other meets the nisab; its hawl starts the day money
     arrives.
   - **New money gets its own hawl (lots).** Each day's change is split into
     flows (money in or out) and market moves (prices, FX, manual value
     updates).
     - Money in opens a new lot.
     - Money out takes from the newest lot first.
     - Market moves are spread over the lots by size.
     - Transfers between accounts in the same category cancel out.
   - **A completed hawl stays owed.** When a lot (or a trade hawl) reaches its
     due date, zakat is fixed at 2.5% of its value on that day. It stays owed
     even if the money is spent or the hawl breaks later. The lot then starts
     its next year. Each completed year is owed separately.
5. **Totals:**
   - Due = the sum over all completed years.
   - Paid = Zakat category transactions from the earliest of those hawls to
     today, converted to the family currency on their dates.
   - Remaining = due − paid, never below 0. An overpayment shows as advance
     credit.
6. **Hijri dates** (`Zakat::HijriDate`): the tabular (arithmetic) calendar with
   the civil epoch. The due date is the same Hijri day and month a year later
   (354 or 355 days).

## Rules (Shafi'i)

| Rule | Value | Source |
|---|---|---|
| Rate | 2.5% | Abu Dawud 1573 |
| Hawl | One Hijri year | Abu Dawud 1573 |
| Gold nisab | 85 g of pure (24k) gold | Jordan Iftaa 226525 |
| Silver nisab | 595 g of pure silver | Abu Dawud 1573 |
| Cash nisab | 85 g × gold price (default), or 595 g × silver price | Jordan Iftaa 226525; SeekersGuidance (Badhib) |
| Nisab during the hawl: cash, gold, silver, shares | At or above nisab every day | NZF |
| Nisab during the hawl: trade goods | At the end of the hawl only | Jordan Iftaa 226278 |
| Debts you owe | Not deducted | al-Jaziri, vol. 1 |
| New money during the hawl | Starts its own hawl | Jordan Iftaa 226278; SeekersGuidance |
| Worn, permissible jewelry | Exempt; hoarded jewelry counts | al-Jaziri, vol. 1 |
| Combining categories | Cash and trade goods complete each other's nisab; each keeps its own amount and hawl. Gold, silver and shares are not combined | Islamweb 7609; Dar al-Ifta 19754 (owner decision, 2026-12-15) |
| Early payment | Allowed | SeekersGuidance |

**Cash and trade goods together (owner decision, 2026-12-15).** This replaces
the earlier rule that checked them separately, whose only source was a project
decision. Example with a nisab of 33,817: cash 20,000 and inventory 20,000,
both held for a full hawl. Separately, each is below the nisab, so 0 was due.
Together they are 40,000, so each pays 2.5% of its own 20,000: 500 + 500 =
**1,000 due**. The cash and trade cards say "Counted together with … for the
nisab" when you have both.

### Accounts

| Account | Treatment |
|---|---|
| Depository (checking, savings, CD, ...) | Cash, 100% |
| Depository HSA | Exempt unless marked withdrawable; then cash at its percent |
| Investment: brokerage, mutual fund, stocks, ETFs, angel | Shares, 100%. The company's zakatable percent if entered. Trade if the intent is "trade" |
| Investment: cash management, FD, RD, bonds, NSC, KVP, POMIS, SCSS | Cash, 100% |
| Investment: gold, gold ETF, gold fund, SGB | Gold |
| Investment: retirement, pension and other locked types | Exempt unless marked withdrawable (Jordan Iftaa 228649) |
| Crypto | Cash, 100% |
| Property and vehicle | Exempt (personal use). Trade goods only if bought with trade intent |
| Other asset: gold savings, hoarded jewelry | Gold |
| Other asset: silver savings | Silver |
| Other asset: worn jewelry, collectibles | Exempt |
| Other asset: receivable | Cash if the debtor is solvent; exempt if insolvent (pay past years when collected) |
| Other asset: inventory | Trade goods |
| Other asset with no type | Exempt, or cash at the zakatable percent you enter |
| Credit card, loan, other liability | Listed, not deducted |

**Trade intent (property and vehicles):**
- Only something bought with the intent to trade becomes trade goods.
- Inheritance and gifts are not a purchase. A blank "how you got it" counts as
  a purchase.
- Trade → personal: stops counting from the change date.
- Personal → trade: stays exempt. Changing the intent is not enough; it must be
  sold, and something bought for trade.

## Assumptions

From the spec:
- Current manual or automatic prices apply to the whole window.
- Withdrawals come from the newest lot first. This protects the hawl of older
  money.
- The Hijri calendar is tabular (±1 day).
- Crypto is treated as cash.
- The gold nisab is 85 g. The Shafi'i *al-Fiqh al-Manhaji* cites 96 g.
- The weight of gold and silver is constant on the days the account has a
  positive balance.
- Gold and silver use the same lot walk as cash, instead of the spec's earlier
  "one lot per account" (DECISIONS.md T16).

Decisions made during the build:
- Once a hawl completes, zakat stays owed at the value on the due date, even if
  the money is spent later. This applies to cash, gold, silver and shares, as
  well as to trade goods. Each completed year is owed separately; recorded
  Zakat category payments are subtracted.
- Investment subtypes are mapped by their nature:
  - share-like → shares;
  - deposit-like → cash;
  - gold-like → gold.
  Only retirement and pension types are locked. Types whose nature is unclear
  (PPF, EPF, NPS, life insurance, PEA, pillar 3a, ...) are treated as locked
  unless marked withdrawable.
- An HSA is not withdrawable by default; the user can change that.
- Jewelry is exempt by default. Hoarded jewelry is set by hand with the asset
  type.
- Manual value updates (valuations) count as market moves, not new money.
- Prices entered in another currency are converted at today's rate.
- Conversion uses the stored direct rate into the family currency on the
  relevant date, then the most recent valid earlier rate, with no age limit.
  Only positive finite rates qualify. A later quote cannot fill an earlier
  gap. Same-currency amounts use 1 and zero amounts need no quote.
- A missing required balance or flow leaves the affected hawl unresolved.
  Independent categories can still show a subtotal (partial). Years a
  category completed before its gap are still owed: they are added to that
  subtotal ("before payments"), but the category total stays unavailable. If
  nothing is known the calculation is incomplete. A combined assessment
  depends on the whole pool and keeps only the completed years whose debts
  are known on their due date (DECISIONS T34).
- Payments and refunds use their entry dates. Missing coverage can leave
  gross due visible while paid, credit and remaining are unavailable. A
  month outside the settlement period can have a missing payment total
  without changing settlement. An early estimate uses today's inputs only.
- Check the pair and date range in the warning. Restore the missing history
  through exchange-rate synchronization and reload. The page reads stored
  rates only. Current metal prices still apply across the window.
- Weighed gold and silver are valued at pure grams × the selected price per
  gram (spec §4.7). Without that metal's price their value is unknown, never
  the balance: if the account held metal in the window, the page asks for the
  price and shows no final total (DECISIONS T35). Hanbali still shows the
  years completed before that metal was held as known zakat due so far. Gold without a weight (or
  without a karat) uses its balance, converted to grams at today's price for
  the nisab check, and the page asks for the weight.
- Drops in an insolvent receivable's balance over the window raise an alert.
  A drop does not prove collection, so the alert asks you to check whether you
  received the money.
- Payments count from the start of the earliest hawl still owed or running,
  but never from before the start of the three-year window.
- Wealth already there on the first day of the window: if your hawl start date
  is older than the window, the hawl keeps that date's Hijri anniversaries, so
  the due dates do not move from one day to the next. Without that date, the
  page shows a notice that the hawl dates are estimates and asks you to enter
  it. Trade goods do not use the hawl start date, so their dates stay
  estimates.
- Payments follow the family's category IDs. Renaming a confirmed category
  or changing the interface language keeps its payments. The Zakat page
  only reads categories. Initialize defaults or save Zakat settings to
  create a missing primary category.

## Payment category identity and upgrades

Recognition uses only the category role within the user's family. A null
role is ordinary, even if the name is identical to the translated default.

| Role | Meaning |
|---|---|
| `primary` | The automatic default, at most one per family |
| `legacy` | An additional confirmed payment category |
| `unresolved` | Transitional recognition of a pre-upgrade match pending review |

**All three roles count both past and newly assigned transactions**, including
signed refunds, subject to settlement, visibility and date rules. Confirm
unresolved categories promptly. A name change never grants or removes a role.
General category editing cannot set roles. Initialization checks under a
family lock. If the translated name is taken, it creates a separate primary
using the first free numbered variant, for example `Zakat (2)`. It never
claims the existing category.

The migration preserves UUIDs and transaction links. At the time of the
upgrade all supported translations resolved to the exact label `Zakat`.
Only the migration matches that label. A matching root with the original
color and icon becomes primary. Other matches become unresolved. Review
custom copies of the default because the fingerprint cannot prove intent.
Rows already renamed to another label stay ordinary until confirmed by UUID.
Check them before initializing an older family with no primary.

### Reconcile an existing family by confirmed UUIDs

Use a backup and a maintenance window. In an authorized Rails console,
select the family by its confirmed UUID. Inspect the category UUIDs, names,
roles and linked transactions with the owner. Review both the renamed
original and any replacement, including refunds. A matching name, amount
or icon alone is insufficient. Stop on mixed-purpose categories or
unverified IDs. Roles apply to every transaction in the category.

```ruby
family = Family.find("CONFIRMED_FAMILY_UUID")
family.categories.order(:created_at).pluck(:id, :name, :zakat_role)
family.categories.zakat.pluck(:id)
family.transactions.where(category_id: family.categories.select(:id)).group(:category_id).count
```

For a renamed original and a replacement, confirm both UUIDs. Put the
original in `primary_id` and the replacement in `legacy_ids` if both are
payment categories, even if the replacement is currently empty. The code
demotes the replacement before promoting the original to respect uniqueness.
List every other confirmed payment category in `legacy_ids` too.

Only put **explicitly reviewed unresolved false positives** in
`ordinary_ids`. This stops counting all their past and future entries.
Leave the list empty otherwise. To resolve an unresolved row as the default
or an additional payment category, use its UUID in `primary_id` or
`legacy_ids` respectively. Use `primary_id = nil` if no primary is needed
and none is being retained. The review must account for every currently
recognized category. Do not merge, delete or reassign transactions.

```ruby
primary_id = "CONFIRMED_ORIGINAL_UUID"
legacy_ids = ["CONFIRMED_REPLACEMENT_UUID"]
ordinary_ids = []
family.with_lock do
  selected = [primary_id, *legacy_ids, *ordinary_ids].compact
  raise "Empty review" if selected.empty?
  raise "Repeated UUID" unless selected.uniq == selected
  rows = family.categories.lock.find(selected).index_by(&:id)
  raise "Missing recognized categories" if (family.categories.zakat.pluck(:id) - selected).any?
  ordinary_ids.each do |id|
    row = rows.fetch(id)
    raise "Expected an unresolved category" unless row.zakat_role == "unresolved"
    row.update!(zakat_role: nil)
  end
  legacy_ids.each { |id| rows.fetch(id).update!(zakat_role: "legacy") }
  rows.fetch(primary_id).update!(zakat_role: "primary") if primary_id
end
```

Verify the primary ID, all recognized IDs and the family's transaction
links again. Reopen the page and compare gross, paid, remaining and monthly
payments with the confirmed ledger. Reconciliation changes roles only.

### Lifecycle and rollback

Deleting a recognized category with transactions or merging across the
payment boundary is blocked. A legacy source may be consolidated into
the same family's primary by an explicit merge. Deleting an empty last
role leaves ordinary categories untouched. Bulk deletion is atomic.
If a protected category prevents deletion, all categories and assignments
remain unchanged. Family deletion still uses the normal dependent cleanup. The investment contribution duplicate
cleanup excludes categories carrying Zakat roles.

Before rollback, export family UUID, category UUID and role for every
marked category. Rolling back removes the index, constraint and column,
leaving category and transaction IDs intact. Older code resumes name-based
recognition and can omit renamed payments. Restore the reviewed assignments
after reapplying the migration.

## Limits and what is not supported

- Only the last three Hijri years are checked.
- Money is tracked per category, not per account. If money leaves one account
  and unrelated money enters another on the same day, the two cancel out, so
  new income can look like older money. If a transfer leaves one account and
  arrives in another on a different day, the arriving amount can look like new
  money and start its own hawl. The engine does not read transfer links.
- A hawl start date older than the window is trusted for the time before the
  window: the app cannot see older balances, so it cannot check for a break
  there.
- All wealth held on the first day of the window is treated as one lot, with
  one start date.
- The nisab is constant across the window, using the current prices.
- Hanbali: gold or silver from outside that arrives on the same day as an
  unrelated net outflow from cash, trade goods or shares is read as bought
  with that money. If its account balance differs from its weighed value, the
  difference is added to the older money instead of starting its own hawl.
- Goods bought with cash that had already reached the nisab should continue
  that cash's hawl (https://dorar.net/feqhia/2180). The app starts a new hawl
  for the goods, so their first due date can be later than it should be.
- Not yet confirmed by a scholar (implemented as described, pending review):
  - Hanbali: deducting long deferred loans (such as a mortgage) in full;
  - counting 100% of long-term shares;
  - Shafi'i: whether paper money should also be combined with gold (today it
    is not);
  - crypto treated as cash.
- Not supported:
  - crops, livestock and rikaz (buried treasure);
  - full company zakat;
  - zakat al-fitr;
  - historical metal prices;
  - moon sighting;
  - the Hanafi madhhab (planned).

## Sources

- Abu Dawud 1573: https://sunnah.com/abudawud:1573
- al-Jaziri, *al-Fiqh ʿala al-Madhahib al-Arbaʿa*, vol. 1 (debts, jewelry,
  receivables): https://shamela.ws/book/9849/538 ,
  https://shamela.ws/book/9849/545
- Jordan Iftaa (Shafi'i):
  - nisab of gold (226525): https://islamqa.org/shafii/darul-iftaa-jordan/226525/sharia-basis-for-nissab-of-gold-and-its-assessment-in-modern-weights/
  - paper money takes the rulings of gold and silver (228780): https://islamqa.org/shafii/darul-iftaa-jordan/228780/paper-currency-takes-the-rulings-of-gold-and-silver/
  - provident fund (228649): https://islamqa.org/shafii/darul-iftaa-jordan/228649/zakat-due-on-staff-savings-in-the-staff-provident-fund/
  - deposits (228226): https://islamqa.org/shafii/darul-iftaa-jordan/228226/how-to-pay-the-zakah-on-deposited-funds/
  - shares (226661): https://islamqa.org/shafii/darul-iftaa-jordan/226661/how-should-the-zakah-of-shares-be-calculated/
  - shares by kind (228671): https://islamqa.org/shafii/darul-iftaa-jordan/228671/zakah-of-shares-is-based-on-their-kind/
  - profits get a new hawl (226278): https://islamqa.org/shafii/darul-iftaa-jordan/226278/zakah-of-profits-should-be-calculated-in-a-new-lunar-year/
- SeekersGuidance (Shafi'i):
  - crypto: https://seekersguidance.org/answers/halal-and-haram/is-zakat-payable-on-cryptocurrencies/
  - bank savings: https://seekersguidance.org/answers/zakat/how-is-zakat-calculated-on-savings-held-in-banks/
  - additions and early payment: https://seekersguidance.org/answers/zakat/should-zakat-be-calculated-from-the-original-investment-date-or-from-the-date-of-the-additional-contribution
  - cash nisab: https://seekersguidance.org/answers/shafii-fiqh/how-is-zakat-on-wealth-calculated-shaykh-dr-muhammad-abu-bakr-badhib/
  - early payment: https://seekersguidance.org/answers/shafii-fiqh/what-is-the-ruling-on-giving-zakat-before-its-due-time/
- Islamweb 7609, Shafi'i valuation of trade goods (the nisab counts cash or
  other goods joined to them): https://www.islamweb.net/ar/fatwa/7609/%D9%83%D9%8A%D9%81%D9%8A%D8%A9-%D8%AA%D9%82%D9%88%D9%8A%D9%85-%D8%B9%D8%B1%D9%88%D8%B6-%D8%A7%D9%84%D8%AA%D8%AC%D8%A7%D8%B1%D8%A9-%D9%81%D9%8A-%D8%A7%D9%84%D9%85%D8%B0%D9%87%D8%A8-%D8%A7%D9%84%D8%B4%D8%A7%D9%81%D8%B9%D9%8A
- Dar al-Ifta 19754, cash and trade goods are combined (stated as consensus):
  https://dar-alifta.org/ar/fatwa/details/19754
- Dorar, goods bought with cash continue its hawl (known limit):
  https://dorar.net/feqhia/2180
- NZF, changes in wealth during the hawl: https://nzf.org.uk/knowledge/are-the-fluctuations-in-net-wealth-throughout-the-year-taken-into-consideration-for-zakat-payment/

## Code

| Piece | File |
|---|---|
| Entry point | `app/models/zakat/calculator.rb` (`Zakat::Calculator.new(user:).result`) |
| School rules | `app/models/zakat/madhhab/shafii.rb`, `app/models/zakat/madhhab/hanbali.rb` (registry in `app/models/zakat/madhhab.rb`) |
| Hawl and lots | `app/models/zakat/hawl_tracker.rb` |
| Hijri calendar | `app/models/zakat/hijri_date.rb` |
| FX cache | `app/models/zakat/currency_converter.rb` |
| Payments | `app/models/zakat/payments.rb` |
| Metal prices | `app/models/zakat/metal_prices.rb`, `app/models/provider/metals_dev.rb`, `app/jobs/refresh_metal_prices_job.rb` |
| Value objects | `app/models/zakat/result.rb`, `line_item.rb`, `lot.rb`, `ruling.rb` |
| Inputs | `app/models/zakat_profile.rb`, `app/models/zakat_account_setting.rb` |
| Page | `app/controllers/zakats_controller.rb`, `app/controllers/zakat/account_settings_controller.rb`, `app/views/zakats/`, `config/locales/views/zakats/en.yml` |
| Tests | `test/models/zakat/`, `test/integration/zakat/`, `test/controllers/zakats_controller_test.rb`, `test/controllers/zakat/`, `test/system/zakats_test.rb` |

## Demo flow (5 minutes)

1. Open **Zakat** in the sidebar (on a phone, from the user menu). If no
   price is set, use **Settings** at the top, enter today's gold price per
   gram and save. Read the summary sentence, then explain **Why this
   amount?**: the category cards and the "Account by account" table with
   each rule and its source.
2. Add a backdated deposit to a checking account. After the sync, the result
   changes.
3. Edit the jewelry account and set its "Asset type" to "Worn jewelry" (also
   reachable from "Change asset type" under Account settings). It becomes
   exempt.
4. Under **Account settings**, set land to intent "Trade" with "How you got
   it" set to "Purchase". It moves to trade goods.
5. Click **Record a payment**. It opens a new expense with the Zakat payment
   category selected (saving Zakat settings in step 1 creates that category).
   Save it, and the remaining amount drops.
