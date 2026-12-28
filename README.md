# Bank Imbang

A core banking simulator: a mobile app for customers and a website for bank staff, sharing one double-entry ledger.

**This is a simulation.** The bank is fictional and the money is fake. It copies how a bank's systems work, but it is not licensed, certified, or safe for real money. Never enter real personal or bank details.

## Status

Phases 1 to 4 of 9 are built.

- **Ledger:** double-entry journals, balances, holds, reversals, and book checks, all inside Postgres.
- **Sandboxes:** each visitor gets a private copy of a bank with 30 customers and 90 days of activity, deleted after 24 hours.
- **Customer app** (web and Android): balances, activity, transfers with a PIN, receipts, live notifications, and opening an account for an invented person.
- **Staff website:** customers, counter, cash drawers and vault, live approvals, journals, and the trial balance. Each role sees its own work, and the database refuses everything else.

## The Rp50 million story

Open `/demo` on the staff website while the customer app runs on port 5000. It shows both next to each other, in the same bank:

1. Budi sends Rp50.000.000 on the phone. The money is put on hold, because a supervisor must approve transfers from Rp25 million.
2. The request appears on the staff website by itself. The supervisor approves it, and every rule is checked again.
3. The phone says that the money arrived, and the slip shows the debit and the credit behind it.

## A lost connection never sends money twice

Every transfer has a key that the app saves on the device before it sends anything. When no answer comes, the app does not guess and does not offer to send again. It asks the server to settle that key:

- The transfer arrived: the server returns its result.
- It did not: the server uses up the key, so the request can never move money, even if it arrives later.

Only then can another transfer start, also after closing the app. The database tests race both sides against each other, and `pnpm test:android` switches on airplane mode in the middle of a real transfer.

## Run it

You need Node.js 22 or newer, pnpm, Flutter 3.50 or newer, and Chrome.

```
pnpm install
# copy the three .env.example files and fill them in (here, apps/staff, apps/mobile)
pnpm db:push        # create the database in your development project
pnpm demo:template  # build the bank that sandboxes are copied from
pnpm staff          # staff website at http://localhost:3100
pnpm mobile         # customer app in Chrome
pnpm mobile:serve   # or serve it on port 5000, which /demo uses
```

The design preview exists only in development: `/preview` on the staff website, and Profil > Pratinjau desain in the customer app.

## Check it

```
pnpm check     # typecheck, lint, and tests for both apps, run in parallel
pnpm test:e2e  # browser tests for the staff website
pnpm test:ledger  # database tests against the development project
pnpm test:android # the lost connection test, on a connected phone or emulator
pnpm tokens    # rebuild both themes after editing design/tokens.json
```

## Fonts

Public Sans and Noto Sans SC are used under the SIL Open Font License 1.1.
