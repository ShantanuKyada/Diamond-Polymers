# Diamond Polymers — Factory Management

Production, inventory, dispatch and wastage tracking for a braided plastic pipe
factory. Flutter (Android-first) on Supabase.

Two applications behind one sign-in:

- **Admin** — dashboard, inventory, production, dispatch and challans, wastage,
  reports, employees and their logins, attendance, salaries, configuration
- **Operator** — record material and production, their own entries, attendance
  and pay

## Status (December 2026)

In use against a live Supabase project. *Build APK* makes a new app from every
push to `main`, and *Tests* checks it. Every screen shows its version at the top
right, which is also in the name of the download.

- Database: migrations `0001`–`0025`. All of them have to be applied.
- Tests: 300 in the app, 887 against a real Postgres.

Set up once, outside the code:

| | |
|---|---|
| Password reset emails | [docs/18-password-reset-email.md](docs/18-password-reset-email.md) |
| Creating staff logins in the app | [docs/19-creating-logins.md](docs/19-creating-logins.md) |
| A signing key, so that a new APK installs over the old one | [docs/14-signing-the-apk.md](docs/14-signing-the-apk.md) |

Not built: attendance from the machine at the gate, correcting bag stock by
hand, entries without internet.

## See it running in one command

```bash
cd app && flutter run --dart-define=DEMO_MODE=true
```

The whole UI against in-memory data — no Supabase project needed. Any password;
an address containing `admin` opens the admin app. See
[docs/02-setup.md](docs/02-setup.md) for the real setup.

## Start here

1. [docs/02-setup.md](docs/02-setup.md) — a new Supabase project, from nothing
2. [docs/16-going-live.md](docs/16-going-live.md) — an existing one, up to date,
   and the APK for it
3. [docs/08-packaging-shifts-access.md](docs/08-packaging-shifts-access.md) —
   what was decided since September and why, up to the latest change
4. [docs/04-pipe-manufacturing.md](docs/04-pipe-manufacturing.md) and
   [docs/05-payroll.md](docs/05-payroll.md) — how production and pay work
5. [docs/01-ambiguities-and-decisions.md](docs/01-ambiguities-and-decisions.md) —
   where the specification was ambiguous, and what was decided
6. [docs/00-project-handoff.md](docs/00-project-handoff.md) — the project as it
   was handed over in October

## The rules the design is built around

Inventory correctness comes before everything else (§66), which drives most of
the structure:

- **Every stock movement is a database transaction.** No table grants an INSERT
  policy for operational data — writes go through `SECURITY DEFINER` functions
  that validate authorisation and stock, then commit or roll back as a unit. An
  operator with a stolen anon key and a hand-crafted REST call still cannot move
  a gram of stock.
- **Ledgers are the truth; balances are a cache.** Every movement records
  `previous` and `resulting` quantities, with a `CHECK` that they agree with the
  delta. `v_stock_reconciliation` re-derives each balance from history so the
  cache can be proven correct.
- **Nothing partially executes.** A mixture short on one material deducts none of
  the others.
- **Nothing is overwritten.** Ledgers and entries are append-only. A wrong entry
  is cancelled with a reason, which reverses its stock and keeps the record.
- **Retries are safe.** Every write RPC takes a client reference; the same
  reference returns the existing record instead of creating a second one.

## Layout

```
app/                    Flutter application
supabase/migrations/    schema, helpers, views, RPCs, RLS  (run in order)
supabase/functions/     create-login, which runs inside Supabase
supabase/checks/        read-only questions to ask a live database
supabase/scripts/       everything since 0015 in one file, for a live database
supabase/seed*.sql      the first master data, and samples for a demo
supabase/tests/         runs the migrations against a real Postgres and tests them
docs/                   setup, decisions, how each part works
```

## Commands

```bash
cd app
flutter analyze
flutter test
flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

```bash
cd supabase/tests
npm install
npm test                                              # no network needed
DATABASE_URL="postgresql://..." npm run apply -- --seed
```
