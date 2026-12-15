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

## Individual improvement round: Zakat

Our hackathon team built the Zakat feature in Sure (baseline [`7b2516c9e`](https://github.com/marabehemran/sure-zakat/commit/7b2516c9e0f4f51252c208604e770cf3653fc856)). This branch is my individual work on it. The goal was to make the existing feature trustworthy and easy to understand, not bigger.

| What was weak | What I changed | Why it matters |
|---|---|---|
| A missing metal price looked like "no zakat". | Zero and "unavailable" are separate. Prices can update automatically (Metals.Dev). ([`6fdb38f79`](https://github.com/marabehemran/sure-zakat/commit/6fdb38f796d9c2e7793b080373934aa9d73ad2f8)) | Missing input never reads as "nothing owed". |
| A missing exchange rate counted as zero and could hide zakat already owed. | A missing rate is unknown, never zero; other categories still show a subtotal; the warning names the currency and dates. ([`d78748e1d`](https://github.com/marabehemran/sure-zakat/commit/d78748e1d53326b091e51fb4333df29faa2d68e9)) | Foreign accounts cannot hide a debt. |
| Each renewal moved the zakat date one day later. | Renewals keep the original Hijri anniversary. ([`0b5855c51`](https://github.com/marabehemran/sure-zakat/commit/0b5855c5156be9f55bb4d28385db3af281ca7692)) | Due dates stay right every year. |
| A pending payment already reduced the remaining zakat. | Only settled payments count. ([`280c1d822`](https://github.com/marabehemran/sure-zakat/commit/280c1d822723b1be1a7b8ee328907a90144c3d58)) | "Remaining" is not lowered too early. |
| Renaming the Zakat category made payments disappear. | Payments follow a category role, not its name. ([`c4bcc1d39`](https://github.com/marabehemran/sure-zakat/commit/c4bcc1d39fb4c809f7c6a38e4a99922e2354ef65)) | Payment history survives renames. |
| For wealth older than the 3-year window, the due date moved every day. | It is fixed on the user's own date, or labelled an estimate. ([`7a64b7048`](https://github.com/marabehemran/sure-zakat/commit/7a64b7048d75e72cc6d0ded8c42c1ce9511c161f)) | The date is stable between visits. |
| In automatic price mode the page opened with metal prices; the totals gave no plain answer. | The page answers: how much do I owe, why, and what do I do next. ([`e2de2c2a7`](https://github.com/marabehemran/sure-zakat/commit/e2de2c2a7050a96a224fcdf5f92d8ad6ac9984db)) | The result is clear without reading every table. |
| A correction to a debt owed to you was shown as money collected; phones had no link to Zakat. | The alert only reports the drop; the user menu links to Zakat. ([`551c65946`](https://github.com/marabehemran/sure-zakat/commit/551c65946046dec08c48f4ed719df240b598a38d)) | No unproven claims; works on phones. |
| For Shafi'i, cash and trade goods had separate nisab checks with no source. | They complete each other's nisab, with sources. ([`c3d4cba54`](https://github.com/marabehemran/sure-zakat/commit/c3d4cba5451166ea5f958a5a16e257e8b389c1f6)) | A sourced rule; a common case is no longer missed. |
| A rate gap hid the years already completed before it. For Hanbali, gold or silver from outside was added to older money's hawl. | Years completed before a gap stay as a subtotal, never as the total. New weighed metal from outside starts its own hawl. (this commit: `fix(zakat): keep known obligations through gaps…`) | Owed years stay visible; metal is due on its own date. |

### How it fits in Sure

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

- `Zakat::Calculator` reads the user's accounts, daily balances, exchange rates and settled Zakat payments (`Zakat::Payments`).
- `Zakat::Madhhab` holds the school rules (Shafi'i, Hanbali), `Zakat::HawlTracker` the lunar years, `Zakat::MetalPrices` the prices. `Zakat::Result` feeds the page.
- No zakat result is stored, only settings. It is computed on each visit, so edits and imports show up after Sure syncs.

### Decisions and known limits

- Current metal prices apply to past years.
- Only the last 3 Hijri years are checked.
- Money is tracked per category, so unrelated same-day money between accounts can cancel out.
- Hanbali: gold or silver that arrives on the same day as an unrelated net cash outflow is read as bought with that cash. If its account balance differs from its weighed value, the difference is added to the older money instead of starting its own hawl.
- Some rulings still need a scholar's confirmation ([limits](docs/zakat.md#limits-and-what-is-not-supported)).
- I also explored a dated gold and silver ownership ledger, but my tests found open attribution errors, so I left it out of this submission.

### How to view it

Sign in and open `/zakat` (sidebar; on phones, the user menu). Tests:

```sh
DISABLE_PARALLELIZATION=true bin/rails test test/models/zakat test/integration/zakat test/controllers/zakats_controller_test.rb
```

Docs: [`docs/zakat.md`](docs/zakat.md), [`docs/zakat/SPEC.md`](docs/zakat/SPEC.md), [`docs/zakat/DECISIONS.md`](docs/zakat/DECISIONS.md).

AI assistants were used, as the hackathon rules allow.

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
