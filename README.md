# Bank Imbang

A core banking simulator: a mobile app for customers and a website for bank staff, sharing one double-entry ledger.

**This is a simulation.** The bank is fictional and the money is fake. It copies how a bank's systems work, but it is not licensed, certified, or safe for real money. Never enter real personal or bank details.

## Status

Phase 1 of 9 is built: the shared design, navigation, three languages, and anonymous sign-in. No banking features exist yet.

## Run it

You need Node.js 22 or newer, pnpm, Flutter 3.50 or newer, and Chrome.

```
pnpm install
# copy the three .env.example files and fill them in (here, apps/staff, apps/mobile)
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
