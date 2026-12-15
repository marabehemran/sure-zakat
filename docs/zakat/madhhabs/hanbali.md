# Zakat feature: madhhab spec — Hanbali

> Read the shared [`../SPEC.md`](../SPEC.md) first. This file only lists what differs from, or needs confirming against, the Shafi'i rulings in [`shafii.md`](shafii.md). Engine, data model, UI, Hijri calendar, FX and permissions stay as in `SPEC.md`; new engine options this madhhab needs are in §4 below (add them with defaults that keep Shafi'i unchanged, `SPEC.md` §8).
> Code (built): `Zakat::Madhhab::Hanbali`, registered in `Zakat::Madhhab::REGISTRY` as `"hanbali"`.
> Source keys in square brackets (for example **[S4]**) point to §7.

Status: draft v2, ready for review
Prepared by: Claude (for hilal hantouli) · Date: 2026-12-05
Main sources used: *Zad al-Mustaqni'* (matn, via the published sharh of Sh. Khalid al-Mushayqih and Sh. Muhammad al-Mukhtar al-Shinqiti), *'Umdat al-Fiqh*, *Akhsar al-Mukhtasarat* with al-Qu'aymi's *al-Hawashi al-Sabighat*, *al-Zawa'id 'ala Zad al-Mustaqni'*, *Kashshaf al-Qina'*, *al-Mughni* and *al-Rawd al-Murbi'* (as quoted by the pages linked), al-Jaziri vol. 1 (Hanbali footnotes).

**Scope rule.** This spec follows the **madhhab's own relied-upon view (*mu'tamad*)** only: the classical Hanbali books above. Views of individual contemporary scholars that leave the *mu'tamad* are **not** used and give no settings. Where a modern asset has no text in the classical books (paper money, crypto, shares, pension funds), the madhhab's general rule is applied and the row says so.

---

## 0. Summary of differences from Shafi'i

1. **Debts are deducted** (D-08–D-10): debt that reduces the nisab prevents zakat, "even if the wealth is apparent", whether the debt is due now or deferred, and kaffara counts as debt.
2. **All money-type wealth is combined to reach the nisab** (D-12, D-13): gold + silver **by parts** (fractions of each nisab), and the value of trade goods is added to them. Combining is for the **nisab only**; each lot keeps its own hawl.
3. **Cash nisab = the lower of the two nisabs**, "whichever is better for the poor" (in practice silver, 595 g) (D-05). Shafi'i default is gold.
4. **Trade goods must stay at nisab all year**, not only at the end (D-07). With combining, the daily check is on the combined total.
5. **Swapping one money kind for another does not break the hawl** (D-45): gold bought with cash keeps the cash's hawl.
6. **Gifts accepted with trade intent are trade goods** (D-32): the madhhab's condition is ownership "by his own act", and accepting a gift is such an act. Only inheritance is excluded (decided, Q3). Shafi'i excludes gifts too.
7. **Receivables**: zakat is owed every year but payment may wait until collection, then for all past years (D-38–D-39). App behaviour stays the same as Shafi'i, with different wording.
8. **Early payment** is limited to **two years ahead** (D-17). No practical change for the app.

Same as Shafi'i: rate, Hijri hawl, 85 g / 595 g, daily nisab check, new money gets its own hawl, worn jewelry exempt, pure content for mixed gold, personal → trade by intention alone does not make trade goods.

---

## 1. Core rules (constants)

