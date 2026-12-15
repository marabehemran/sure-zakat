# Zakat: decisions log

Small decisions made while building the zakat feature where the spec was
silent or unclear. Religious rulings are never decided here: they come from
the spec ([`SPEC.md`](SPEC.md) and [`madhhabs/`](madhhabs/)) or from the
project owner, and are marked **(owner)** below. Everything else is a
technical choice made from the spec, marked **(build)**.

`SPEC.md` §13 and `docs/zakat.md` ("Assumptions") summarize the decisions
that change results.

## Rulings confirmed by the project owner

| # | Decision | Where |
|---|---|---|
| R1 | Investment subtypes are mapped by their nature: share-like → shares; deposit-like (FD, RD, bonds) → cash; gold, gold ETF, gold fund, SGB → gold. Only true retirement and pension subtypes are locked and exempt. **(owner)** | `Zakat::Madhhab::Shafii` investment groups |
| R2 | An HSA is not withdrawable by default; the user can change that. **(owner)** | `Shafii#depository_ruling` |
| R3 | Jewelry stays exempt by default. Hoarded jewelry is set by hand with the asset type. **(owner)** | `OtherAsset::SUBTYPES` |
| R4 | Manual value updates (valuations) count as market moves, not new money. **(owner)** | `Calculator#series_for` |
| R5 | Prices entered in another currency are converted at today's rate. **(owner)** | `Calculator#price_per_gram` |
| R6 | Karat 14 is allowed, as well as 24, 22, 21 and 18. **(owner)** | `ZakatAccountSetting::KARATS` |
| R7 | Users with no accounts still see the page, with an empty state. **(owner)** | `zakats/show` |
| R8 | Cash, gold, silver and shares work like trade goods: once a hawl completes, zakat stays owed at the value on the due date, even if the money is spent later. **(owner)** | `HawlTracker#every_day_outcome` |
| R9 | Each completed year is owed separately; recorded Zakat category payments are subtracted. **(owner)** | `Calculator#result`, `#paid_from` |
| R10 | Supersedes the Shafi'i "no combining" rule for cash and trade goods (`shafii.md` §2, sourced only as a project decision). Shafi'i cash and trade goods complete each other's nisab: the check compares cash + trade value. Each category still owes zakat only on its own amount and keeps its own hawl, lots, due dates and nisab timing (cash every day, trade at the end of its hawl). Gold, silver and long-term shares stay separate; Hanbali is unchanged. A category that meets the nisab alone is never blocked by an unknown partner value; one that needs it is unavailable, not zero. Sources: Islamweb 7609 (Shafi'i valuation of trade goods), Dar al-Ifta 19754 (stated as consensus). Example: nisab 33,817, cash 20,000 + inventory 20,000 for a full hawl → was 0, now 1,000. **(owner, 2026-12-15)** | `Shafii#nisab_partners`, `Calculator#money_category`, `HawlTracker#end_of_hawl_outcome` |

Known limits recorded with R10, not implemented: goods bought with cash that had already reached the nisab should continue that cash's hawl (https://dorar.net/feqhia/2180), but the app starts a new hawl for them. Not yet confirmed by a scholar: deducting long deferred loans in full (Hanbali), counting 100% of long-term shares, combining paper money with gold (Shafi'i), and crypto as cash.

## Technical decisions

### Data and scope
| # | Decision | Why |
|---|---|---|
| T1 | Only family-scoped primary, legacy and unresolved roles identify payments. The upgrade freezes ambiguous previous matches as unresolved. | `Category.zakat`, `Category.find_or_create_zakat!`, SPEC §6.6 |
| T2 | Zakat settings are removed with their account by a DB foreign-key cascade; `Account` is not edited. **(owner)** | Keeps changes outside the feature small. |
| T3 | Only active accounts count. Disabled, draft and pending-deletion accounts are left out; accounts excluded from reports are included. **(build)** | Spec §4.9. |
| T4 | Balances are read in the account's own currency only (`balances.currency = accounts.currency`). **(build)** | `balances` is unique on (account, date, currency); other currencies would double count. |
| T5 | Payments are read from all of the user's finance accounts, from the start of the earliest hawl still owed or running. When no hawl exists, from one Hijri year back. Each payment is converted on its own date. **(build)** | Spec §6.6, extended for R9. |

