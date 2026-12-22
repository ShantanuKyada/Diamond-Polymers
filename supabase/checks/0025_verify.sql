-- =============================================================================
-- 0025_verify.sql — did the cancelling update land? (A52)
--
-- Paste into the SQL editor after 0025. Reads only. Every row should say true.
-- =============================================================================

select '01. All four kinds of entry can carry a cancellation' as check,
       (select count(*) = 12 from information_schema.columns
         where table_schema = 'public'
           and table_name in ('mixture_entries', 'production_entries',
                              'dispatches', 'wastage_entries')
           and column_name in ('cancelled_at', 'cancelled_by', 'cancel_reason')) as ok
union all
select '02. A cancellation must be signed and give a reason',
       (select count(*) = 4 from pg_constraint
         where conname in ('mixture_entries_cancel_ck', 'production_entries_cancel_ck',
                           'dispatches_cancel_ck', 'wastage_entries_cancel_ck'))
union all
select '03. cancel_entry exists once, for signed-in users only',
       (select count(*) = 1
           and bool_and(has_function_privilege('authenticated', p.oid, 'execute'))
           and not bool_or(has_function_privilege('anon', p.oid, 'execute'))
         from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.proname = 'cancel_entry')
union all
select '04. A stock movement can be reversed only once',
       (select count(*) = 3 from pg_indexes
         where schemaname = 'public'
           and indexname in ('raw_txn_reverses_uq', 'fg_txn_reverses_uq',
                             'reusable_txn_reverses_uq'))
union all
select '05. Production cannot be recorded from a cancelled batch',
       exists (select 1 from pg_trigger
                where tgname = 'production_entries_live_batch' and not tgisinternal)
union all
select '06. The lists carry the mark',
       (select count(*) = 4 from information_schema.columns
         where table_schema = 'public' and column_name = 'cancelled_by_name'
           and table_name in ('v_mixture_entries_wide', 'v_production_entries',
                              'v_dispatch_lines', 'v_wastage_entries'))
union all
select '07. No movement is left half reversed',
       not exists (
         select 1 from public.raw_material_transactions r
         join public.raw_material_transactions o on o.id = r.reverses_id
         where r.quantity <> -o.quantity or r.raw_material_id <> o.raw_material_id)
   and not exists (
         select 1 from public.finished_goods_transactions r
         join public.finished_goods_transactions o on o.id = r.reverses_id
         where r.bundle_quantity <> -o.bundle_quantity or r.packaging <> o.packaging)
union all
select '08. Ledgers and balances agree',
       not exists (select 1 from public.v_stock_reconciliation where not ok)
order by 1;
