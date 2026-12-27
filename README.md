# Bank Imbang

A core banking simulator: a mobile app for customers and a website for bank staff, sharing one double-entry ledger.

**This is a simulation.** The bank is fictional and the money is fake. It copies how a bank's systems work, but it is not licensed, certified, or safe for real money. Never enter real personal or bank details.

## Status

Phases 1 and 2 of 9 are built.

- **Design:** shared theme, navigation, and three languages in both apps.
- **Ledger:** double-entry journals, balances, holds, reversals, and book checks, all inside Postgres. It has no screens yet.
- **Sandboxes:** each visitor gets a private copy of a bank with 30 customers and 90 days of activity, deleted after 24 hours.

On the staff website you can start a sandbox, choose a role, create a code for the customer app, and start over. The customer app cannot join a sandbox yet.

## Run it

You need Node.js 22 or newer, pnpm, Flutter 3.50 or newer, and Chrome.

```
pnpm install
# copy the three .env.example files and fill them in (here, apps/staff, apps/mobile)
pnpm db:push        # create the database in your development project
pnpm demo:template  # build the bank that sandboxes are copied from
pnpm staff     # staff website at http://localhost:3100
pnpm mobile    # customer app in Chrome
```

The design preview exists only in development: `/preview` on the staff website, and Profil > Pratinjau desain in the customer app.

## Check it

```
pnpm check     # typecheck, lint, and tests for both apps, run in parallel
pnpm test:e2e  # browser tests for the staff website
pnpm test:ledger  # database tests against the development project
pnpm tokens    # rebuild both themes after editing design/tokens.json
```

## Fonts

Public Sans and Noto Sans SC are used under the SIL Open Font License 1.1.
