# Zakat in Sure: my individual improvement round

Zakat is the yearly 2.5% that Muslims owe on savings held for a full lunar year. Our hackathon team built the Zakat page in Sure (baseline [`7b2516c9e`](https://github.com/marabehemran/sure-zakat/commit/7b2516c9e0f4f51252c208604e770cf3653fc856)). This branch is my individual work: making it trustworthy and easy to understand, not bigger.

The page now answers three questions: how much do I owe, why, and what do I do next.

<p>
<img src="docs/zakat/images/summary.png" width="540" alt="The Zakat page: 3,000 shekels left to pay, from 5,000 due and 2,000 already paid, with a button to record a payment">
<img src="docs/zakat/images/phone.png" width="208" alt="The same page on a phone">
</p>

## The three changes that matter most

1. **Payments no longer disappear.** The app found zakat payments by the category's name, so renaming it made the page ask for money already paid. Payments now follow a fixed role. In the screenshot the category is called "Annual Giving" and the 2,000 still counts.
2. **Missing information never looks like "no zakat".** Without a gold price or an exchange rate, the page could show zero. It now says what is missing and shows only what it knows.
3. **Due dates stay right.** Each renewal moved the date one day later. Renewals now keep the original Hijri date.

What the page says when the gold price is missing:

<img src="docs/zakat/images/missing-price.png" width="560" alt="Alert: Zakat cannot be calculated yet. Enter today's gold price per gram to calculate the total.">

<details>
<summary><b>Why this amount?</b> Every figure is explained (screenshot)</summary>

<img src="docs/zakat/images/why.png" width="640" alt="The Cash card: two completed years of 100,000 shekels, 2,500 zakat each, add up to the 5,000 due, with dates in both calendars">

</details>

<details>
<summary>The page before the redesign, with the same account (screenshot)</summary>

This is an earlier state of this branch. It opened with metal prices, and the early payment estimate looked like another amount to pay.

<img src="docs/zakat/images/before-redesign.png" width="800" alt="The earlier page: a metal price box first, then three equal cards, then an early payment estimate of 2,450 shekels">

</details>

<details>
<summary><b>All changes, with reasons and commits</b></summary>

| What was weak | What I changed | Why it matters |
|---|---|---|
| A missing metal price looked like "no zakat". | Zero and "unavailable" are separate, and prices can update automatically (Metals.Dev). ([`6fdb38f79`](https://github.com/marabehemran/sure-zakat/commit/6fdb38f796d9c2e7793b080373934aa9d73ad2f8)) | Missing input never reads as "nothing owed". |
| A missing exchange rate counted as zero and could hide zakat owed. | A missing rate is unknown, other categories show a subtotal, and the warning names the currency and dates. ([`d78748e1d`](https://github.com/marabehemran/sure-zakat/commit/d78748e1d53326b091e51fb4333df29faa2d68e9)) | Foreign accounts cannot hide a debt. |
| Each renewal moved the zakat date one day later. | Renewals keep the original Hijri anniversary. ([`0b5855c51`](https://github.com/marabehemran/sure-zakat/commit/0b5855c5156be9f55bb4d28385db3af281ca7692)) | Due dates stay right every year. |
| A pending payment already reduced the remaining zakat. | Only settled payments count. ([`280c1d822`](https://github.com/marabehemran/sure-zakat/commit/280c1d822723b1be1a7b8ee328907a90144c3d58)) | "Remaining" is not lowered too early. |
| Renaming the Zakat category made payments disappear. | Payments follow a category role, not its name. ([`c4bcc1d39`](https://github.com/marabehemran/sure-zakat/commit/c4bcc1d39fb4c809f7c6a38e4a99922e2354ef65)) | Payment history survives renames. |
| For wealth older than the 3-year window, the due date moved daily. | It is fixed on the user's own date, or labelled an estimate. ([`7a64b7048`](https://github.com/marabehemran/sure-zakat/commit/7a64b7048d75e72cc6d0ded8c42c1ce9511c161f)) | A known start date no longer moves; an unknown one is marked as an estimate. |
| In automatic price mode the page opened with prices, and the totals gave no plain answer. | The page answers how much I owe, why, and what to do next. ([`e2de2c2a7`](https://github.com/marabehemran/sure-zakat/commit/e2de2c2a7050a96a224fcdf5f92d8ad6ac9984db)) | The result is clear without reading tables. |
| A correction to a debt owed to you showed as money collected, and phones had no Zakat link. | The alert only reports the drop, and the user menu links to Zakat. ([`551c65946`](https://github.com/marabehemran/sure-zakat/commit/551c65946046dec08c48f4ed719df240b598a38d)) | No unproven claims; works on phones. |
| Shafi'i cash and trade goods had separate, unsourced nisab checks. | They complete each other's nisab, with sources. ([`c3d4cba54`](https://github.com/marabehemran/sure-zakat/commit/c3d4cba5451166ea5f958a5a16e257e8b389c1f6)) | A common case is no longer missed. |
| A rate gap hid years already owed, and new Hanbali gold could join older money's hawl. | Years completed before a gap stay as a subtotal, and gold from outside gets its own hawl. ([`d86eb43e5`](https://github.com/marabehemran/sure-zakat/commit/d86eb43e572214e7677f5b0d518ac9a9b1d1d706)) | Owed years stay visible, and each asset is due on its own date. |
| Weighed gold with no price, or leaving the Hanbali pool, was valued at its book balance. | Weighed metal needs its price, and it enters and leaves the pool at its weighed value. ([`95bca809a`](https://github.com/marabehemran/sure-zakat/commit/95bca809a9b6119191dab5dc45d5fea9d223574a)) | A book balance never stands in for the value of a weight. |
| One failed price request left the page without prices for 12 hours. | Prices are still requested every 12 hours but stay valid for 36. ([`723bbed0e`](https://github.com/marabehemran/sure-zakat/commit/723bbed0ec5589a84557b15ad974bb24ddea9dc1)) | One failed request no longer stops the page. |

</details>

## How it fits in Sure

```mermaid
flowchart LR
  A["Accounts"] --> C["Zakat::Calculator"]
  B["Daily balances"] --> C
  X["Exchange rates"] --> C
  T["Transactions"] --> P["Zakat::Payments"] --> C
  M["Zakat::MetalPrices"] --> C
  S["Zakat::Madhhab (school rules)"] --> C
  C <--> H["Zakat::HawlTracker (lunar years)"]
  C --> R["Zakat::Result"] --> V["/zakat page"]
```

- `Zakat::Calculator` reads accounts, daily balances, exchange rates and settled Zakat payments (`Zakat::Payments`).
- `Zakat::Madhhab` holds school rules (Shafi'i, Hanbali), `Zakat::HawlTracker` lunar years, `Zakat::MetalPrices` prices; `Zakat::Result` feeds the page.
- Only settings are stored; results are computed on each visit, so edits and imports show up after Sure syncs.

## Decisions and known limits

- Current metal prices apply to past years.
- Only the last 3 Hijri years are checked.
- Money is tracked per category, so unrelated same-day money between accounts can cancel out.
- Hanbali: metal from outside that arrives with an unrelated net cash outflow is read as a purchase, so any gap between its balance and weighed value goes to the older money.
- Some rulings still need a scholar's confirmation ([limits](docs/zakat.md#limits-and-what-is-not-supported)).
- I explored a dated gold and silver ownership ledger; my tests found attribution errors, so it is not included.

## How to view it

Sign in and open `/zakat` (sidebar; on phones, the user menu). Tests:

```sh
DISABLE_PARALLELIZATION=true bin/rails test test/models/zakat test/integration/zakat test/controllers/zakats_controller_test.rb
```

Docs: [`docs/zakat.md`](docs/zakat.md), [`docs/zakat/SPEC.md`](docs/zakat/SPEC.md), [`docs/zakat/DECISIONS.md`](docs/zakat/DECISIONS.md).

AI assistants were used, as the hackathon rules allow.

---

The original Sure README follows.

[![Ask DeepWiki](https://img.shields.io/badge/Ask-DeepWiki-blue)](https://deepwiki.com/we-promise/sure)
[![View performance data on Skylight](https://badges.skylight.io/typical/s6PEZSKwcklL.svg)](https://oss.skylight.io/app/applications/s6PEZSKwcklL)
[![Dosu](https://raw.githubusercontent.com/dosu-ai/assets/main/dosu-badge.svg)](https://app.dosu.dev/a72bdcfd-15f5-4edc-bd85-ea0daa6c3adc/ask)
[![Pipelock Security Scan](https://github.com/we-promise/sure/actions/workflows/pipelock.yml/badge.svg)](https://github.com/we-promise/sure/actions/workflows/pipelock.yml)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/we-promise/sure/main/docs/screenshots/dashboard-dark.webp">
  <img alt="The Sure dashboard in two columns (cashflow, net worth, spending and outflows) beside the AI assistant answering a question about savings" src="https://raw.githubusercontent.com/we-promise/sure/main/docs/screenshots/dashboard-light.webp">
</picture>

<p align="center">
  <!-- Keep these links. Translations will automatically update with the README. -->
  <a href="https://readme-i18n.com/de/we-promise/sure">Deutsch</a> | 
  <a href="https://readme-i18n.com/es/we-promise/sure">Español</a> | 
  <a href="https://readme-i18n.com/fr/we-promise/sure">Français</a> | 
  <a href="https://readme-i18n.com/ja/we-promise/sure">日本語</a> | 
  <a href="https://readme-i18n.com/ko/we-promise/sure">한국어</a> | 
  <a href="https://readme-i18n.com/pt/we-promise/sure">Português</a> | 
  <a href="https://readme-i18n.com/ru/we-promise/sure">Русский</a> | 
  <a href="https://readme-i18n.com/zh/we-promise/sure">中文</a>
</p>

# Sure: The personal finance app for everyone

<b>Get
involved: [Discord](https://discord.gg/36ZGBsxYEK) • [Website](https://sure.am) • [Issues](https://github.com/we-promise/sure/issues)</b>

> [!IMPORTANT]
> This repository is a community fork of the now-abandoned Maybe Finance project. <br />
> Learn more in their [final release](https://github.com/maybe-finance/maybe/releases/tag/v0.6.0) doc.

## Backstory

The [Maybe Finance](https://github.com/maybe-finance/maybe) (archived/abandoned repo) team spent most of 2021–2022 building a full-featured personal finance and wealth management app. It even included an “Ask an Advisor” feature that connected users with a real CFP/CFA — all included with your subscription.

The business end of things didn't work out, and so they stopped developing the app in mid-2023.

After spending nearly $1 million on development (employees, contractors, data providers, infra, etc.), the team open-sourced the app. Their goal was to let users self-host it for free — and eventually launch a hosted version for a small fee.

They actually did launch that hosted version … briefly.

That also didn’t work out — at least not as a sustainable B2C business — so now here we are: hosting a community-maintained fork to keep the codebase alive and see where this can go next.

Join us!

## Hosting Sure

Sure is a fully working personal finance app that can be [self hosted with Docker](docs/hosting/docker.md).
Sure can be accessed from a browser, the macOS desktop app, the mobile app, API
clients, and LLM agents. See [Sure Clients](docs/clients.md) for an overview.

## Forking and Attribution

This repo is a community fork of the archived Maybe Finance repo.
You’re free to fork it under the AGPLv3 license — but we’d love it if you stuck around and contributed here instead.

To stay compliant and avoid trademark issues:

- Be sure to include the original [AGPLv3 license](https://github.com/maybe-finance/maybe/blob/main/LICENSE) and clearly state in your README that your fork is based on Maybe Finance but is **not affiliated with or endorsed by** Maybe Finance Inc.
- "Maybe" is a trademark of Maybe Finance Inc. and therefore, use of it is NOT allowed in forked repositories (or the logo)

## Performance Issues

With data-heavy apps, inevitably, there are performance issues. We've set up a public dashboard showing the problematic requests seen on the demo site, along with the stacktraces to help debug them.

[https://www.skylight.io/app/applications/s6PEZSKwcklL/recent/6h/endpoints](https://oss.skylight.io/app/applications/s6PEZSKwcklL/recent/6h/endpoints)

Any contributions that help improve performance are very much welcome.

## Local Development Setup

**If you are trying to _self-host_ the app, [read this guide to get started](docs/hosting/docker.md).**

The instructions below are for developers to get started with contributing to the app.

### Requirements

- See `.ruby-version` file for required Ruby version
- PostgreSQL >9.3 (latest stable version recommended)
- Redis > 5.4 (latest stable version recommended)

### Getting Started
```sh
cd sure
cp .env.local.example .env.local
bin/setup
bin/dev

# Optionally, load demo data
rake demo_data:default
```

Visit http://localhost:3000 to view the app.

If you loaded the optional demo data, log in with these credentials:

- Email: `user@example.com`
- Password: `Password1!`

For further instructions, see guides below.

### Setup Guides

- [Mac dev setup](https://github.com/we-promise/sure/wiki/Mac-Dev-Setup-Guide)
- [Linux dev setup](https://github.com/we-promise/sure/wiki/Linux-Dev-Setup-Guide)
- [Windows dev setup](https://github.com/we-promise/sure/wiki/Windows-Dev-Setup-Guide)
- Dev containers - visit [this guide](https://code.visualstudio.com/docs/devcontainers/containers)

### One-click Install

Render expects each button target branch to have a `render.yaml` at the repository root. The branch-ready Blueprint files live in `branches/<branch-name>/render.yaml` in a separate repo and can be copied to each corresponding branch root.

| Option | What it deploys | `latest` | `stable` |
| --- | --- | --- | --- |
| **Sure - No AI** | Sure web, Sidekiq worker, Render Postgres, and Render Key Value. AI tokens are intentionally blank. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-no-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-no-ai) |
| **Sure - Simple AI** | Sure with OpenAI-backed AI settings, pgvector-ready Postgres, Sidekiq, and Render Key Value. Render prompts for the OpenAI token. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-simple-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-simple-ai) |
| **Sure - External AI** | Sure with external assistant settings plus AlphaClaw, which manages the OpenClaw gateway on Render. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-external-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-external-ai) |

[![Run on PikaPods](https://www.pikapods.com/static/run-button.svg)](https://www.pikapods.com/pods?run=sure)

[![Deploy on Hostim](https://hostim.dev/img/deploy-button.svg)](https://console.hostim.dev/dashboard?preview=1&modal=1&template=sure)

## License and Trademarks

Maybe and Sure are both distributed under
an [AGPLv3 license](https://github.com/we-promise/sure/blob/main/LICENSE).
- "Maybe" is a trademark of Maybe Finance, Inc.
- "Sure" is not, and refers to this community fork.
