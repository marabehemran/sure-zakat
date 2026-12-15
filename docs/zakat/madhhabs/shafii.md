# Zakat feature: madhhab spec — Shafi'i

Status: **approved and built (v1).** Code: `Zakat::Madhhab::Shafii` (`app/models/zakat/madhhab/shafii.rb`).

Read the shared [`../SPEC.md`](../SPEC.md) first. This file holds only the Shafi'i rulings. Engine, data model, UI, Hijri calendar, FX and permissions are in `SPEC.md`. Section numbers match `SPEC.md`, so "spec §4.7" means §4.7 here for the ruling and §4.7 in `SPEC.md` for the shared subtype list.

The Arabic, human-readable version of the same decisions is `spec-shafii.md` in the project files. If the two disagree, ask before you build.

---

## 2. Core Shafi'i rules (constants)

| Rule | Value / behavior | Source |
|---|---|---|
| Rate | 2.5% | Abu Dawud 1573 |
| Hawl | 1 **Hijri** year. Compute the due date as the same Hijri day and month in the next Hijri year (354–355 days) | Abu Dawud 1573 |
| Gold nisab | **85 g** of 24k gold | Jordan Iftaa 226525 |
| Silver nisab | 595 g | Abu Dawud 1573 |
| Cash nisab | 85 g × gold price per gram (**default**). The user can switch to 595 g × silver price | Jordan Iftaa 226525; SeekersGuidance (Badhib) |
| Nisab during hawl: cash, gold, silver, investment shares | Must stay **≥ nisab every day**. One day below breaks the hawl | NZF (Shafi'i/Hanbali position) |
| Nisab during hawl: trade goods | Checked **at the end of the hawl only** | Jordan Iftaa 226278 (Tuhfat al-Muhtaj) |
| Debts owed by the user | **Not deducted**, even if larger than the assets. Show them in the explanation table marked "not deducted (Shafi'i)" | al-Jaziri, *al-Fiqh ʿala al-Madhahib al-Arbaʿa*, vol. 1 |
| New money during the hawl | Starts **its own hawl** (lot tracking, `SPEC.md` §6.4) | Jordan Iftaa 226278; SeekersGuidance |
| Worn, permissible jewelry | Exempt. Hoarded or impermissible jewelry is zakatable | al-Jaziri, vol. 1 |
| Combining categories | **Cash and trade goods complete each other's nisab** (see §3.1). Gold, silver and shares are not combined: each has its own nisab. Every category keeps its own hawl. Accounts inside one category are summed | Islamweb 7609; Dar al-Ifta 19754 (owner decision, 2026-12-15, DECISIONS R10) |
| Early payment | Allowed. "Pay everything now" counts as valid early payment | SeekersGuidance (Shafi'i) |

## 3. Nisab check per category

| Category | Nisab check |
|---|---|
| `cash`, `gold`, `silver`, `shares` | every day |
| `trade` | end of hawl |

### 3.1 Cash and trade goods share the nisab (owner, 2026-12-15)

Supersedes the earlier "no combining" rule, whose only source was a project decision.

- Cash and trade goods complete each other's nisab. The value compared with the nisab is **cash + trade**.
- Each category still owes zakat **only on its own amount**, and keeps its own hawl, lots and due dates.
- The timing of each check does not change: cash is checked **every day** (cash + trade that day); trade goods are checked **at the end of their hawl** (trade + cash on that day).
- Gold, silver and long-term shares are **not** combined with anything.
- Missing data never hides a known obligation. If a category meets the nisab alone, an unknown value in the other category does not block it. If it needs the other category and that value is unknown (for example, no exchange rate), the result is **unavailable**, never zero, and the warning names the missing currency.
- The page shows "Counted together with … for the nisab" on the cash and trade cards when both exist.

Example: nisab 33,817. Cash 20,000 and inventory 20,000, both held for a full hawl. Before: 0 due (each below nisab alone). Now: 40,000 ≥ 33,817, so 2.5% × 20,000 = 500 on each, **1,000 due**.

Engine: `Zakat::Madhhab::Shafii#nisab_partners(category)`; the calculator passes the joint values to `Zakat::HawlTracker` as `nisab_values`.

---

## 4. Account rulings (Shafi'i)

Legend: ✅ zakatable · ❌ exempt · ⚙️ depends on a user setting · ➖ liability, shown but not deducted.

### 4.1 Depository → `cash`
- `cash`, `checking`, `savings`, `money_market`, `cd`: ✅ 100%. A CD is zakatable every year (Jordan Iftaa 228226).
- `hsa`: ⚙️ `withdrawable` (default false) true → ✅ at `zakatable_percent` (default 100%); false → ❌.

### 4.2 Investment
- `brokerage`: ⚙️ `intent`:
  - `trade` → `trade` category, 100% of market value.
  - `long_term` (**default**) → `shares` category, 100% of market value. If `company_zakatable_percent` is set, use that percent instead (IIFA resolution 28; Jordan Iftaa 226661, 228671).
- `cash_management`: ✅ 100% → `cash`.
- All retirement and education subtypes (`401k`, `roth_401k`, `403b`, `457b`, `tsp`, `ira`, `roth_ira`, `sep_ira`, `simple_ira`, `isa`, `lisa`, `sipp`, `workplace_pension_uk`, `tfsa`, `rrsp`, `fhsa`, `rdsp`, `dpsp`, `prpp`, `lira`, `rrif`, `lif`, `lrif`, `prif`, `rlif`, `529_plan`, `resp`, `ugma`, `utma`): ⚙️ `withdrawable` (**default false**). False → ❌ (incomplete ownership). True → ✅ `cash` at `zakatable_percent` (default 100%; the user lowers it for tax and penalties). Source: Jordan Iftaa 228649.
- **Other investment subtypes, mapped by their nature** (decided during the build, see `docs/zakat.md`):
  - share-like (mutual fund, stocks, ETFs, angel) → `shares`, like a long-term brokerage;
  - deposit-like (FD, RD, bonds, NSC, KVP, POMIS, SCSS) → `cash`, 100%;
  - gold-like (`gold`, `gold_etf`, `gold_mf`, `sgb`) → `gold`;
  - types whose nature is unclear (PPF, EPF, NPS, life insurance, PEA, pillar 3a, ...) → treated as locked, like retirement, unless marked withdrawable.

### 4.3 Crypto → `cash`
- `wallet`, `exchange`: ✅ 100% of market value. Crypto is treated as currency (SeekersGuidance, Shafi'i).

### 4.4 Property
- Residential (`single_family_home`, `multi_family_home`, `condominium`, `townhouse`, `apartment`, `second_home`): ❌
- `investment_property`, `commercial`: ❌ on the property's value. Rent lands in bank accounts and is counted there.
- `agri_land`: ❌ (crop zakat is out of scope).
- `plot`, **and any property subtype**: apply the trade-intent rules in §4.6.

### 4.5 Vehicle
Default ❌ (personal use). Apply the trade-intent rules in §4.6. A work vehicle that earns income (taxi, truck, rental) stays ❌; its income is counted in cash.

### 4.6 Trade-intent rules (property and vehicle)

Settings are listed in `SPEC.md` §4.6.

| Case | Result |
|---|---|
| `purchase` + `intent: trade` | ✅ `trade`. The hawl starts on the account's first balance date, or the user's hawl date |
| `inheritance` or `gift` | ❌ even with trade intent (no exchange) |
| `purchase` + `intent: personal` (default) | ❌ |
| trade → personal on date X | Zakatable until X−1. From X: ❌ and the hawl breaks |
| personal → trade on date X | Stays ❌. Show a note: "becomes trade goods only once sold and replaced with goods bought for trade" |

A blank `acquisition_method` counts as `purchase`.

### 4.7 OtherAsset rulings
The subtype list and extra settings are in `SPEC.md` §4.7.

| Subtype | Ruling | Category |
|---|---|---|
| `gold_savings` | ✅ | `gold` |
| `silver_savings` | ✅ | `silver` |
| `worn_jewelry` | ❌ | – |
| `hoarded_jewelry` | ✅ | `gold` |
| `collectibles` | ❌ | – |
| `receivable` | ⚙️ `debtor_status: solvent` (default) → ✅ `cash` every year. `insolvent` → ❌ now, and when the balance drops show an alert: "if you received this money, zakat for past years may be due on it; if it was a correction or write-off, nothing to do" | `cash` |
| `inventory` | ✅ market value at end of hawl | `trade` |
| none (legacy) | ⚙️ `zakatable_percent`, **default ❌** until the user picks a subtype or a percent; with a percent → `cash` | – |

Jewelry is exempt by default. Hoarded jewelry is set by hand with the subtype.

### 4.8 Liabilities ➖
`CreditCard`, all `Loan` subtypes, and `OtherLiability` are shown in the table and **never deducted**.

---

## 8. Answers to the madhhab interface (`SPEC.md` §8)

| Question | Shafi'i |
|---|---|
| `key` | `"shafii"` |
| `category_for` / `percent_for` / `ruling_for` | §4 above |
| `nisab_rule(category)` | `:every_day` for `cash`, `gold`, `silver`, `shares`; `:end_of_hawl` for `trade` |
| `nisab_grams` | gold 85, silver 595 |
| default `nisab_basis` | `gold` |
| `rate` | 0.025 |
| `deduct_debts?` | false |
| `lots?` | true |
| `nisab_partners(category)` | `[:trade]` for `cash`, `[:cash]` for `trade`, none otherwise (§3.1) |
| Combine categories (`combined_nisab?`) | no (only the cash and trade nisab is shared) |

---

## 11. Shafi'i ruling tests

Numbers continue the shared list in `SPEC.md` §11.

1. Below nisab → no zakat.
3. Above nisab all year → 2.5%.
4. Dropped below nisab mid-year → hawl breaks and restarts.
5. Lots: salary mid-year gets its own due date. A withdrawal reduces the newest lot first.
6. Debts are not deducted.
7. No combining of cash with gold, silver or shares: cash below nisab + gold below nisab → 0, even if the sum is above.
7b. Cash and trade goods share the nisab (§3.1), nisab 8,500: cash 5,000 + inventory 5,000 for a year → 250 (125 each); cash 5,000 + inventory 3,000 → 0, 500 short; different start dates → each due on its own date; a dip of the joint value breaks the cash hawl, while trade is judged at its own hawl end; an unknown partner value only blocks a category that needs it, and then the result is unavailable, not zero.
8. House and personal car → 0. Long-term shares 100%, or `company_zakatable_percent` when set.
9. Locked retirement → 0. Withdrawable → `zakatable_percent`.
13. Worn jewelry → 0. 100 g of 21k gold = 87.5 g pure → above nisab.
14. Receivable: solvent counts, insolvent doesn't.
15. Trade inventory: below nisab mid-year and above at hawl end → zakatable.
16. Trade intent: car or land bought for trade ✅; inherited ❌; trade→personal stops on the date; personal→trade stays ❌.

---

## 12. Assumptions and sources (copy into `docs/zakat.md`)

**Assumptions (Shafi'i):**
- Crypto is treated as cash.
- The gold nisab is 85 g (the Shafi'i *al-Fiqh al-Manhaji* cites 96 g).
- An HSA is not withdrawable by default.
- Investment subtypes are mapped by their nature (§4.2).
- Cash and trade goods complete each other's nisab (§3.1).

**Known limits (not implemented):**
- Goods bought with cash that had already reached the nisab should continue that cash's hawl (https://dorar.net/feqhia/2180). The app starts a new hawl for the goods.
- Not yet confirmed by a scholar: combining paper money with gold for Shafi'i, counting 100% of long-term shares, and treating crypto as cash.

**Sources:**
- Abu Dawud 1573: https://sunnah.com/abudawud:1573
- al-Jaziri, vol. 1 (debts, jewelry, receivables): https://shamela.ws/book/9849/538 , https://shamela.ws/book/9849/545
- Jordan Iftaa (Shafi'i):
  - nisab of gold (226525): https://islamqa.org/shafii/darul-iftaa-jordan/226525/sharia-basis-for-nissab-of-gold-and-its-assessment-in-modern-weights/
  - paper money = gold/silver (228780): https://islamqa.org/shafii/darul-iftaa-jordan/228780/paper-currency-takes-the-rulings-of-gold-and-silver/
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
- Islamweb 7609, Shafi'i valuation of trade goods (the nisab counts cash or other goods joined to them): https://www.islamweb.net/ar/fatwa/7609/%D9%83%D9%8A%D9%81%D9%8A%D8%A9-%D8%AA%D9%82%D9%88%D9%8A%D9%85-%D8%B9%D8%B1%D9%88%D8%B6-%D8%A7%D9%84%D8%AA%D8%AC%D8%A7%D8%B1%D8%A9-%D9%81%D9%8A-%D8%A7%D9%84%D9%85%D8%B0%D9%87%D8%A8-%D8%A7%D9%84%D8%B4%D8%A7%D9%81%D8%B9%D9%8A
- Dar al-Ifta 19754, cash and trade goods are combined (stated as consensus): https://dar-alifta.org/ar/fatwa/details/19754
- Dorar, goods bought with cash continue its hawl (known limit): https://dorar.net/feqhia/2180
- NZF, fluctuations during the hawl: https://nzf.org.uk/knowledge/are-the-fluctuations-in-net-wealth-throughout-the-year-taken-into-consideration-for-zakat-payment/
