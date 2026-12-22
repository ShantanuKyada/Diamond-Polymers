-- =============================================================================
-- 0025_cancel_entries.sql — a saved entry can be cancelled (A52)
--
-- Until now a wrong entry could only be answered with a stock adjustment, which
-- repaired the balance and left the wrong production, batch or dispatch in every
-- total. This adds the missing act, for the four things the floor records:
-- material, production, dispatch and wastage.
--
-- CANCELLED, NOT DELETED
--
-- The entry stays, with who cancelled it, when and why. The stock it moved is
-- put back by opposite ledger rows that name the rows they reverse — the
-- CORRECTION type and the `reverses_id` column 0001 set aside for exactly this.
-- The ledgers remain append-only and v_stock_reconciliation still holds.
--
-- WHAT IS REFUSED
--
--   * anybody but an administrator, as for every other stock correction (DP004);
--   * a material batch that live production still points at: that production
--     would be pipe made from nothing (DP014);
--   * production whose goods have already left, and wastage whose recovered
--     material has been used, because the balance would go below zero
--     (DP002 / DP003);
--   * production recorded against a cancelled batch (DP005).
--
-- WHAT STOPS COUNTING
--
-- Every total, report and dashboard. The lists keep showing the entry, marked,
-- so nobody is left wondering where it went.
--
-- Safe to re-run. Requires 0001–0024. No enum value is added.
-- =============================================================================


-- =============================================================================
-- 1. The mark, on each kind of entry
-- =============================================================================

do $mig$
declare
  t text;
begin
  foreach t in array array[
    'mixture_entries', 'production_entries', 'dispatches', 'wastage_entries'
  ] loop
    execute format(
      'alter table public.%I
         add column if not exists cancelled_at  timestamptz,
         add column if not exists cancelled_by  uuid references public.profiles (id),
         add column if not exists cancel_reason text', t);

    -- All three or none: a cancellation nobody signed, or gave no reason for,
    -- is a hole in the record.
    execute format(
      'alter table public.%I drop constraint if exists %I', t, t || '_cancel_ck');
    execute format(
      'alter table public.%I add constraint %I check (
         num_nulls(cancelled_at, cancelled_by, cancel_reason) in (0, 3)
         and (cancel_reason is null or length(btrim(cancel_reason)) > 0))',
      t, t || '_cancel_ck');
  end loop;
end
$mig$;

-- The raw and finished-goods ledgers have had this column since 0001.
alter table public.reusable_wastage_transactions
  add column if not exists reverses_id uuid
    references public.reusable_wastage_transactions (id);

-- One movement is reversed at most once, whatever the code above it does.
create unique index if not exists raw_txn_reverses_uq
  on public.raw_material_transactions (reverses_id) where reverses_id is not null;
create unique index if not exists fg_txn_reverses_uq
  on public.finished_goods_transactions (reverses_id) where reverses_id is not null;
create unique index if not exists reusable_txn_reverses_uq
  on public.reusable_wastage_transactions (reverses_id) where reverses_id is not null;


-- =============================================================================
-- 2. Putting the stock back
--
-- Works from the ledger rather than from the entry, so what is reversed is what
-- was actually posted. Same lock order as the functions that posted it (A14).
-- =============================================================================