| ID | Decision point | Shafi'i answer | Hanbali ruling | Same / Different | Source | Confidence | Engine impact |
|---|---|---|---|---|---|---|---|
| D-01 | Zakat rate | 2.5% | 2.5% (rub' al-'ushr) | Same | [S2] | high | none |
| D-02 | Hawl length and calendar | 1 Hijri year | 1 lunar year. Al-Jaziri's Hanbali note adds that a tiny shortfall (half a day) is tolerated | Same | [S5a] | high | none (the ±1 day tabular limit already covers it) |
| D-03 | Gold nisab in grams | 85 g of 24k | 20 mithqal ≈ **85 g** (al-Mushayqih, sharh *'Umdat al-Fiqh*; al-Qu'aymi's notes on *Akhsar al-Mukhtasarat*) | Same | [S2], [S3] | high | none |
| D-04 | Silver nisab in grams | 595 g | 200 dirhams ≈ **595 g** | Same | [S2], [S3] | high | none |
| D-05 | Cash nisab basis | Gold default, silver optional | **The lower of the two.** The madhhab values trade goods "at the hawl's end by whichever of gold or silver is better for the poor" (*Zad*; *al-Rawd al-Murbi'* p. 211). Paper money has no classical text; al-Qu'aymi's notes treat it like gold and silver, so the same "better for the poor" rule is applied | **Different** | [S3], [S17], [S18] | medium-high (rule is classical; applying it to paper money is by analogy) | New basis value `lowest`: N_cash = min(85 × gold price, 595 × silver price). Default for Hanbali; gold and silver stay selectable as in the shared spec |
| D-06 | Nisab during the hawl (cash, gold, silver, shares); drop to zero | Every day; one day below breaks | **Every day.** "Whenever the nisab falls short in part of the hawl, it is cut" (*Kashshaf* 2/179). Zero is a case of below. The check is on the **combined** total (D-12) | Same rule, different measure | [S6] | high | Daily check runs on combined parts (§4), not per category |
| D-07 | Nisab during the hawl for trade goods | End of hawl only | **Every day**, like cash. Trade value is combined with cash, gold and silver | **Different** | [S18] (citing *al-Rawd*), [S17] | medium-high (classical page quoted, not opened directly) | Trade joins the daily combined check; no end-only rule |
| D-08 | Debts owed by the user: deducted? | Never | **Yes.** *Zad*: "No zakat on the wealth of one who owes a debt that reduces the nisab, even if the wealth is apparent; kaffara is like debt." *al-Mughni* 2/633: for hidden wealth (cash, trade goods) this is the single riwaya | **Different** | [S1], [S4], [S5b], [S8] | high | Debts are always deducted (no setting) |
| D-09 | Which debts? | n/a | **All debts**, "whether due now or deferred" [S4], "even of a different kind than the wealth" [S5b], and kaffara [S1]. Unpaid zakat of past years is a debt owed to Allah and falls under the same rule (no explicit text fetched) | **Different** | [S1], [S4], [S5b] | high for deferred and kaffara; medium for past zakat | Deduct the full balance of every liability (credit card, loans, mortgage, other) |
| D-10 | Deducted from which wealth first; when checked? | n/a | Deducted from the zakatable wealth as a whole ("pay the debt from it first, then zakat the rest" [S5b]). No order between kinds was found. Whether debt must be checked every day of the hawl is **UNSOURCED** | **Different** | [S5b]; order and timing: UNSOURCED | low | Subtract total debt from the combined money value on the due date (and in "pay everything now") (Q2) |
| D-11 | New money during the hawl | Own hawl (lots) | **Own hawl** for money from outside (salary, gift, inheritance). Profit of trade goods follows the original's hawl ("their hawl is the hawl of their origin", *Zad*) | Same | [S1], [S5a] | high | none (lots stay) |
| D-12 | Combining categories to reach the nisab | No | **Yes.** *Akhsar al-Mukhtasarat*: gold and silver "are combined", and the value of trade goods is added to each, "whether present or owed". A second riwaya in *al-Kafi* says gold and silver are not combined; the *mu'tamad* is combining | **Different** | [S3], [S14] | high | One combined nisab test across cash, gold, silver, trade and shares. Each lot keeps its own due date |
| D-13 | By value or by parts? | n/a | Gold with silver: **by parts, not by value** (al-Qu'aymi: parts are certain, value is estimate). Trade goods: by value. Paper money: by value (no weight) | **Different** | [S3] p. 206, [S27] | high for gold/silver; medium for how paper money fits the formula | parts = pure gold g / 85 + pure silver g / 595 + (cash + crypto + trade + shares value) / N_cash. Nisab met when parts ≥ 1 |
| D-14 | Worn permissible jewelry | Exempt | **Exempt**: "no zakat on permissible jewelry of a man or woman, of gold or silver" (*Kashshaf* 2/234); "prepared for use or lending" (*'Umdat al-Fiqh*) | Same | [S2], [S7] | high | none |
| D-15 | Hoarded jewelry, men's gold | Zakatable | Zakatable: jewelry "prepared for rent or saving, and the forbidden, is zakatable" (*'Umdat al-Fiqh*) | Same | [S2] | high | none |
| D-16 | Mixed metal (below 24k) | Pure content only | **Pure content only**; the alloy is dropped | Same | [S22]; classical Hanbali page not fetched | medium | none |
| D-17 | Early payment, "pay everything now" | Allowed | Allowed **for up to two years** ahead (*Zad*), only after owning a nisab (*al-Mughni* 2/495) | Same in practice | [S20] | high | none (the app only offers the current year) |
| D-18 | Overpaid zakat → advance credit | Shown as advance | Follows from D-17 (early payment is valid); no text on carrying over an accidental overpayment was found | Same (assumed) | UNSOURCED | low | none; keep "advance credit" (Q5) |

---

## 2. Account rulings

| ID | Account / case | Shafi'i | Hanbali | Category | Same / Different | Source |
|---|---|---|---|---|---|---|
| D-19 | `cash`, `checking`, `savings`, `money_market` | ✅ 100% | ✅ 100% (paper money takes the ruling of gold and silver) | cash (combined) | Same | [S3] |
| D-20 | Fixed deposit / CD | ✅ every year | ✅ every year: money in the owner's name, not lost | cash | Same | general rule; no specific classical text (contemporary asset) |
| D-21 | `hsa` | ⚙️ withdrawable | ⚙️ same | cash | Same | as shared spec; no classical text |
| D-22 | Locked retirement / education | ❌ | ❌ (incomplete ownership), as shared spec | – | Same | no classical text (contemporary asset); Q6 |
| D-23 | Withdrawable retirement | ✅ withdrawable part | ✅ same | cash | Same | as shared spec |
| D-24 | Shares for trading | ✅ 100% → trade | ✅ trade goods: "owned by his act with trade intent", valued at market | trade | Same | [S16], [S17] |
| D-25 | Long-term shares | ✅ 100% or company % | Same as shared spec. No classical text | shares | Same | as shared spec |
| D-26 | Crypto | ✅ cash | ✅ treated like paper money, combined with other money | cash | Same | no classical text; follows D-19 |
| D-27 | Home, second home | ❌ | ❌ (personal use) | – | Same | [S16] |
| D-28 | Rental / commercial property value | ❌ | ❌ on value (not bought for resale); rent counted once it is cash | – | Same | [S16] |
| D-29 | Land (plot) | ⚙️ trade-intent | ⚙️ trade-intent rules (D-31–D-34) | trade | Same | [S16] |
| D-30 | Personal car, work vehicle | ❌ | ❌ | – | Same | [S16] |
| D-31 | Bought with resale intent | ✅ trade | ✅ "owned by his own act with the intent of trade" | trade | Same | [S16] (*al-Mughni* 2/336), [S17] |
| D-32 | Inherited / gifted, even with sale intent | ❌ | **Inherited: ❌** ("if he owned it by inheritance and intended trade, it does not become trade goods", *al-Mughni*). **Gift accepted with trade intent: ✅ trade.** The condition is ownership "by his own act" (purchase, accepted gift); only inheritance comes without an act (decided, Q3) | Same for inheritance; **different for gifts** | [S16], [S17] |
| D-33 | trade → personal on X | Stops; hawl breaks | Stops from X (a settled intent of personal use ends trade status) | Same | [S17] |
| D-34 | personal → trade on X (intent only) | ❌ | ❌: "if he owned it … by his act without trade intent, then intended trade, it does not become trade goods" (*Zad*) | Same | [S17] |
| D-35 | Gold savings | ✅ gold | ✅ gold (by parts in the combined test) | gold | Same | [S3] |
| D-36 | Silver savings | ✅ silver | ✅ silver | silver | Same | [S3] |
| D-37 | Collectibles not for trade | ❌ | ❌ (not money, not trade) | – | Same | [S16] |
| D-38 | Receivable, solvent debtor | ✅ every year | Zakat is owed every year, but **payment may wait until collection**, then "for what has passed". Paying yearly is allowed (early payment) | cash | Same calculation, different wording | [S1], [S5c] |
| D-39 | Receivable, insolvent or denying | ❌ now; past years on collection | Due "even if the debtor is bankrupt", paid on collection for all past years (al-Jaziri's Hanbali note; *Zad*). *al-Zawa'id* reports a second riwaya with no zakat | Same | [S1], [S4], [S5c] |
| D-40 | Kinds of receivables | n/a | No strong/medium/weak split. Only: a debt fixed in the debtor's liability (zakatable, pay on collection) vs. not fixed (none) | Same (no new kinds) | [S5c] |
| D-41 | Business inventory | ✅ end of hawl | ✅ market value at end of hawl, but nisab checked every day (D-07) | trade | Different check only | [S17], [S18] |
| D-42 | Valuing trade goods | Market value | Market (sale) value at the hawl's end, valued in gold or silver "whichever is better for the poor" | trade | Same in practice | [S17], [S18] |
| D-43 | Credit cards, loans, mortgage, other liabilities | ➖ never deducted | ➖ **deducted** (D-08/D-09) | – | **Different** | [S1], [S4] |

---

## 3. Hawl and lots

**D-44 Hawl start and break.** The hawl starts on the day the combined wealth first reaches the nisab (al-Jaziri's Hanbali note: if you start below the nisab and profit completes it, the hawl counts "from the moment the nisab is complete"). It breaks if the combined wealth falls below the nisab at any time in the year (*Kashshaf* 2/179); dropping to zero is the same. Complete at start and end but not in the middle: **no zakat**. Exchanging one money kind for another (cash → gold, gold → cash, cash → trade goods) is **not** a break; exchanging a nisab for something of a different kind is (*al-Mughni* 2/504 via [S21]). Sources: [S5a], [S6], [S21].

**D-45 New money and the due date.** New money from outside (salary, gift, inheritance) has its own hawl but counts toward the nisab at once (combining is in the nisab, not the hawl [S13]). So a small amount that arrives in Jumada is zakatable in Jumada next year even if alone it is below nisab. The user may pay it early with the main amount. Trade profit follows the original hawl. Gold bought with cash keeps the cash's lot dates. Sources: [S1], [S13], [S21].

---

## 4. Engine impact (plain words, no code)

| Question the calculator asks | Shafi'i | Hanbali |
|---|---|---|
| Which category, what percent? | `shafii.md` §4 | §2 table above (same mapping as Shafi'i) |
| When is the nisab checked? | every day, except trade (end) | **every day for all categories, on the combined total** |
| Are debts deducted? | no | **yes**, the full balance of every liability |
| Lots? | yes | **yes**, but lot flows are tracked on one pooled "money" series, so moving value between cash, gold, silver, trade and shares is a transfer, not new money |
| Combine categories? | no | **yes**, by parts for gold/silver and by value for the rest |
| Gold / silver nisab, default cash basis | 85 g / 595 g / gold | 85 g / 595 g / **lowest** |
| Worn jewelry zakatable? | no | no |
| *New:* `combined_nisab?` | – | true. Daily `parts(d)` = gold_g/85 + silver_g/595 + money(d)/N_cash; nisab met when `parts ≥ 1`. Category cards still show each category's share |
| *New:* `pooled_lots?` | – | true. Flows between zakatable categories cancel out. Gold/silver enter the pool at grams × price |
| *New:* `deduct_debts?` | – | true. On the due date, subtract the liabilities' balance (converted to family currency) from the combined value, before the nisab test and before 2.5%. Spread the reduction across due lots in proportion. Show a line "debts deducted (Hanbali)" |
| *New:* cash nisab basis `lowest` | – | N_cash = min(85 × gold price, 595 × silver price). Needs both prices; if only one is entered, use it and show "enter both prices for the Hanbali nisab" |

No new user settings are needed for the Hanbali rules.

---

## 5. Tests (examples with numbers)

Prices for all tests: gold 100 per gram (24k), silver 1.20 per gram. Gold nisab value = 8,500, silver nisab value = 714, Hanbali cash nisab (lowest) = **714**. "All year" means a full Hijri year with no dip.

- **T-B1 Cash nisab = lowest.** Cash 1,000 all year, no debts. Shafi'i (gold basis 8,500) → 0. Hanbali → **25**.
- **T-B2 Debts deducted.** Cash 10,000 all year, credit card 3,000 on the due date → 7,000 → **175**. Shafi'i → 250.
- **T-B3 Debt drops below nisab.** Cash 1,000 all year, loan 500 → 500 < 714 → **0**, with message "below nisab after debts".
- **T-B4 Deferred debt counts.** Cash 50,000 all year, mortgage balance 200,000 (mostly not yet due) → **0**. Shafi'i → 1,250.
- **T-B5 Gold + silver by parts.** 50 g pure gold (0.588) + 300 g silver (0.504) = 1.092 ≥ 1, all year → 2.5% × (5,000 + 360) = **134**. Shafi'i → 0.
- **T-B6 Gold + cash.** 40 g pure gold (0.471) + cash 400 (0.560) = 1.031, all year → 2.5% × (4,000 + 400) = **110**.
- **T-B7 Trade nisab every day.** Only asset: inventory 5,000 at hawl start, falls to 300 in month 6, back to 5,000 at hawl end. Hanbali: hawl broke → **0** now; new hawl from the day it rose back to ≥ 714. Shafi'i → 125.
- **T-B8 Cash → gold keeps the hawl.** Cash 10,000 from 1 Muharram 1447. On 1 Rajab 1447, 5,000 buys 50 g gold. On 1 Muharram 1448: 5,000 cash + 50 g × 100 = 10,000 → **250** due now. Shafi'i → 125 now, gold lot due 1 Rajab 1448.
- **T-B9 New money joins the nisab, own hawl.** 60 g pure gold (0.706) all year; 300 cash arrives on day 120 (0.420) → combined 1.126 from day 120. Hawl starts day 120. On its Hijri anniversary: 2.5% × (6,000 + 300) = **157.50**. Before that: 0 due.
- **T-B10 Worn jewelry.** 100 g 21k worn → **0** (same as Shafi'i).
- **T-B11 Trade intent.** Land inherited, then intent "trade": ❌. Car bought for personal use, intent changed to trade on X: ❌.
- **T-B12 Combined break.** Cash 800 + 10 g gold (combined 1.238) for 200 days, then cash drops to 100 for one day (0.258) → hawl breaks for all categories; new start the next day it is ≥ 1.

---

## 6. Questions for the team

| # | Question | Options | Recommendation | Why |
|---|---|---|---|---|
| Q1 | Mortgages and long loans wipe out zakat under D-09. Is that acceptable for the demo? | A) yes, follow the text · B) add a non-madhhab "only due within 12 months" option | **Decided: A** (2026-12-05) | It is the madhhab text ("due or deferred"). B is not Hanbali, and you asked for madhhab views only. Explain it in the "how we calculated it" table |
| Q2 | Check debts only on the due date, or every day of the hawl? | A) due date only · B) every day | **A** | No text found; A is simpler, and daily card balances are noisy |
| Q3 | Gift received with trade intent | A) ❌ like inheritance · B) ✅ (accepting a gift is "his act") | **Decided: B** (2026-12-05) | Per the Hanbali mu'tamad, goods acquired by the owner's own act (purchase, accepted gift) with trade intent are trade goods; only inheritance is excluded |
| Q4 | Two riwayas on receivables from an insolvent debtor | A) zakat for past years on collection (al-Jaziri's Hanbali note) · B) none | **A** (same as Shafi'i, no change) | A is the view al-Jaziri gives for the Hanbalis |
| Q5 | Accidental overpayment | carry forward · don't | **carry forward** (no change) | Early payment is valid (D-17); no text on accidental overpayment |
| Q6 | Modern assets with no classical text (pensions, long-term shares, crypto, HSA) | keep shared-spec rulings · research further | **keep shared-spec rulings** | The madhhab books have nothing on them; using the shared spec keeps all madhhabs consistent |

