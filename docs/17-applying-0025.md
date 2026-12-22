# Applying 0025: cancelling a saved entry

For a database that is already at 0024. If it is older, follow
`docs/16-going-live.md` instead: its one file includes this.

**Not sure?** Run this in Supabase → SQL Editor:

```sql
select
  exists (select 1 from public.app_settings
          where key = 'entry_backdating_days')       as has_0024,
  exists (select 1 from information_schema.columns
          where table_name = 'production_entries'
            and column_name = 'cancelled_at')        as has_0025;
```

`true, false` is the state this page is for.

1. **Back up.** Supabase → Database → Backups. Wait for it to finish.
2. **Apply.** Paste the whole of `supabase/migrations/0025_cancel_entries.sql`
   into the SQL editor and run it. It can be run a second time without harm. No
   existing entry, stock balance or ledger row is changed.
3. **Verify.** Run `supabase/checks/0025_verify.sql`. Eight rows, all `true`.
4. **Install the new app.** The app already on the phones keeps working against
   the updated database, but it has no cancel button, and it shows a cancelled
   entry like any other. Update the phones before cancelling anything.

Then try it once: record a small wastage entry, cancel it from **More →
Wastage**, and check that this returns no rows:

```sql
select * from public.v_stock_reconciliation where not ok;
```

Where the button is, for an administrator:

| Entry | Where |
|---|---|
| Production | Production → Bundles and bags → ⋮ |
| Material | Production → Material → ⋮ |
| Dispatch | Dispatch → ⋮ beside Challan |
| Wastage | More → Wastage → ⋮ |

What is refused, and why, is A52 in `docs/08-packaging-shifts-access.md`.