create or replace function app.reverse_movements(
  p_table  text,
  p_id     uuid,
  p_caller uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  r       record;
  v_txn   uuid;
  v_note  text := 'Cancelled: ' || p_reason;
begin
  for r in
    select * from public.raw_material_transactions
    where reference_table = p_table and reference_id = p_id
      and reverses_id is null
    order by raw_material_id
  loop
    v_txn := app.apply_raw_movement(
      r.raw_material_id, 'CORRECTION', -r.quantity, p_caller,
      r.machine_id, r.operator_id, p_id, p_table, v_note);
    update public.raw_material_transactions set reverses_id = r.id where id = v_txn;
  end loop;

  for r in
    select * from public.finished_goods_transactions
    where reference_table = p_table and reference_id = p_id
      and reverses_id is null
    order by pipe_type_id, pipe_size_id, packaging
  loop
    if r.packaging = 'BAG' then
      v_txn := app.apply_fg_bag_movement(
        r.pipe_type_id, r.pipe_size_id, 'CORRECTION', -r.bundle_quantity,
        p_caller, p_id, p_table, v_note);
    else
      v_txn := app.apply_fg_movement(
        r.pipe_type_id, r.pipe_size_id, 'CORRECTION', -r.bundle_quantity,
        p_caller, p_id, p_table, v_note);
    end if;
    update public.finished_goods_transactions set reverses_id = r.id where id = v_txn;
  end loop;

  for r in
    select * from public.reusable_wastage_transactions
    where reference_table = p_table and reference_id = p_id
      and reverses_id is null
    order by raw_material_id
  loop
    v_txn := app.apply_reusable_movement(
      r.raw_material_id, 'CORRECTION', -r.quantity, p_caller,
      p_id, p_table, v_note);
    update public.reusable_wastage_transactions set reverses_id = r.id where id = v_txn;
  end loop;
end;
$fn$;

revoke execute on function app.reverse_movements(text, uuid, uuid, text) from public;


-- =============================================================================
-- 3. cancel_entry — the one way in
-- =============================================================================

create or replace function public.cancel_entry(
  p_kind   text,
  p_id     uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_admin   uuid := app.require_admin();
  v_table   text := case p_kind
                      when 'MATERIAL'   then 'mixture_entries'
                      when 'PRODUCTION' then 'production_entries'
                      when 'DISPATCH'   then 'dispatches'
                      when 'WASTAGE'    then 'wastage_entries'
                    end;
  v_reason  text := nullif(btrim(p_reason), '');
  v_done    boolean;
  v_runs    integer;
  v_detail  text;
  v_short   jsonb;
  v_product record;
begin
  if v_table is null then
    raise exception using
      errcode = 'DP005',
      message = 'That kind of entry cannot be cancelled.',
      detail  = '{"field":"kind"}';
  end if;

  if v_reason is null then
    raise exception using
      errcode = 'DP005',
      message = 'Give a reason for cancelling.',
      detail  = '{"field":"reason"}';
  end if;

  -- Held to the end, so two administrators cannot both put the stock back, and
  -- production cannot be recorded against a batch while it is being cancelled.
  execute format(
    'select cancelled_at is not null from public.%I where id = $1 for update',
    v_table)
  into v_done using p_id;

  if v_done is null then
    raise exception using
      errcode = 'DP005',
      message = 'That entry does not exist.',
      detail  = '{"field":"id"}';
  end if;

  -- A retry after a lost reply lands here and changes nothing.
  if v_done then
    return jsonb_build_object('id', p_id, 'duplicate', true);
  end if;

  if p_kind = 'MATERIAL' then
    select count(*) into v_runs
    from public.production_entries
    where mixture_entry_id = p_id and cancelled_at is null;

    if v_runs > 0 then
      raise exception using
        errcode = 'DP014',
        message = case when v_runs = 1
          then 'Production was recorded from this material. Cancel that production entry first.'
          else format('%s production entries were recorded from this material. '
                      'Cancel them first.', v_runs) end,
        detail  = json_build_object('production_entries', v_runs)::text;
    end if;
  end if;

  begin
    perform app.reverse_movements(v_table, p_id, v_admin, v_reason);
  exception
    when sqlstate 'DP002' then
      get stacked diagnostics v_detail = pg_exception_detail;
      v_short := v_detail::jsonb;
      raise exception using
        errcode = 'DP002',
        message = format(
          'Only %s of these %s %s are still in stock. If the quantity was wrong, '
          'save the correct entry first, then cancel this one.',
          v_short->>'available', v_short->>'requested',
          case when v_short->>'packaging' = 'BAG' then 'bags' else 'bundles' end),
        detail  = v_detail;
    when sqlstate 'DP003' then
      get stacked diagnostics v_detail = pg_exception_detail;
      v_short := v_detail::jsonb;
      raise exception using
        errcode = 'DP003',
        message = format(
          'Some of the %s collected here has already been used, so this entry '
          'cannot be cancelled.', coalesce(v_short->>'name', 'material')),
        detail  = v_detail;
  end;

  execute format(
    'update public.%I
        set cancelled_at = now(), cancelled_by = $2, cancel_reason = $3
      where id = $1', v_table)
  using p_id, v_admin, v_reason;

  -- Taking production back can leave a product below its reorder level.
  if p_kind = 'PRODUCTION' then
    select pipe_type_id, pipe_size_id into v_product
    from public.production_entries where id = p_id;
    perform app.check_low_fg_stock(v_product.pipe_type_id, v_product.pipe_size_id);
  end if;

  return jsonb_build_object('id', p_id, 'duplicate', false);
end;
$fn$;

-- anon by name as well: a Supabase project grants new functions to it directly,
-- which revoking from public does not undo.
revoke execute on function public.cancel_entry(text, uuid, text) from public, anon;
grant execute on function public.cancel_entry(text, uuid, text) to authenticated;

comment on function public.cancel_entry(text, uuid, text) is
  'A52: marks an entry cancelled and posts opposite movements for its stock. '
  'Administrators only. p_kind is MATERIAL, PRODUCTION, DISPATCH or WASTAGE.';


-- =============================================================================
-- 4. No production from a cancelled batch
--
-- On the table rather than in record_production(), for the reason A46 gives: a
-- rule about what a row may point at belongs where every write path inherits it.
-- The key-share lock is the one the foreign key takes anyway; taking it here
-- first makes this wait for a cancellation in progress and see its result.
-- =============================================================================

create or replace function app.guard_live_batch()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_cancelled timestamptz;
begin
  if new.mixture_entry_id is null then
    return new;
  end if;

  select cancelled_at into v_cancelled
  from public.mixture_entries
  where id = new.mixture_entry_id
  for key share;

  if v_cancelled is not null then
    raise exception using
      errcode = 'DP005',
      message = 'That material entry was cancelled. Choose another batch, or '
                'record the material again.',
      detail  = '{"field":"mixture_entry_id"}';
  end if;

  return new;
end;
$fn$;

drop trigger if exists production_entries_live_batch on public.production_entries;
create trigger production_entries_live_batch
  before insert on public.production_entries
  for each row execute function app.guard_live_batch();


-- =============================================================================
-- 5. The lists: every entry, with its mark
--
-- New columns at the end, which is the only place "create or replace view"
-- allows them, and which leaves an app that has not been updated undisturbed.
-- =============================================================================

create or replace view public.v_production_entries with (security_invoker = on) as
select
  e.id,
  e.entry_date,
  e.machine_id,
  mc.name as machine_name,
  mc.code as machine_code,
  e.operator_id,
  p.name  as operator_name,
  e.shift_id,
  sh.name as shift_name,
  e.pipe_type_id,
  t.name  as pipe_type_name,
  e.pipe_size_id,
  z.name  as pipe_size_name,
  e.bundle_quantity,
  e.wastage_quantity,
  e.remarks,
  e.created_by,
  e.created_at,
  e.bag_quantity,
  e.wastage_used,
  e.wastage_used_kg,
  e.cancelled_at,
  e.cancel_reason,
  cb.name as cancelled_by_name
from public.production_entries e
join public.machines mc  on mc.id = e.machine_id
join public.profiles p   on p.id = e.operator_id
join public.shifts sh    on sh.id = e.shift_id
join public.pipe_types t on t.id = e.pipe_type_id
join public.pipe_sizes z on z.id = e.pipe_size_id
left join public.profiles cb on cb.id = e.cancelled_by;

create or replace view public.v_dispatch_lines with (security_invoker = on) as
select
  d.id            as dispatch_id,
  d.dispatch_date,
  d.customer_name,
  d.reference,
  d.vehicle_number,
  d.remarks,
  d.created_by,
  d.created_at,
  l.id            as line_id,
  l.pipe_type_id,
  t.name          as pipe_type_name,
  l.pipe_size_id,
  z.name          as pipe_size_name,
  l.bundle_quantity,
  l.bag_quantity,
  d.cancelled_at,
  d.cancel_reason,
  cb.name as cancelled_by_name
from public.dispatches d
join public.dispatch_lines l on l.dispatch_id = d.id
join public.pipe_types t on t.id = l.pipe_type_id
join public.pipe_sizes z on z.id = l.pipe_size_id
left join public.profiles cb on cb.id = d.cancelled_by;

create or replace view public.v_wastage_entries with (security_invoker = on) as
select
  w.id,
  w.entry_date,
  w.machine_id,
  mc.name as machine_name,
  w.operator_id,
  p.name  as operator_name,
  w.shift_id,
  sh.name as shift_name,
  w.raw_material_id,
  rm.name as raw_material_name,
  w.source,
  w.quantity,
  w.unit,
  w.reusable,
  w.remarks,
  w.created_by,
  w.created_at,
  w.cancelled_at,
  w.cancel_reason,
  cb.name as cancelled_by_name
from public.wastage_entries w
left join public.machines mc on mc.id = w.machine_id
left join public.profiles p  on p.id = w.operator_id
left join public.shifts sh   on sh.id = w.shift_id
join public.raw_materials rm on rm.id = w.raw_material_id
left join public.profiles cb on cb.id = w.cancelled_by;

create or replace view public.v_mixture_entries_wide with (security_invoker = on) as
select
  e.id,
  e.entry_date,
  e.machine_id,
  mc.name  as machine_name,
  e.operator_id,
  p.name   as operator_name,
  e.shift_id,
  sh.name  as shift_name,
  coalesce(sum(l.quantity) filter (where rm.category = 'RAIZIN'), 0)   as raizin_quantity,
  coalesce(sum(l.quantity) filter (where rm.category = 'CHEMICAL'), 0) as chemical_quantity,
  coalesce(sum(l.quantity) filter (where rm.category = 'COLOR'), 0)    as color_quantity,
  coalesce(sum(l.quantity) filter (
    where rm.category not in ('RAIZIN', 'CHEMICAL', 'COLOR')), 0)      as other_quantity,
  e.total_quantity,
  e.remarks,
  e.created_by,
  e.created_at,
  -- By name as well as by category: the factory adds materials of its own.
  (select jsonb_agg(jsonb_build_object('name', m2.name, 'quantity', l2.quantity,
                                       'unit', m2.unit) order by l2.quantity desc)
     from public.mixture_entry_lines l2
     join public.raw_materials m2 on m2.id = l2.raw_material_id
    where l2.mixture_entry_id = e.id)     as materials,
  -- Live production from this batch, which has to be cancelled before it.
  (select count(*) from public.production_entries pe
    where pe.mixture_entry_id = e.id and pe.cancelled_at is null) as runs,
  e.cancelled_at,
  e.cancel_reason,
  cb.name  as cancelled_by_name
from public.mixture_entries e
join public.machines mc on mc.id = e.machine_id
join public.profiles p  on p.id = e.operator_id
join public.shifts sh   on sh.id = e.shift_id
left join public.mixture_entry_lines l on l.mixture_entry_id = e.id
left join public.raw_materials rm on rm.id = l.raw_material_id
left join public.profiles cb on cb.id = e.cancelled_by
group by e.id, mc.name, p.name, sh.name, cb.name;


-- =============================================================================
-- 6. The totals: live entries only
--
-- Each of these is the definition it replaces plus one condition.
-- =============================================================================

create or replace view public.v_daily_production_summary with (security_invoker = on) as
select
  entry_date,
  sum(bundle_quantity)  as total_bundles,
  sum(wastage_quantity) as total_wastage,
  count(*)              as entry_count,
  sum(bag_quantity)                    as total_bags,
  coalesce(sum(wastage_used_kg), 0)    as total_wastage_used_kg
from public.production_entries
where cancelled_at is null
group by entry_date;

create or replace view public.v_machine_production_summary with (security_invoker = on) as
select
  e.entry_date,
  e.machine_id,
  mc.name as machine_name,
  mc.code as machine_code,
  sum(e.bundle_quantity)  as total_bundles,
  sum(e.wastage_quantity) as total_wastage,
  count(*)                as entry_count
from public.production_entries e
join public.machines mc on mc.id = e.machine_id
where e.cancelled_at is null
group by e.entry_date, e.machine_id, mc.name, mc.code;

create or replace view public.v_operator_production_summary with (security_invoker = on) as
select
  e.entry_date,
  e.operator_id,
  p.name          as operator_name,
  p.employee_code,
  sum(e.bundle_quantity)  as total_bundles,
  sum(e.wastage_quantity) as total_wastage,
  count(*)                as entry_count
from public.production_entries e
join public.profiles p on p.id = e.operator_id
where e.cancelled_at is null
group by e.entry_date, e.operator_id, p.name, p.employee_code;

create or replace view public.v_daily_dispatch_summary with (security_invoker = on) as
select
  d.dispatch_date,
  sum(l.bundle_quantity)      as total_bundles,
  count(distinct d.id)        as dispatch_count,
  sum(l.bag_quantity)         as total_bags
from public.dispatches d
join public.dispatch_lines l on l.dispatch_id = d.id
where d.cancelled_at is null
group by d.dispatch_date;

create or replace view public.v_production_entries_weighted with (security_invoker = on) as
select
  e.id,
  e.entry_date,
  e.machine_id,
  mc.code                as machine_code,
  mc.name                as machine_name,
  e.operator_id,
  o.name                 as operator_name,
  e.shift_id,
  sh.name                as shift_name,
  e.pipe_type_id,
  t.name                 as pipe_type_name,
  e.pipe_size_id,
  z.name                 as pipe_size_name,
  z.diameter_mm,
  e.pipe_product_id,
  p.sku,
  e.bundle_quantity,
  e.bundle_weight_kg,
  e.output_weight_kg,
  e.actual_weight_kg,
  case
    when e.actual_weight_kg is null or e.output_weight_kg is null
      or e.output_weight_kg = 0 then null
    else round((e.actual_weight_kg - e.output_weight_kg) / e.output_weight_kg * 100, 2)
  end                    as weight_variance_pct,
  e.wastage_quantity     as wastage_kg,
  e.remarks,
  e.created_at,
  e.bag_quantity,
  e.bag_weight_kg
from public.production_entries e
join public.machines mc on mc.id = e.machine_id
join public.profiles o on o.id = e.operator_id
join public.shifts sh on sh.id = e.shift_id
join public.pipe_types t on t.id = e.pipe_type_id
join public.pipe_sizes z on z.id = e.pipe_size_id
left join public.pipe_products p on p.id = e.pipe_product_id
where e.cancelled_at is null;

create or replace view public.v_production_material_balance with (security_invoker = on) as
with keys as (
  select entry_date, machine_id from public.mixture_entries where cancelled_at is null
  union
  select entry_date, machine_id from public.production_entries where cancelled_at is null
  union
  select entry_date, machine_id from public.shred_entries where machine_id is not null
),
mix as (
  select entry_date, machine_id,
         sum(total_quantity) as consumed_kg,
         count(*)            as mixture_count
  from public.mixture_entries
  where cancelled_at is null
  group by entry_date, machine_id
),
recycled_in as (
  select e.entry_date, e.machine_id,
         sum(l.quantity) as recycled_consumed_kg
  from public.mixture_entries e
  join public.mixture_entry_lines l on l.mixture_entry_id = e.id
  join public.raw_materials m on m.id = l.raw_material_id
  where m.is_recycled and e.cancelled_at is null
  group by e.entry_date, e.machine_id
),
prod as (
  select entry_date, machine_id,
         sum(bundle_quantity)                  as bundles_produced,
         sum(coalesce(output_weight_kg, 0))    as produced_kg,
         sum(coalesce(actual_weight_kg, 0))    as weighed_kg,
         sum(wastage_quantity)                 as wastage_kg,
         count(*)                              as entry_count
  from public.production_entries
  where cancelled_at is null
  group by entry_date, machine_id
),
shred as (
  select entry_date, machine_id,
         coalesce(sum(recovered_kg) filter (where source = 'PRODUCTION_REJECT'), 0) as reject_shred_kg,
         coalesce(sum(recovered_kg) filter (where source = 'FINISHED_BUNDLE'), 0)   as bundle_shred_kg,
         coalesce(sum(bundle_quantity) filter (where source = 'FINISHED_BUNDLE'), 0) as bundles_shredded
  from public.shred_entries
  where machine_id is not null
  group by entry_date, machine_id
)
select
  k.entry_date,
  k.machine_id,
  mc.code                                as machine_code,
  mc.name                                as machine_name,
  coalesce(mix.consumed_kg, 0)           as consumed_kg,
  coalesce(ri.recycled_consumed_kg, 0)   as recycled_consumed_kg,
  coalesce(mix.consumed_kg, 0) - coalesce(ri.recycled_consumed_kg, 0) as virgin_consumed_kg,
  coalesce(mix.mixture_count, 0)         as mixture_count,
  coalesce(prod.bundles_produced, 0)     as bundles_produced,
  coalesce(prod.produced_kg, 0)          as produced_kg,
  nullif(coalesce(prod.weighed_kg, 0), 0) as weighed_kg,
  coalesce(prod.wastage_kg, 0)           as wastage_kg,
  coalesce(prod.entry_count, 0)          as production_count,
  coalesce(shred.reject_shred_kg, 0)     as reject_shred_kg,
  coalesce(shred.bundle_shred_kg, 0)     as bundle_shred_kg,
  coalesce(shred.bundles_shredded, 0)    as bundles_shredded,
  coalesce(mix.consumed_kg, 0)
    - coalesce(prod.produced_kg, 0)
    - coalesce(prod.wastage_kg, 0)
    - coalesce(shred.reject_shred_kg, 0) as unaccounted_kg,
  case
    when coalesce(mix.consumed_kg, 0) > 0
    then round(coalesce(prod.produced_kg, 0) / mix.consumed_kg * 100, 2)
  end                                    as yield_pct
from keys k
join public.machines mc on mc.id = k.machine_id
left join mix        on mix.entry_date   = k.entry_date and mix.machine_id   = k.machine_id
left join recycled_in ri on ri.entry_date = k.entry_date and ri.machine_id   = k.machine_id
left join prod       on prod.entry_date  = k.entry_date and prod.machine_id  = k.machine_id
left join shred      on shred.entry_date = k.entry_date and shred.machine_id = k.machine_id;

-- A cancelled batch is not one an operator can pick.
create or replace view public.v_batch_yield with (security_invoker = on) as
select
  m.id                                   as mixture_entry_id,
  m.entry_date,
  m.machine_id,
  mc.code                                as machine_code,
  mc.name                                as machine_name,
  m.shift_id,
  sh.name                                as shift_name,
  m.operator_id,
  op.name                                as operator_name,
  m.total_quantity                       as charged_kg,
  coalesce(p.runs, 0)                    as runs,
  coalesce(p.bundles, 0)                 as bundles,
  coalesce(p.bags, 0)                    as bags,
  coalesce(p.produced_kg, 0)             as produced_kg,
  coalesce(p.wastage_kg, 0)              as wastage_kg,
  -- What went in, less what came out and what was declared as scrap. A batch
  -- still running shows most of its weight here, so this is only meaningful
  -- once the run is finished -- which is what a runs count of 0 tells you.
  m.total_quantity - coalesce(p.produced_kg, 0) - coalesce(p.wastage_kg, 0)
                                         as unaccounted_kg,
  case
    when m.total_quantity > 0 and coalesce(p.runs, 0) > 0
    then round(coalesce(p.produced_kg, 0) / m.total_quantity * 100, 2)
  end                                    as yield_pct,
  m.created_at
from public.mixture_entries m
join public.machines mc on mc.id = m.machine_id
join public.shifts sh on sh.id = m.shift_id
join public.profiles op on op.id = m.operator_id
left join (
  select
    mixture_entry_id,
    count(*)                                as runs,
    sum(bundle_quantity)                    as bundles,
    sum(coalesce(bag_quantity, 0))          as bags,
    sum(coalesce(output_weight_kg, 0))      as produced_kg,
    sum(coalesce(wastage_quantity, 0))      as wastage_kg
  from public.production_entries
  where mixture_entry_id is not null and cancelled_at is null
  group by mixture_entry_id
) p on p.mixture_entry_id = m.id
where m.cancelled_at is null;

create or replace view public.v_recycled_material_stock with (security_invoker = on) as
select
  m.id                    as raw_material_id,
  m.code,
  m.name,
  m.unit,
  m.minimum_stock,
  coalesce(s.quantity, 0) as quantity,
  coalesce(r.total_recovered, 0) as total_recovered_kg,
  coalesce(c.total_consumed, 0)  as total_consumed_kg,
  s.updated_at
from public.raw_materials m
left join public.raw_material_stock s on s.raw_material_id = m.id
left join (
  select raw_material_id, sum(quantity) as total_recovered
  from public.raw_material_transactions
  where transaction_type = 'SHRED_RETURN'
  group by raw_material_id
) r on r.raw_material_id = m.id
left join (
  -- A cancelled batch puts its regrind back, so it nets out of what was used.
  select x.raw_material_id, -sum(x.quantity) as total_consumed
  from public.raw_material_transactions x
  left join public.raw_material_transactions o on o.id = x.reverses_id
  where coalesce(o.transaction_type, x.transaction_type) = 'PRODUCTION_CONSUMPTION'
  group by x.raw_material_id
) c on c.raw_material_id = m.id
where m.is_recycled and m.active;


-- =============================================================================
-- 7. The reports and dashboards
--
-- A movement and its reversal in the same period cancel out inside the column
-- they belong to: a 5,000 kg typing slip undone the same week was never
-- "consumed". A reversal of something from an earlier period shows under
-- adjustments, because that period's figure has already been read.
-- =============================================================================

create or replace function public.raw_material_report(
  p_from date,
  p_to   date
)
returns table (
  raw_material_id   uuid,
  material_code     text,
  material_name     text,
  category          text,
  unit              text,
  is_recycled       boolean,
  opening_qty       numeric,
  stock_in_qty      numeric,
  consumed_qty      numeric,
  wastage_qty       numeric,
  recovered_qty     numeric,
  shred_return_qty  numeric,
  adjustment_qty    numeric,
  closing_qty       numeric,
  minimum_stock     numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_admin  uuid := app.require_admin();
  v_window tstzrange := app.report_window(p_from, p_to);
begin
  return query
  select
    m.id,
    m.code,
    m.name,
    m.category,
    m.unit,
    m.is_recycled,
    coalesce(o.opening, 0),
    coalesce(w.stock_in, 0),
    coalesce(w.consumed, 0),
    coalesce(w.wastage, 0),
    coalesce(w.recovered, 0),
    coalesce(w.shred_return, 0),
    coalesce(w.adjustment, 0),
    coalesce(o.opening, 0) + coalesce(w.net, 0),
    m.minimum_stock
  from public.raw_materials m
  left join (
    select t.raw_material_id, sum(t.quantity) as opening
    from public.raw_material_transactions t
    where t.created_at < lower(v_window)
    group by t.raw_material_id
  ) o on o.raw_material_id = m.id
  left join (
    select
      t.raw_material_id,
      sum(t.quantity)                                                        as net,
      coalesce(sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) in ('OPENING_STOCK', 'STOCK_IN')), 0)       as stock_in,
      -- Consumption, wastage and recovery are reported as positive magnitudes;
      -- the ledger stores them signed.
      coalesce(-sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) = 'PRODUCTION_CONSUMPTION'), 0)             as consumed,
      coalesce(-sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) = 'WASTAGE'), 0)                            as wastage,
      coalesce(sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) = 'RECOVERED_WASTAGE'), 0)                  as recovered,
      coalesce(sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) = 'SHRED_RETURN'), 0)                       as shred_return,
      coalesce(sum(t.quantity) filter (
        where coalesce(o2.transaction_type, t.transaction_type) in ('MANUAL_ADJUSTMENT', 'CORRECTION')), 0) as adjustment
    from public.raw_material_transactions t
    left join public.raw_material_transactions o2
           on o2.id = t.reverses_id and o2.created_at <@ v_window
    where t.created_at <@ v_window
    group by t.raw_material_id
  ) w on w.raw_material_id = m.id
  where m.active
  order by m.is_recycled, m.name;