---

## 7. Assumptions, limits and sources

**Assumptions:**
- Only the Hanbali *mu'tamad* is used; no settings for other views.
- Paper money and crypto join the "parts" formula through the cash nisab (lowest basis).
- Debts are deducted on the due date only, spread across the due lots.
- Lot flows are tracked on one pooled money series (exchanges between money kinds keep their dates).
- Withdrawals still come from the newest lot first (same assumption as Shafi'i).

**Not supported:** same list as `SPEC.md` §12, plus: offsetting debts against surplus personal property first (discussed in *al-Mughni*); the small-shortfall tolerance in the nisab itself.

**Sources (classical Hanbali texts, and pages quoting them):**
- [S1] *Zad al-Mustaqni'* matn, in Sh. Khalid al-Mushayqih, *Sharh Zad al-Mustaqni'*, Kitab al-Zakat 2: https://audio.islamweb.net/audio/lectures/fulltext/347087
- [S2] *'Umdat al-Fiqh* (Ibn Qudamah), in Sh. Khalid al-Mushayqih's sharh (jewelry, 85 g / 595 g, debt): https://audio.islamweb.net/audio/Fulltxt.php?audioid=346513
- [S3] al-Qu'aymi, *al-Hawashi al-Sabighat 'ala Akhsar al-Mukhtasarat* (Ibn Balban), pp. 204–206: https://shamela.ws/book/139/199 , https://shamela.ws/book/139/200
- [S4] *al-Zawa'id 'ala Zad al-Mustaqni'*, p. 209: https://shamela.ws/book/808/213
- [S5] al-Jaziri, *al-Fiqh 'ala al-Madhahib al-Arba'a*, vol. 1, Hanbali footnotes: [S5a] p. 539 hawl: https://shamela.ws/book/9849/537 · [S5b] p. 540 debts: https://shamela.ws/book/9849/538 · [S5c] p. 548 receivables: https://shamela.ws/book/9849/546
- [S6] *Kashshaf al-Qina'* 2/179, quoted at https://islamqa.info/ar/answers/99381
- [S7] *Kashshaf al-Qina'* 2/234, quoted at https://islamqa.info/ar/answers/221758
- [S8] *al-Mughni* 2/633, quoted at https://islamqa.info/ar/answers/109896
- [S13] Combining in the nisab, not the hawl: https://islamqa.info/ar/answers/537539
- [S14] *al-Kafi* (Ibn Qudamah), two riwayas on combining gold and silver, quoted at https://islamqa.info/ar/answers/144734
- [S16] *al-Mughni* 2/336 (trade goods conditions; inheritance), quoted at https://islamqa.info/ar/answers/93126
- [S17] *Zad al-Mustaqni'* Bab Zakat al-'Urud, in Sh. Muhammad al-Mukhtar al-Shinqiti's sharh: https://audio.islamweb.net/audio/lectures/fulltext/339996
- [S18] *al-Rawd al-Murbi'* p. 211 (trade goods: nisab all hawl; valuation better for the poor), quoted at https://islamqa.info/ar/answers/285339
- [S20] *Zad* and *al-Mughni* 2/495 (early payment), quoted at https://islamqa.info/ar/answers/156121
- [S21] *al-Mughni* 2/504 (exchanging a nisab), quoted at https://islamqa.info/ar/answers/365421
- [S22] Nisab by pure content: https://islamqa.info/ar/answers/193553
- [S27] Sa'id al-Qahtani, *Zakat al-Athman* (parts vs value, from *al-Mughni* and *al-Furu'*): https://usul.ai/t/zakat-al-athman/21