### Rules class
| # | Decision | Why |
|---|---|---|
| T6 | A blank "how you got it" (acquisition method) counts as a purchase. **(build)** | The common case; inheritance and gift must be picked explicitly. |
| T7 | An "other asset" with no type but with a zakatable percent counts as cash at that percent. **(build)** | Spec §4.7, "none (legacy)". |
| T8 | Investment subtypes whose nature is unclear (PPF, SSY, EPF, NPS, APY, life insurance, PEA, assurance vie, pillar 3a, Riester, trust, other) are treated as locked unless marked withdrawable. NSC, KVP, POMIS and SCSS count as deposit-like; angel counts as share-like. **(build, from R1)** | Spec §4.2: "any other non-brokerage subtype" uses the withdrawable rule. |
| T9 | Trade → personal: zakatable until the day before the change, 0 from the change date. **(build)** | Follows the trade-intent table (§4.6), which is more specific than the wording in §6.1. |
| T10 | Rulings without a spec source (house, personal car, inheritance, collectibles, other asset with a percent) show "No source" rather than a guessed citation. **(build)** | Never invent sources. |
| T11 | Added a `Zakat::Ruling` value object (category, percent, rule, source, notes); it is not in the spec's file list. **(build)** | One object carries a ruling to the calculator and the table. |
| T12 | The settings form shows only the fields that can change an account's ruling (`Shafii#setting_fields`). **(build)** | Keeps domain logic out of ERB. |

### Engine
| # | Decision | Why |
|---|---|---|
| T13 | The window is the last three Hijri years. A day without a balance row carries the previous row forward. The last row before the window seeds day one. **(build)** | Spec §6.1. |
| T14 | Flow on a day = balance change − market flows − valuation adjustments (R4). Across a negative balance, the visible (clamped) change counts as flow. **(build)** | Stops an overdraft recovery from inflating old lots. |
| T15 | The lots always add up to the day's wealth: the market move is whatever is left after the flows. If every lot was used up and wealth is still positive, a new lot opens that day. **(build)** | Keeps lots consistent with W. |
| T16 | Gold and silver use the same lot walk as cash. An account that turns positive brings new metal, and one that empties takes from the newest lots. **(build)** | Needed for R8 and R9. Replaces the spec's "one lot per account". |
| T17 | Weighed gold and silver are valued at pure grams × the price per gram entered (spec §4.7). Without a weight or a price, the balance is used. Gold without a weight is converted to grams at today's price for the nisab check. **(build)** | Spec §4.7. |
| T18 | A day without a stored exchange rate uses the latest earlier rate. If no rate is stored at all, today's rate is fetched once. Rates are loaded once per currency pair for the whole window. **(build)** | One query per pair; no N+1. |
| T19 | The "hawl broke" alert shows only when the user entered a hawl start date and a break came after it. **(build)** | Spec §6.3. |
| T20 | Money collected from an insolvent debtor is found from drops in the receivable's balance over the window. **(build)** | Spec §4.7 alert. |
| T21 | "Pay everything now" is 2.5% of today's value in every category at or above nisab. **(build)** | Spec §6.5. |
| T22 | The Hijri calendar is tabular with the civil epoch. Day 30 of a month that has 29 days in the target year becomes day 29. **(build)** | Spec §6.7. |
| T30 | Z02: wealth already above nisab on the first window day is anchored to an older `hawl_start_date` (its Hijri anniversaries, not 354-day steps). Without one, the dates are marked as estimates (`start_unknown`) and the page asks for the date; trade only says they are estimates. Payments before the window are never counted. The window stays three Hijri years. **(build)** | The window moves every day, so starting the lot on the window start moved every due date daily. Spec §6.3. |
| T31 | Supersedes the claim in T20. Detection and amounts are unchanged, but a drop in an insolvent receivable's balance does not prove collection (it can be a correction or write-off). The alert is `receivable_balance_dropped` and says zakat for past years may be due only if the money was received. **(build)** | The old wording told users money was collected when it may not have been. No ruling changes. |
| T34 | Refines the gap handling of `d78748e1d`. A gap used to drop the whole category, including years it had completed before the gap. Now the hawl tracker keeps the hawls completed strictly before the gap. The category total stays unavailable, and the known part is `known_due`. A result with a known amount is `partial` (otherwise `incomplete`), and the page shows it in the existing "subtotal, before payments" line. Paid, remaining, the nearest due date and the early payment estimate stay unavailable. Hanbali keeps only completed hawls whose debts are known on their due date. Combined explanatory rows are never added. **(owner, 2026-12-15)** | A year completed before the gap does not depend on the unknown day, so it is still owed. Hiding it looked like nothing was owed. |
| T35 | Supersedes the "or a price" part of T17. Weighed gold or silver without that metal's price has an unknown value: the balance is never used, in the totals, `value_today` or the account row. If the account held a positive balance on any day in the window, the category (Shafi'i) or the combined assessment (Hanbali) is `price_missing`; the price alert names the metal, and the row says the price is needed, not an exchange rate. Independent Shafi'i categories still show their known amounts as a subtotal. A weighed account with no positive balance in the window needs no price. Unweighed metal is unchanged, and a price that exists but cannot be converted stays an exchange rate gap. Refinement for Hanbali: when the cash nisab and all nisab parts are known, the pooled walk still runs; it stops on the first day the unpriced metal is held and keeps the hawls completed strictly before it (as T34 does for a rate gap), with only debts known on their due dates. The combined assessment stays `price_missing`, no exchange rate gap is recorded for the metal, and the known part is shown as the subtotal. If a real rate gap comes first, that gap is kept as `fx_missing` and the price alert still names the metal. Without a cash nisab, or with unweighed metal without a price, nothing changes. **(owner, 2026-12-15)** | 200 g of gold with a balance of 1 and no gold price showed a complete due of 0.025. A book balance must never stand in for the value of a weight. |
| T36 | Automatic metal prices use two limits. Requests stay at most one every 12 hours, reserved before the request (`INTERVAL`), and a failure is not retried sooner, because failed requests still consume quota. A quote stays valid until either provider timestamp is 36 hours old (`STALE_AFTER`); after that the page marks it stale and uses the saved manual prices. The request frequency, the reservation, the timeouts and the provider's own timestamp checks are unchanged. **(owner, 2026-12-15)** | One 12-hour value served both purposes, so one failed request (a timeout at 17:15 UTC on 2026-12-15) left the page without automatic prices until the next allowed request 12 hours later. |