end;
$fn$;

create or replace function public.finished_goods_report(
  p_from date,
  p_to   date
)
returns table (
  pipe_type_id      uuid,
  pipe_size_id      uuid,
  sku               text,
  product_label     text,
  diameter_mm       numeric,
  bundle_weight_kg  numeric,
  opening_bundles   integer,
  produced_bundles  integer,
  dispatched_bundles integer,
  shredded_bundles  integer,
  returned_bundles  integer,
  adjustment_bundles integer,
  closing_bundles   integer,
  closing_weight_kg numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_admin  uuid := app.require_admin();
  v_window tstzrange := app.report_window(p_from, p_to);
begin
  return query
  select
    t.id,
    z.id,
    p.sku,
    t.name || ' — ' || z.name,
    z.diameter_mm,
    p.bundle_weight_kg,
    coalesce(o.opening, 0)::integer,
    coalesce(w.produced, 0)::integer,
    coalesce(w.dispatched, 0)::integer,
    coalesce(w.shredded, 0)::integer,
    coalesce(w.returned, 0)::integer,
    coalesce(w.adjustment, 0)::integer,
    (coalesce(o.opening, 0) + coalesce(w.net, 0))::integer,
    (coalesce(o.opening, 0) + coalesce(w.net, 0)) * coalesce(p.bundle_weight_kg, 0)
  from public.pipe_types t
  cross join public.pipe_sizes z
  left join public.pipe_products p
         on p.pipe_type_id = t.id and p.pipe_size_id = z.id
  left join (
    select f.pipe_type_id, f.pipe_size_id, sum(f.bundle_quantity) as opening
    from public.finished_goods_transactions f
    where f.created_at < lower(v_window)
      and f.packaging = 'BUNDLE'
    group by f.pipe_type_id, f.pipe_size_id
  ) o on o.pipe_type_id = t.id and o.pipe_size_id = z.id
  left join (
    select
      f.pipe_type_id,
      f.pipe_size_id,
      sum(f.bundle_quantity)                                                as net,
      coalesce(sum(f.bundle_quantity) filter (
        where coalesce(o2.transaction_type, f.transaction_type) in ('OPENING_STOCK', 'PRODUCTION')), 0)    as produced,
      coalesce(-sum(f.bundle_quantity) filter (
        where coalesce(o2.transaction_type, f.transaction_type) = 'DISPATCH'), 0)                          as dispatched,
      coalesce(-sum(f.bundle_quantity) filter (
        where coalesce(o2.transaction_type, f.transaction_type) = 'SHRED'), 0)                             as shredded,
      coalesce(sum(f.bundle_quantity) filter (
        where coalesce(o2.transaction_type, f.transaction_type) = 'RETURN'), 0)                            as returned,
      coalesce(sum(f.bundle_quantity) filter (
        where coalesce(o2.transaction_type, f.transaction_type) in ('ADJUSTMENT', 'CORRECTION')), 0)       as adjustment
    from public.finished_goods_transactions f
    left join public.finished_goods_transactions o2
           on o2.id = f.reverses_id and o2.created_at <@ v_window
    where f.created_at <@ v_window
      and f.packaging = 'BUNDLE'
    group by f.pipe_type_id, f.pipe_size_id
  ) w on w.pipe_type_id = t.id and w.pipe_size_id = z.id
  where t.active and z.active
  order by t.name, z.sort_order;
end;
$fn$;

create or replace function public.production_report(
  p_from         date,
  p_to           date,
  p_machine_id   uuid default null,
  p_operator_id  uuid default null,
  p_pipe_type_id uuid default null,
  p_pipe_size_id uuid default null
)
returns table (
  entry_date       date,
  machine_id       uuid,
  machine_name     text,
  operator_id      uuid,
  operator_name    text,
  shift_name       text,
  pipe_type_name   text,
  pipe_size_name   text,
  sku              text,
  entries          bigint,
  bundles          bigint,
  output_kg        numeric,
  wastage_kg       numeric,
  bags             bigint,
  wastage_used_kg  numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_admin uuid := app.require_admin();
begin
  if p_to < p_from then
    raise exception using
      errcode = 'DP005',
      message = 'The end date is before the start date.',
      detail  = '{"field":"date_range"}';
  end if;

  return query
  select
    e.entry_date,
    e.machine_id,
    mc.name,
    e.operator_id,
    o.name,
    sh.name,
    tp.name,
    sz.name,
    pp.sku,
    count(*),
    sum(e.bundle_quantity)::bigint,
    sum(coalesce(e.output_weight_kg, 0)),
    sum(e.wastage_quantity),
    sum(e.bag_quantity)::bigint,
    coalesce(sum(e.wastage_used_kg), 0)
  from public.production_entries e
  join public.machines mc on mc.id = e.machine_id
  join public.profiles o on o.id = e.operator_id
  join public.shifts sh on sh.id = e.shift_id
  join public.pipe_types tp on tp.id = e.pipe_type_id
  join public.pipe_sizes sz on sz.id = e.pipe_size_id
  left join public.pipe_products pp on pp.id = e.pipe_product_id
  where e.entry_date between p_from and p_to
    and e.cancelled_at is null
    and (p_machine_id   is null or e.machine_id   = p_machine_id)
    and (p_operator_id  is null or e.operator_id  = p_operator_id)
    and (p_pipe_type_id is null or e.pipe_type_id = p_pipe_type_id)
    and (p_pipe_size_id is null or e.pipe_size_id = p_pipe_size_id)
  group by e.entry_date, e.machine_id, mc.name, e.operator_id, o.name,
           sh.name, tp.name, sz.name, pp.sku
  order by e.entry_date desc, mc.name, o.name;
end;
$fn$;

create or replace function public.admin_dashboard(p_date date default current_date)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_me uuid := app.require_admin();
begin
  return jsonb_build_object(
    'date', p_date,

    'production', (
      select jsonb_build_object(
        'total_bundles', coalesce(sum(bundle_quantity), 0),
        'total_wastage', coalesce(sum(wastage_quantity), 0),
        'entry_count',   count(*)
      )
      from public.production_entries
      where entry_date = p_date and cancelled_at is null
    ),

    'production_by_machine', (
      select coalesce(jsonb_agg(x order by x->>'machine_name'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'machine_id', e.machine_id,
                 'machine_name', mc.name,
                 'bundles', sum(e.bundle_quantity)
               ) as x
        from public.production_entries e
        join public.machines mc on mc.id = e.machine_id
        where e.entry_date = p_date and e.cancelled_at is null
        group by e.machine_id, mc.name
      ) s
    ),

    'production_by_type', (
      select coalesce(jsonb_agg(x order by x->>'pipe_type_name'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'pipe_type_id', e.pipe_type_id,
                 'pipe_type_name', t.name,
                 'bundles', sum(e.bundle_quantity)
               ) as x
        from public.production_entries e
        join public.pipe_types t on t.id = e.pipe_type_id
        where e.entry_date = p_date and e.cancelled_at is null
        group by e.pipe_type_id, t.name
      ) s
    ),

    'production_by_size', (
      select coalesce(jsonb_agg(x order by x->>'pipe_size_name'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'pipe_size_id', e.pipe_size_id,
                 'pipe_size_name', z.name,
                 'bundles', sum(e.bundle_quantity)
               ) as x
        from public.production_entries e
        join public.pipe_sizes z on z.id = e.pipe_size_id
        where e.entry_date = p_date and e.cancelled_at is null
        group by e.pipe_size_id, z.name
      ) s
    ),

    'raw_materials', (
      select coalesce(jsonb_agg(to_jsonb(v) order by v.name), '[]'::jsonb)
      from public.v_raw_material_stock v
      where v.active
    ),

    'raw_consumption_today', (
      select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'raw_material_id', tr.raw_material_id,
                 'name', rm.name,
                 'unit', rm.unit,
                 'consumed', abs(sum(tr.quantity))
               ) as x
        from public.raw_material_transactions tr
        join public.raw_materials rm on rm.id = tr.raw_material_id
        where tr.transaction_type = 'PRODUCTION_CONSUMPTION'
          and tr.created_at::date = p_date
          and not exists (
            select 1 from public.raw_material_transactions rv
            where rv.reverses_id = tr.id
          )
        group by tr.raw_material_id, rm.name, rm.unit
      ) s
    ),

    'finished_goods', (
      select coalesce(jsonb_agg(to_jsonb(v)
               order by v.pipe_type_name, v.sort_order), '[]'::jsonb)
      from public.v_finished_goods_stock v
    ),

    'finished_goods_total', (
      select coalesce(sum(quantity_bundles), 0) from public.finished_goods_stock
    ),

    'dispatch_today', (
      select jsonb_build_object(
        'total_bundles',  coalesce(sum(l.bundle_quantity), 0),
        'dispatch_count', count(distinct d.id)
      )
      from public.dispatches d
      join public.dispatch_lines l on l.dispatch_id = d.id
      where d.dispatch_date = p_date and d.cancelled_at is null
    ),

    'wastage_today', (
      select jsonb_build_object(
        'raw_wastage',      coalesce(sum(quantity) filter (where source = 'RAW_MATERIAL_LOSS'), 0),
        'production_scrap', coalesce(sum(quantity) filter (where source = 'PRODUCTION_SCRAP'), 0),
        'reusable',         coalesce(sum(quantity) filter (where reusable), 0)
      )
      from public.wastage_entries
      where entry_date = p_date and cancelled_at is null
    ),

    'reusable_wastage', (
      select coalesce(jsonb_agg(to_jsonb(v) order by v.name), '[]'::jsonb)
      from public.v_reusable_wastage_stock v
      where v.quantity > 0
    ),

    'machines', (
      select coalesce(jsonb_agg(x order by x->>'code'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'machine_id', mc.id,
                 'code', mc.code,
                 'name', mc.name,
                 'status', mc.status,
                 'operators', (
                   select coalesce(jsonb_agg(a.operator_name order by a.operator_name), '[]'::jsonb)
                   from public.v_current_machine_assignments a
                   where a.machine_id = mc.id
                 ),
                 'bundles_today', coalesce((
                   select sum(e.bundle_quantity)
                   from public.production_entries e
                   where e.machine_id = mc.id and e.entry_date = p_date
                     and e.cancelled_at is null
                 ), 0)
               ) as x
        from public.machines mc
        where mc.active
      ) s
    ),

    'unread_notifications', (
      select count(*)
      from public.notifications n
      where (n.user_id = v_me or (n.user_id is null and n.target_role = 'ADMIN'))
        and not exists (
          select 1 from public.notification_reads r
          where r.notification_id = n.id and r.profile_id = v_me
        )
    )
  );
