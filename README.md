# Bank Imbang

A core banking simulator: a mobile app for customers and a website for bank staff, sharing one double-entry ledger.

**This is a simulation.** The bank is fictional and the money is fake. It copies how a bank's systems work, but it is not licensed, certified, or safe for real money. Never enter real personal or bank details.

![The customer app beside the staff website, with a Rp50.000.000 transfer waiting for approval](docs/demo.png)

## Status

Everything planned is built, and the iPhone app compiles but has never been run on an iPhone (see [iPhone](#iphone)). It is not online yet, so for now you run it yourself (see [Run it](#run-it)).

- **Ledger:** double-entry journals, balances, holds, reversals, and book checks, all inside Postgres.
- **Sandboxes:** each visitor gets a private copy of a bank with 30 customers and 90 days of activity, deleted after 24 hours.
- **Customer app** (web and Android): balances, activity, transfers with a PIN, receipts, live notifications, connected devices, and opening an account for an invented person.
- **Everyday payments:** QR codes, bills, phone credit, scheduled transfers, savings goals, a virtual debit card, and a daily limit customers choose themselves.
- **Time deposits:** 1 to 12 months at a fixed rate, paid out or renewed at maturity, with a penalty for leaving early.
- **Loans:** calculate, apply, review, approval, installments, late fees, paying off early, and writing off.
- **Spending:** what went out each month, by kind. Each amount opens into the transactions behind it.
- **Fingerprint or face:** opens the app on a phone. Money still needs the PIN.
- **Statements:** a PDF for each month that is over, in Indonesian, English, or Chinese.
- **Other banks:** transfers in three ways, a simulator that answers with success, delay, rejection, or silence, and a page that explains every rupiah in clearing.
- **End of day:** the bank has its own date. Closing it adds interest, pays and taxes it at the end of a month, takes fees, and checks the books.
- **Staff website:** customers, counter, cash drawers and vault, live approvals, loans, fraud cases, journals, trial balance, balance sheet, profit and loss, and the audit log. Each role sees its own work, and the database refuses everything else.
- **Proof page:** 1,000 real transfers at once, five taps on one button, and a check of the whole books.

## The Rp50 million story

Open `/demo` on the staff website while the customer app runs on port 5000. It shows both next to each other, in the same bank:

1. Budi sends Rp50.000.000 on the phone. The money is put on hold, because a supervisor must approve transfers from Rp25 million.
2. The request appears on the staff website by itself. The supervisor approves it, and every rule is checked again.
3. The phone says that the money arrived, and the slip shows the debit and the credit behind it.

![The staff slip: debit on the left, credit on the right, equal totals at the center line](docs/slip.png)

## Architecture

```mermaid
flowchart LR
  phone[Customer app<br>Flutter] --> api
  staff[Staff website<br>Next.js] --> api
  subgraph Supabase
    api[api: functions with a role check] --> core[(core: tables, ledger, audit log)]
    core -- private channels --> live[Realtime]
    cron[Cron] --> core
  end
  live -. an ID and a status .-> phone
  live -. an ID and a status .-> staff
```

- **All money logic is in Postgres functions.** Both apps follow the same rules because neither has any. They show what the server returns and never calculate a balance, fee, or limit.
- **The apps can only call functions in the `api` schema.** The tables are in `core`, which is not exposed. Each function finds the caller from their session, never from an ID the app sends.
- **Every table has a bank ID, and row-level security is forced on all of them,** so one sandbox can never read another.
- **Live messages carry an ID and a status only.** The app then loads the details with its own permission.

## The ledger

Every movement of money is one journal whose debits equal its credits. Customer money is a liability, because the bank owes it, so a deposit debits cash and credits the customer:

| Event | Debit | Credit |
|---|---|---|
| Cash deposit of Rp500.000 | Teller cash 500.000 | Budi's savings 500.000 |
| Budi sends Sari Rp100.000 | Budi's savings 100.000 | Sari's savings 100.000 |
| Budi sends Rp1.000.000 to another bank, fee Rp2.500 | Budi's savings 1.002.500 | Outgoing clearing 1.000.000, fee income 2.500 |
| The other bank accepts | Outgoing clearing 1.000.000 | Central bank account 1.000.000 |
| Or it refuses | Outgoing clearing 1.000.000, fee income 2.500 | Budi's savings 1.002.500 |
| A day's interest for all customers | Interest expense 68.016 | Interest payable 68.016 |
| Budi's interest for the month, less 20% tax | Interest payable 211.053, Budi's savings 42.210 | Budi's savings 211.053, tax payable 42.210 |

- One function, `core.post_journal`, is the only way to move money. It locks the accounts in ID order, checks status, balance, and limits after locking, then writes the journal and the balances in one transaction.
- The database refuses a journal that does not balance. A trigger checks it when the transaction commits.
- Posted journals cannot be edited or deleted. A mistake is fixed by a second, opposite journal.
- Amounts are whole rupiah in `bigint`, never a float.
- Every request carries a key. Repeating it returns the first result.

## Other banks and clearing

Bank Sungai, Bank Karang, and Bank Rimba are fictional, and a simulator in the database answers for them. Money that leaves waits in a clearing account until the other bank answers, so it is never just missing.

| Way | How it works | Fee | Amount |
|---|---|---|---|
| Instan | Sent at once, any time | Rp2.500 | Up to Rp250 million |
| Kliring | Waits for the batch that operations sends | Rp2.900 | Up to Rp1 billion |
| Nilai Besar | 08:00 to 16:00, always needs a supervisor | Rp25.000 | From Rp100 million |

- The account a transfer goes to decides how the bank answers. The customer app lists one recipient for each ending.
- **No answer is never treated as a no.** The money stays in clearing, the transfer shows up as stuck, and operations asks the other bank again. Returning it earlier could pay twice.
- The same answer twice, or two at once, counts once. A refusal returns the amount and the fee, also to a frozen account.
- The Clearing page shows the ledger's balance beside the transfers behind it. The two must be equal, and the proof page checks it too.

## Everyday payments

- **QR:** customers show their own code or scan one. Codes start with `IMBANG:` and are not valid QRIS.
- **Bills and phone credit:** the companies are fictional and hold accounts at Bank Imbang, so a payment is one ordinary journal.
- **Scheduled transfers:** once, weekly, or monthly, below Rp25 million. Operations runs what is due with a button, once for each date even if pressed twice. A schedule without enough balance fails with its reason and moves no money.
- **Savings goals:** each goal is an account of its own, so the money put aside is in the ledger like any other.
- **Card:** the number is wrong on purpose and works in no real shop. Customers can block it and set limits. When customer service blocks it, only they can unblock it.
- **Own daily limit:** covers transfers, QR, and bills, and needs the PIN to change.

Bills and QR payments use the same saved key as transfers, so a lost connection never pays twice.

## Closing the day

The bank has a business date that is separate from the clock. Operations closes it, one day at a time or up to the end of the month:

1. Undecided requests expire, and their holds are released. All cash drawers must be closed first.
2. The clearing batch goes to the other banks.
3. Deposits that mature are paid out or renewed, loan installments are collected, and scheduled transfers run, in that order.
4. Each account earns a day of interest: balance x yearly rate / 365. Loans earn the bank theirs.
5. On the last day of a month, interest is paid, tax is taken from it, and monthly fees are charged.
6. Accounts without customer activity for 180 days become dormant.
7. All ten book checks run. If one fails, the date does not change.
8. The day's totals are saved, and the next day opens.

- **Each step is done exactly once.** What a step did and the record that it is done are saved in one transaction. After a crash, or when the page is closed, the closing goes on where it stopped.
- **Nothing slips into a closed day.** Transfers in progress finish first, and new ones are refused until the next day opens.
- **Interest is rounded once.** Each day keeps the balance and the rate, not a rounded amount. The month is added up, divided, and rounded down when it is paid.

## Time deposits

A deposit is an account of its own, from Rp8 million for 1, 3, 6, or 12 months. The rate is fixed when it opens. Before the PIN, the app shows the interest, the tax, the last day, and what leaving early would cost.

- **At maturity,** the customer's choice decides: pay everything out, renew and pay out the interest, or renew with the interest. They can change it until the last day.
- **By hand:** Rp36.500.000 at 3% earns Rp3.000 a day. After 28 days that is Rp84.000, less 20% tax of Rp16.800.
- **Leaving early** loses the interest and costs 0.5% of the amount, which is income for the bank. The customer agrees to an exact total. If it changed in the meantime, nothing happens.

## Loans

From Rp5 million to Rp200 million for 6, 12, 24, or 36 months, at 12% a year on what is still owed. Customers see every installment before they apply, and they pick an invented income from a list.

- **By hand:** Rp12.000.000 over 12 months is Rp1.066.185 a month. The first installment is Rp120.000 interest and Rp946.185 principal. The last one is Rp1.066.187, because it absorbs the rounding.
- **Two people decide.** A loan officer checks the income, the debts, and the rule that all installments together stay within 35% of income. A supervisor approves, every rule is asked again, and the money arrives at once.
- **Installments** are taken when the day closes, whole or not at all, and tried again every day. Customers can also pay the next one early, or pay off everything with only the interest up to that day.
- **Late:** after 3 days an installment costs Rp50.000 once. After 90 days the loan no longer counts as earning anything, and it can be written off as a loss. The customer still owes it.

| Event | Debit | Credit |
|---|---|---|
| The loan is paid out | Customer loans 12.000.000 | Budi's savings 12.000.000 |
| The interest of the first month, a part each day | Interest receivable 120.000 | Loan interest income 120.000 |
| The first installment | Budi's savings 1.066.185 | Customer loans 946.185, interest receivable 120.000 |

## Spending

The Activity tab leads to a summary of each month: transfers, bills, card, cash, loan installments, and fees, with their share of the total.

- **Only money that is gone counts.** Moving it to an own account, a savings goal, or a deposit is not spending. A refused or reversed transfer disappears from the month it was sent in.
- **Fees are on their own,** also when they were part of a transfer.
- **By hand:** transfers of Rp2.000.000 and Rp1.000.000, the second to another bank for Rp2.500, are Rp3.000.000 of transfers and Rp2.500 of fees.

## Fingerprint and face

The phone compares the finger or face itself, and nothing about either leaves it. What the bank sees is a random key:

- Turning it on needs the PIN. The bank then gives this phone a key and keeps only its hash.
- The key opens the app after five minutes away, and nothing else. Every payment still asks for the PIN.
- A new PIN, a reset by customer service, or signing the device out ends it. So do three wrong PINs, for 15 minutes.
- Without a connection the app stays locked, because the bank has to accept the key.

## Reports and statements

- **Balance sheet and profit and loss,** for any closed day. They use the totals saved when that day closed, so they never change afterwards. Assets on one side meet liabilities and equity on the other.
- **The demo bank makes a loss.** It has only two loans, and pays more interest on deposits than they earn.
- **Monthly statements** list every entry with the balance after it. The server calculates all amounts. The app makes the PDF on the device and embeds only the characters it uses. Every page says SIMULASI.

## See the proof

![The proof page after 1,000 transfers](docs/proof.png)

The proof page runs in the visitor's own bank, in front of them:

- **1,000 transfers at once:** the browser sends real requests between 20 test accounts, 50 at a time. The server decides what each number from 1 to 1,000 is, so asking again after a lost answer cannot send one twice.
- **Tap 5 times:** the same transfer is sent five times at the same moment. One journal is created.
- **Check the books:** ten checks count everything again from the journals and show both sides.

## Fraud rules

![A fraud case: a large transfer from a new device is on hold until the officer decides](docs/fraud.png)

Five simple rules with visible reasons, and no AI. Every number is a setting in the database.

| Rule | What happens |
|---|---|
| Rp10 million or more to someone never paid before, between 23:00 and 05:00 | Held first |
| Rp10 million or more within an hour of a new device or PIN | Held first |
| 5 or more transfers in 10 minutes | Reported |
| 3 or more transfers in a day of Rp20 million up to the Rp25 million approval limit | Reported |
| 90% or more of incoming money (from Rp5 million) sent out within 30 minutes | Reported |

An officer clears the case or freezes the account, always with a note. Clearing checks every rule again before money moves. Opening a frozen account needs a supervisor. The customer only learns that a transfer is under review. Tellers and customer service see that an account is frozen, but not why.

To try it: in the customer app, open Profile, then Connected devices, choose "Simulate a new device", and send Rp12.000.000.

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
pnpm demo:template  # build the bank that sandboxes are copied from, now and every night
pnpm staff          # staff website at http://localhost:3100
pnpm mobile         # customer app in Chrome
pnpm mobile:serve   # or serve it on port 5000, which /demo uses
```

### iPhone

The project is in `apps/mobile/ios`. With a Mac and Xcode, fill in `apps/mobile/.env` and run `flutter run --dart-define-from-file=.env` in `apps/mobile`. An iPhone also needs your own Apple ID for signing, in Xcode under Signing & Capabilities.

Without a Mac, GitHub can check that it compiles: Actions, then "iPhone build", then Run workflow. The result is not signed, so it cannot be installed. The first build passed on 29 December 2026.

The design preview exists only in development: `/preview` on the staff website, and Profil > Pratinjau desain in the customer app.

## Check it

```
pnpm check     # typecheck, lint, and tests for both apps, run in parallel
pnpm test:e2e  # browser tests for the staff website
pnpm test:ledger  # database tests against the development project
pnpm test:android # the lost connection test, on a connected phone or emulator
pnpm tokens    # rebuild both themes after editing design/tokens.json
```

Results on 29 December 2026, against a small Supabase project in Ireland, tested from Indonesia:

| Check | Result |
|---|---|
| Shared unit tests | 77 passed |
| Customer app tests | 1,172 passed |
| Browser tests for the staff website | 103 passed |
| Database tests | 154 passed, six of them on a second run: a new sandbox twice took longer than 8 seconds right after others were deleted (five tests), and one test had too little time for the year it closes |
| 1,000 transfers from one browser, 50 at a time | 838 posted, 162 refused for low balance, 8.9 seconds, customers' total unchanged |
| The same transfer sent five times at once | 1 journal |
| A simulated year of 365 closed days with random transfers | books balance, and every interest payment equals a second calculation from the entries |
| Closing one day in a sandbox | about 2.7 seconds |
| Rp50 million story | the supervisor sees the request after 0.8 to 1.4 seconds, the phone shows the approval after 0.5 to 1.1 seconds (once in 11 tries it took 5.5) |

The limits of this small server: a new sandbox takes about 2 to 3.5 seconds, and 4.6 when two start together. Five visitors who start at the same moment wait up to 14 seconds, and a start that passes 8 seconds fails and has to be repeated. That also happens while the server cleans up after deleted sandboxes. During the 1,000 transfers, another sandbox kept working, typically answering in 0.6 seconds and in 3 seconds at worst.

What the tests cover most: a closing stopped at every step and continued, which must end like one that never stopped, a year with every kind of time deposit, a year of loans with missed and early payments, a month of spending worked out by hand, 4,003 loan schedules against a second calculation, reports compared with the journal lines across New Year, transfers that race against a closing, thousands of random operations, transfers to other banks, bills, goals, and card purchases included, followed by every book check, two transfers that together exceed the balance, opposite transfers at the same time, one key sent in parallel, each fraud rule just below, at, and above its number, and every database function tried by all eight roles, a customer, and someone who is nobody. A new function that is missing from that list fails the test.

Still open: fingerprint and face unlock are tested with a simulated sensor only, the iPhone app compiles but has never been run, the lost connection test on a real phone has not been repeated since the staff website, the fraud rules, and payments were added, scanning a code with a phone's camera is untested (in Chrome it works with a simulated camera), and the Chinese banking terms need a check by a fluent reader.

## What a real bank adds

This project shows how the books work. It leaves out most of what keeps a real bank safe:

- **Strong login:** verified identity, two factors, and devices bound to a customer. Here a visitor picks who they want to be.
- **Key storage in hardware,** for PINs and signatures. Here PINs are hashed in the database, and the key for fingerprint unlock is in the phone's encrypted storage but not tied to the finger itself.
- **Network separation** between customers, staff, and the core system.
- **Monitoring day and night,** with people who respond to it.
- **Disaster recovery:** a second site, tested backups, and a known time to be back.
- **Regulation:** a license, reporting, deposit insurance, and checks against money laundering.
- **Independent audits** of the code, the books, and the people.

## Fonts and libraries

Public Sans and Noto Sans SC are used under the SIL Open Font License 1.1. For PDFs, `scripts/pdf-fonts.py` makes smaller copies of both.

QR codes are read in the browser by [ZXing](https://github.com/zxing-js/library) 0.23.0 under the Apache License 2.0. The app serves its own copy, so scanning loads nothing from another company.