### Page
| # | Decision | Why |
|---|---|---|
| T23 | The Zakat nav item is not preview-gated, and it is desktop-only like Portfolio because the mobile bar is full. **(build)** | Spec §8. |
| T32 | Supersedes the "desktop-only" part of T23. The bottom bar is unchanged, but the user menu has a Zakat link shown below the `lg` breakpoint (not in intro mode), so phones can reach the page. **(build)** | The page was unreachable on phones. |
| T24 | Per-account settings are inline, one expandable card per account, rather than a dialog. The asset type is changed in the account's own edit form. **(build)** | No extra routes beyond spec §8. |
| T25 | The sync banner shows while the family or any of the user's finance accounts has a visible sync. **(build)** | Entry edits sync the account only, not the family. |
| T26 | A setting for an account outside `Current.user.finance_accounts` returns 404. **(build)** | Spec §11 test 12. |
| T33 | Supersedes the name "Pay everything now" in T21 and H10. The amount and rules are unchanged; the page now calls it the early payment estimate ("Thinking of paying early?"), shows it in a closed section after "Why this amount?", hides it when zero, and never adds it to the remaining amount. **(build)** | The page redesign (commit e2de2c2a7) put what is owed first; paying early is optional. |

### Process
| # | Decision | Why |
|---|---|---|
| T27 | Tests run one file at a time with `PARALLEL_WORKERS=1`. **(build)** | The dev container runs out of memory in parallel. |
| T28 | Rubocop runs without `-a` on the whole project, and ERB lint runs on the ERB files this branch changed. **(build)** | The working copy has CRLF line endings in thousands of untouched files. Autocorrect would rewrite them, and lint and snapshot tests fail on them. Those failures are not from this branch. |
| T29 | The full suite before pushing is the zakat tests plus the tests for every other file this branch changed. **(owner)** | Untouched files fail only because of CRLF. |

## Hanbali (branch `feature/zakat-hanbali`)