end;
$$;

create or replace function public.operator_dashboard(p_date date default current_date)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_me uuid := app.require_profile();
begin
  return jsonb_build_object(
    'date', p_date,

    'profile', (
      select to_jsonb(x) from (
        select p.id, p.name, p.employee_code, p.role
        from public.profiles p where p.id = v_me
      ) x
    ),

    'assignment', (
      select to_jsonb(a)
      from public.v_current_machine_assignments a
      where a.operator_id = v_me
      limit 1
    ),

    'production_today', (
      select jsonb_build_object(
        'total_bundles', coalesce(sum(bundle_quantity), 0),
        'total_wastage', coalesce(sum(wastage_quantity), 0),
        'entry_count',   count(*)
      )
      from public.production_entries
      where operator_id = v_me and entry_date = p_date
        and cancelled_at is null
    ),

    'consumption_today', (
      select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb)
      from (
        select jsonb_build_object(
                 'name', rm.name,
                 'unit', rm.unit,
                 'consumed', sum(l.quantity)
               ) as x
        from public.mixture_entries e
        join public.mixture_entry_lines l on l.mixture_entry_id = e.id
        join public.raw_materials rm on rm.id = l.raw_material_id
        where e.operator_id = v_me and e.entry_date = p_date
          and e.cancelled_at is null
        group by rm.name, rm.unit
      ) s
    ),

    'recent_production', (
      select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc), '[]'::jsonb)
      from (
        select * from public.v_production_entries
        where operator_id = v_me and cancelled_at is null
        order by created_at desc
        limit 5
      ) v
    )
  );
end;
$$;