| # | Decision | Why |
|---|---|---|
| H1 | `Zakat::Madhhab::Hanbali` subclasses the Shafi'i class and overrides only what differs (sources, the daily trade check, debts, combined nisab, pooled lots, the `lowest` basis, the receivable note). **(build)** | `hanbali.md` §2 says the account mapping is the same as Shafi'i. A test compares the two mappings case by case, so drift shows up. |
| H2 | Shafi'i answers the new engine questions explicitly: `combined_nisab?` false, `pooled_lots?` false, `default_nisab_basis` "gold". **(build)** | `SPEC.md` §8: new options default to Shafi'i behavior. |
| H3 | Each Hanbali rule gets a Hanbali source. Modern assets with no classical text (deposits, retirement, long-term shares, crypto) show "No source" rather than a Shafi'i fatwa. **(build)** | `hanbali.md` scope rule: mu'tamad only. |
| H4 | Q1: every liability is deducted in full, due now or deferred. **(owner, 2026-12-05)** Q3: goods acquired by the owner's own act with trade intent are trade goods, purchase or accepted gift; only inheritance is excluded. **(owner, 2026-12-05)** Q2, Q4–Q6 follow the spec's recommendations: debts checked on the due date only, insolvent receivables paid for past years on collection, overpayment carried forward, modern assets as in the shared spec. **(spec recommendation)** | Rulings from the project owner and the spec. |
| H5 | Hanbali is selectable in Zakat settings ("School (madhhab)"). Switching school without picking a basis takes the new school's default: lowest for Hanbali, gold for Shafi'i. The lowest basis is allowed for Hanbali only. **(build)** | `hanbali.md` §4; keeps Shafi'i results unchanged. |
| H6 | The `lowest` basis is stored after migration `20261205100000`, which widens the database check on `nisab_basis`. **(owner approved the migration)** | `hanbali.md` D-05. |
| H7 | Debts are deducted on each due date from the combined wealth **as a whole** (D-10): a due lot keeps its share of what is left, `lot × (W − debts) / W`. Nothing is due for it if the parts left (`parts − debts / cash nisab`) are below 1. **(owner, 2026-12-05)** | `hanbali.md` §4 says "spread across due lots in proportion"; D-10 says "deducted from the zakatable wealth as a whole". With one due lot, the two readings agree. |
| H8 | The combined (pooled) hawl runs on the total value of all zakatable accounts. Flows are the balance flows of every account, so value moved between cash, gold, silver, trade and shares cancels out (D-45). Weighed metal enters at grams × price, and any gap between that and its balance is a market move. **(build)** | `hanbali.md` §4, "pooled lots". |
| H9 | The nisab parts are worked out daily: gold g / 85 + silver g / 595 + (cash, trade, shares) / cash nisab. The hawl tracker checks parts ≥ 1. Without a cash nisab, or without the grams of a metal account, the combined card shows "price needed". **(build)** | `hanbali.md` D-13. |
| H10 | The page shows one "All money combined (Hanbali)" card with the hawl, lots and amounts, plus one card per category showing its share. "Pay everything now" uses today's combined value after debts. **(build)** | `hanbali.md` §4: "category cards still show each category's share". |
| H11 | Supersedes the last sentence of H8 ("any gap between that and its balance is a market move") for the day a weighed gold or silver account goes from zero to positive. If cash, trade and shares have no net outflow that day, the metal came from outside: its flow is its weighed value, so it is a new lot with its own hawl. With a net outflow it is read as a purchase and H8 applies. The same holds when another gold or silver account empties that day: metal exchanged for metal is the same wealth. Every other day, unweighed metal, Shafi'i, the nisab parts and debts are unchanged. An unknown amount needed for the choice makes the result unavailable. **(owner, 2026-12-15)** Known limit: metal from outside on the same day as an unrelated net cash outflow is still read as a purchase when its balance differs from its value. | With H8 alone, gold worth 20,000 recorded with a balance of 1 moved about 20,000 into the older cash's hawl (1,499.96 due instead of 1,000). This is an assumption consistent with the same-day netting of other flows, not proof of a conversion. |
| H12 | Weighed metal also leaves the pool at its weighed value. On the day a weighed gold or silver account goes from positive to zero, its flow is minus the previous day's weighed value. On any day it stays positive, its flow is zero: the weight did not change, and a balance edit is not money. Supersedes the exchange sentence of H11: when another gold or silver account empties on the day a weighed account appears, the new metal's flow is its weighed value (not its book flow), because the emptied account now leaves at its own weighed value. The rest of H11 is unchanged. Unweighed metal and Shafi'i are unchanged; unknown amounts stay unknown. **(owner, 2026-12-15)** | With only the entry day weighed, a 20,000 gold gift recorded with a balance of 1 and later given away cut the zakat on untouched cash from 1,000 to 666.68. |
