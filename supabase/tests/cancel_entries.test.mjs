// 0025: cancelling a saved entry (A52).
//
// The promise is that a cancelled entry is as if it had never counted, while
// still being there to read. So every section compares the factory before the
// entry with the factory after it was cancelled, and expects no difference.
import { build, applyMigration, asUser, factoryToday } from './harness.mjs';
import { randomUUID } from 'node:crypto';

process.on('unhandledRejection', (e) => {
  console.error(`\nUNHANDLED: ${e && e.message ? e.message : e}`);
  process.exit(1);
});

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra = '') {
  if (cond) { pass++; console.log(`  PASS  ${name}`); }
  else { fail++; failures.push(name); console.log(`  FAIL  ${name}  ${extra}`); }
}
function section(t) { console.log(`\n── ${t} ${'─'.repeat(Math.max(0, 58 - t.length))}`); }

async function error(fn) {
  try { await fn(); return null; }
  catch (e) { return { code: e.code, message: e.message }; }
}

const db = await build({ quiet: true });
const rows = async (s, p = []) => (await db.query(s, p)).rows;
const one = async (s, p = []) => (await rows(s, p))[0];
const num = async (s, p = []) => Number((await one(s, p)).n);

const ADMIN_AUTH = randomUUID();
const RAVI_AUTH = randomUUID();
await db.query(`insert into auth.users (id, email) values
  ($1,'admin@dp.local'), ($2,'ravi@dp.local')`, [ADMIN_AUTH, RAVI_AUTH]);
await db.query(`update profiles set auth_user_id=$1 where employee_code='EMP-001'`, [ADMIN_AUTH]);
await db.query(`update profiles set auth_user_id=$1 where employee_code='EMP-101'`, [RAVI_AUTH]);

const ADMIN = (await one(`select id, name from profiles where employee_code='EMP-001'`));
const RAVI = (await one(`select id from profiles where employee_code='EMP-101'`)).id;
const { machine_id: MACHINE, shift_id: SHIFT } = await one(
  `select machine_id, shift_id from v_current_machine_assignments where operator_id=$1`, [RAVI]);
const { pipe_type_id: TYPE, pipe_size_id: SIZE } = await one(
  `select pipe_type_id, pipe_size_id from pipe_products
    where active and bundle_weight_kg > 0 order by sku limit 1`);
await db.query(`update pipe_products set pipes_per_bundle=100, pipes_per_bag=50
  where pipe_type_id=$1 and pipe_size_id=$2`, [TYPE, SIZE]);
const RAIZIN = (await one(`select id from raw_materials where code='RM-RAIZIN'`)).id;
const REGRIND = (await one(`select id from raw_materials where is_recycled and active limit 1`)).id;
const TODAY = await factoryToday(db);

const admin = (fn) => asUser(db, ADMIN_AUTH, fn);
const ravi = (fn) => asUser(db, RAVI_AUTH, fn);

await admin(async () => {
  await db.query(`select public.add_raw_material_stock($1,5000,$2)`, [RAIZIN, randomUUID()]);
  await db.query(`select public.add_raw_material_stock($1,500,$2)`, [REGRIND, randomUUID()]);
});

const material = async (lines) => (await one(
  `select public.consume_raw_materials($1,$2,$3::jsonb,$4) as j`,
  [MACHINE, SHIFT, JSON.stringify(lines.map(([id, q]) => ({ raw_material_id: id, quantity: q }))),
    randomUUID()])).j.id;
const production = async (batch, bundles, bags = 0, ref = randomUUID()) => (await one(
  `select public.record_production(p_machine_id=>$1, p_shift_id=>$2, p_pipe_type_id=>$3,
     p_pipe_size_id=>$4, p_bundle_quantity=>$5, p_bag_quantity=>$6, p_client_ref=>$7,
     p_mixture_entry_id=>$8, p_wastage_quantity=>1.5) as j`,
  [MACHINE, SHIFT, TYPE, SIZE, bundles, bags, ref, batch])).j;
const dispatch = async (bundles, bags = 0) => (await one(
  `select public.create_dispatch(p_customer_name=>'Patel Traders', p_lines=>$1::jsonb,
     p_client_ref=>$2, p_vehicle_number=>'GJ01AB1234') as j`,
  [JSON.stringify([{ pipe_type_id: TYPE, pipe_size_id: SIZE,
    bundle_quantity: bundles, bag_quantity: bags }]), randomUUID()])).j.id;
const wastage = async (source, qty, reusable) => (await one(
  `select public.record_wastage($1,$2,$3,$4,$5,$6,$7) as j`,
  [RAIZIN, source, qty, randomUUID(), reusable, MACHINE, SHIFT])).j.id;
const cancel = async (kind, id, reason = 'Wrong quantity') => (await one(
  `select public.cancel_entry($1,$2,$3) as j`, [kind, id, reason])).j;

// Everything the factory is told, apart from the lists and the notifications.
async function figures() {
  const out = {
    raw: await rows(`select raw_material_id, quantity from raw_material_stock order by 1`),
    goods: await rows(`select pipe_type_id, pipe_size_id, quantity_bundles, quantity_bags
                         from finished_goods_stock order by 1,2`),
    reuse: await rows(`select raw_material_id, quantity from reusable_wastage_stock order by 1`),
    daily: await rows(`select * from v_daily_production_summary order by entry_date`),
    machine: await rows(`select * from v_machine_production_summary order by entry_date, machine_id`),
    operator: await rows(`select * from v_operator_production_summary order by entry_date, operator_id`),
    dispatched: await rows(`select * from v_daily_dispatch_summary order by dispatch_date`),
    balance: await rows(`select * from v_production_material_balance order by entry_date, machine_id`),
    factory: await rows(`select * from v_daily_material_balance order by entry_date`),
    weighted: await rows(`select * from v_production_entries_weighted order by id`),
    yields: await rows(`select * from v_batch_yield order by mixture_entry_id`),
    regrind: await rows(`select raw_material_id, quantity, total_consumed_kg
                           from v_recycled_material_stock order by 1`),
  };
  await admin(async () => {
    out.rawReport = await rows(`select * from raw_material_report($1,$1) order by material_code`, [TODAY]);
    out.goodsReport = await rows(`select * from finished_goods_report($1,$1) order by sku`, [TODAY]);
    out.production = await rows(`select * from production_report($1,$1)`, [TODAY]);
    const d = (await one(`select admin_dashboard($1) as j`, [TODAY])).j;
    delete d.unread_notifications;
    out.dashboard = d;
  });
  await ravi(async () => {
    out.operatorHome = (await one(`select operator_dashboard($1) as j`, [TODAY])).j;
  });
  // When a balance last moved is not a figure anybody reports.
  // Nor is the scale a sum of nothing happens to come back with: 0 is 0.000.
  return JSON.parse(JSON.stringify(out, (k, v) => (k === 'updated_at' ? undefined
    : typeof v === 'string' && /^-?\d+(\.\d+)?$/.test(v) ? Number(v) : v)));
}
function same(name, a, b) {
  const wrong = Object.keys(a).filter((k) => JSON.stringify(a[k]) !== JSON.stringify(b[k]));
  check(name, wrong.length === 0, wrong.map((k) =>
    `${k}: ${JSON.stringify(a[k]).slice(0, 160)} -> ${JSON.stringify(b[k]).slice(0, 160)}`).join(' | '));
}
// The other half of the promise: if recording an entry did not move a figure,
// finding it unmoved after a cancellation would prove nothing.
function moved(name, a, b, keys) {
  const still = keys.filter((k) => JSON.stringify(a[k]) === JSON.stringify(b[k]));
  check(name, still.length === 0, `unmoved: ${still.join(', ')}`);
}
const reconciled = async () =>
  (await num(`select count(*) as n from v_stock_reconciliation where not ok`)) === 0;

// Something live to stand beside, so "back to what it was" is not "back to zero".
let standing;
await admin(async () => {
  standing = await material([[RAIZIN, 100], [REGRIND, 20]]);
  await production(standing, 10, 4);
});

// =============================================================================
section('Production');

let before = await figures();
let made;
await ravi(async () => { made = (await production(standing, 7, 3)).id; });
const during = await figures();
moved('recording it moves every production figure', before, during,
  ['goods', 'daily', 'machine', 'operator', 'balance', 'factory', 'weighted',
    'yields', 'goodsReport', 'production', 'dashboard', 'operatorHome']);

let err = await ravi(() => error(() => cancel('PRODUCTION', made)));
check('the operator who recorded it cannot cancel it', err?.code === 'DP004', `${err?.code}`);
err = await admin(() => error(() => cancel('PRODUCTION', made, '   ')));
check('an administrator has to give a reason', err?.code === 'DP005', `${err?.code}`);
same('and neither attempt changed anything', during, await figures());

let done = await admin(() => cancel('PRODUCTION', made, '  Typed 7, meant 17 '));
check('an administrator can cancel it', done.duplicate === false);
same('and every figure is what it was before the entry', before, await figures());
check('the ledgers reconcile', await reconciled());

let row = await admin(() => one(
  `select * from v_production_entries where id=$1`, [made]));
check('the entry is still in the list, marked', row?.cancelled_at != null);
check('with the reason, tidied', row?.cancel_reason === 'Typed 7, meant 17', row?.cancel_reason);
check('and who did it', row?.cancelled_by_name === ADMIN.name, row?.cancelled_by_name);
row = await ravi(() => one(`select * from v_production_entries where id=$1`, [made]));
check('the operator sees that it was cancelled, and why',
  row?.cancelled_at != null && row?.cancel_reason === 'Typed 7, meant 17');

const reversals = await rows(
  `select r.transaction_type, r.packaging, r.bundle_quantity as n, o.bundle_quantity as was
     from finished_goods_transactions r
     join finished_goods_transactions o on o.id = r.reverses_id
    where r.reference_id = $1`, [made]);
check('bundles and bags each have a reversing row that names the original',
  reversals.length === 2 && reversals.every((r) => r.transaction_type === 'CORRECTION' && r.n === -r.was),
  JSON.stringify(reversals));

const after = await figures();
done = await admin(() => cancel('PRODUCTION', made));
check('cancelling twice says so', done.duplicate === true);
same('and moves nothing the second time', after, await figures());
check('nor does it change the reason', (await one(
  `select cancel_reason as r from production_entries where id=$1`, [made])).r === 'Typed 7, meant 17');

const ref = randomUUID();
await admin(async () => {
  const p = await production(standing, 2, 0, ref);
  await cancel('PRODUCTION', p.id);
  const again = await production(standing, 2, 0, ref);
  check('a late retry of a cancelled entry does not bring it back',
    again.duplicate === true && again.id === p.id);
});
same('and the figures stay put', before, await figures());

// =============================================================================
section('Production that has already left the factory');

const spare = await num(`select quantity_bundles as n from finished_goods_stock
  where pipe_type_id=$1 and pipe_size_id=$2`, [TYPE, SIZE]);
let big, lorry;
await admin(async () => {
  big = (await production(standing, 50)).id;
  lorry = await dispatch(spare + 20);
});
before = await figures();
err = await admin(() => error(() => cancel('PRODUCTION', big)));
check('cannot be cancelled', err?.code === 'DP002', `${err?.code} ${err?.message}`);
check('and the message says how much is left and what to do',
  /Only 30 of these 50 bundles are still in stock/.test(err?.message ?? '')
  && /correct entry first/.test(err?.message ?? ''), err?.message);
same('and nothing moved', before, await figures());
await admin(async () => {
  await production(standing, 45);
  await cancel('PRODUCTION', big);
});
check('saving the correct entry first makes room, as it says', (await num(
  `select quantity_bundles as n from finished_goods_stock
    where pipe_type_id=$1 and pipe_size_id=$2`, [TYPE, SIZE])) === 25);
check('the ledgers reconcile', await reconciled());

// =============================================================================
section('Dispatch');

before = await figures();
const sent = await admin(() => dispatch(5, 2));
moved('sending it moves every dispatch figure', before, await figures(),
  ['goods', 'dispatched', 'goodsReport', 'dashboard']);
err = await ravi(() => error(() => cancel('DISPATCH', sent)));
check('an operator cannot cancel a dispatch', err?.code === 'DP004', `${err?.code}`);
await admin(() => cancel('DISPATCH', sent, 'Lorry broke down'));
same('the goods are back and every figure with them', before, await figures());
row = await admin(() => one(`select * from v_dispatch_lines where dispatch_id=$1`, [sent]));
check('the dispatch is still in the list, marked',
  row?.cancelled_at != null && row?.cancel_reason === 'Lorry broke down'
  && row?.cancelled_by_name === ADMIN.name);
check('the ledgers reconcile', await reconciled());

// =============================================================================
section('Material');

before = await figures();
let batch;
await ravi(async () => { batch = await material([[RAIZIN, 500], [REGRIND, 60]]); });
moved('recording it moves every material figure', before, await figures(),
  ['raw', 'balance', 'factory', 'yields', 'regrind', 'rawReport', 'dashboard', 'operatorHome']);
const run = await admin(() => production(batch, 3));
err = await admin(() => error(() => cancel('MATERIAL', batch)));
check('a batch with production on it is refused', err?.code === 'DP014', `${err?.code}`);
check('and the message says what to do first',
  /Cancel that production entry first/.test(err?.message ?? ''), err?.message);
row = await admin(() => one(`select runs, materials, cancelled_at from v_mixture_entries_wide where id=$1`, [batch]));
check('the list knows it has production', Number(row?.runs) === 1);
check('and names each material', JSON.stringify(row?.materials?.map((m) => Number(m.quantity))) === '[500,60]',
  JSON.stringify(row?.materials));

await admin(async () => {
  await cancel('PRODUCTION', run.id);
  await cancel('MATERIAL', batch, 'Wrong machine');
});
same('once that is cancelled the batch can be, and the stock is back', before, await figures());
row = await admin(() => one(`select * from v_mixture_entries_wide where id=$1`, [batch]));
check('the batch is still in the list, marked',
  row?.cancelled_at != null && row?.cancel_reason === 'Wrong machine' && Number(row?.runs) === 0);
check('but is not offered for production', (await num(
  `select count(*) as n from v_batch_yield where mixture_entry_id=$1`, [batch])) === 0);
err = await admin(() => error(() => production(batch, 1)));
check('and is refused if asked for', err?.code === 'DP005' && /cancelled/.test(err?.message ?? ''),
  `${err?.code} ${err?.message}`);
check('the ledgers reconcile', await reconciled());

// =============================================================================
section('A machine whose only entries that day are cancelled');

const quiet = (await one(
  `select ($1::date - n)::text as d from generate_series(8, 29) n
    where not exists (select 1 from v_production_material_balance b
                       where b.entry_date = $1::date - n) limit 1`, [TODAY])).d;
before = await figures();
await admin(async () => {
  const b = (await one(`select public.consume_raw_materials($1,$2,$3::jsonb,$4,null,$5) as j`,
    [MACHINE, SHIFT, JSON.stringify([{ raw_material_id: RAIZIN, quantity: 30 }]), randomUUID(), quiet])).j.id;
  const p = (await one(
    `select public.record_production(p_machine_id=>$1, p_shift_id=>$2, p_pipe_type_id=>$3,
       p_pipe_size_id=>$4, p_bundle_quantity=>1, p_client_ref=>$5, p_mixture_entry_id=>$6,
       p_entry_date=>$7) as j`, [MACHINE, SHIFT, TYPE, SIZE, randomUUID(), b, quiet])).j.id;
  await cancel('PRODUCTION', p);
  check('the day shows the material alone', (await num(
    `select production_count as n from v_production_material_balance where entry_date=$1`, [quiet])) === 0);
  await cancel('MATERIAL', b);
});
same('leave no row of zeros behind', before, await figures());

// =============================================================================
section('Wastage');

for (const [source, reusable, what] of [
  ['RAW_MATERIAL_LOSS', false, 'a spill'],
  ['PRODUCTION_SCRAP', true, 'scrap collected for reuse'],
  ['RAW_MATERIAL_LOSS', true, 'a spill collected for reuse'],
  ['PRODUCTION_SCRAP', false, 'scrap thrown away'],
]) {
  before = await figures();
  const id = await ravi(() => wastage(source, 12.5, reusable));
  moved(`${what} is counted`, before, await figures(), ['dashboard',
    ...(source === 'RAW_MATERIAL_LOSS' ? ['raw', 'rawReport'] : []),
    ...(reusable ? ['reuse'] : [])]);
  await admin(() => cancel('WASTAGE', id, 'Recorded twice'));
  same(`${what}: every figure is back`, before, await figures());
}
row = await admin(() => one(`select * from v_wastage_entries where cancelled_at is not null limit 1`));
check('the entry is still in the list, marked', row?.cancel_reason === 'Recorded twice');

const collected = await admin(() => wastage('PRODUCTION_SCRAP', 40, true));
const pool = await num(`select quantity as n from reusable_wastage_stock where raw_material_id=$1`, [RAIZIN]);
await admin(() => db.query(`select public.consume_reusable_wastage($1,$2,$3)`, [RAIZIN, pool - 10, randomUUID()]));
err = await admin(() => error(() => cancel('WASTAGE', collected)));
check('material already reused cannot be taken back', err?.code === 'DP003'
  && /already been used/.test(err?.message ?? ''), `${err?.code} ${err?.message}`);
check('the ledgers reconcile', await reconciled());

// =============================================================================
section('Reports across a period that has closed');

// A batch from last month, cancelled today. Last month's report has been read
// and must not move; the stock comes back today, as an adjustment.
let old;
await admin(async () => { old = await material([[RAIZIN, 200]]); });
await db.query(`update raw_material_transactions set created_at = created_at - interval '40 days'
  where reference_id=$1`, [old]);
const past = (await one(`select ($1::date - 40)::text as d`, [TODAY])).d;
const report = (from, to) => admin(() => one(
  `select * from raw_material_report($1,$2) where raw_material_id=$3`, [from, to, RAIZIN]));
const pastBefore = await report(past, past);
const todayBefore = await report(TODAY, TODAY);
const wholeBefore = await report(past, TODAY);
await admin(() => cancel('MATERIAL', old));
check("the earlier period's report is unchanged",
  JSON.stringify(pastBefore) === JSON.stringify(await report(past, past)));
const todayAfter = await report(TODAY, TODAY);
check("today's shows the material coming back as an adjustment",
  Number(todayAfter.adjustment_qty) === Number(todayBefore.adjustment_qty) + 200
  && Number(todayAfter.consumed_qty) === Number(todayBefore.consumed_qty)
  && Number(todayAfter.closing_qty) === Number(todayBefore.closing_qty) + 200,
  JSON.stringify([todayBefore, todayAfter]));
const whole = await report(past, TODAY);
check('and a report over both shows it as never consumed',
  Number(whole.consumed_qty) === Number(wholeBefore.consumed_qty) - 200
  && Number(whole.adjustment_qty) === Number(wholeBefore.adjustment_qty)
  && Number(whole.closing_qty) === Number(wholeBefore.closing_qty) + 200,
  JSON.stringify([wholeBefore, whole]));

// =============================================================================
section('There is no other way in');

const victim = await admin(async () => (await production(standing, 1)).id);
for (const [who, as] of [['an operator', ravi], ['an administrator', admin]]) {
  const changed = await as(async () => {
    try {
      return (await db.query(`update production_entries
        set cancelled_at=now(), cancelled_by=$2, cancel_reason='x' where id=$1`, [victim, ADMIN.id])).affectedRows;
    } catch { return 0; }
  });
  check(`${who} cannot mark an entry by hand and skip the stock`, !changed, `${changed}`);
}
err = await ravi(() => error(() => db.query(
  `select app.reverse_movements('production_entries',$1,$2,'x')`, [victim, RAVI])));
check('nor call the reversal on its own', err !== null);
err = await error(async () => {
  await db.exec('set role anon');
  try { await cancel('PRODUCTION', victim); } finally { await db.exec('reset role'); }
});
check('nor do any of it signed out', err !== null, `${err?.code}`);
err = await admin(() => error(() => cancel('PRODUCTION', randomUUID())));
check('an unknown entry is refused', err?.code === 'DP005', `${err?.code}`);
err = await admin(() => error(() => cancel('SALARY', victim)));
check('so is an unknown kind', err?.code === 'DP005', `${err?.code}`);
err = await error(() => db.query(
  `update production_entries set cancelled_at=now() where id=$1`, [victim]));
check('and even the owner cannot leave a cancellation unsigned', err?.code === '23514', `${err?.code}`);

// =============================================================================
section('Running the update again');

before = await figures();
// What a Supabase project does to every new function in public, and this
// harness does not.
await db.query(`grant execute on function public.cancel_entry(text, uuid, text) to anon`);
err = await error(() => applyMigration(db, '0025_cancel_entries.sql'));
check('it applies a second time', err === null, err?.message);
check('and leaves nothing for somebody not signed in', !(await one(
  `select has_function_privilege('anon',
     'public.cancel_entry(text, uuid, text)', 'execute') as yes`)).yes);
same('and changes nothing', before, await figures());

console.log(`\n${'═'.repeat(64)}\n  ${pass} passed, ${fail} failed\n${'═'.repeat(64)}`);
if (fail) {
  for (const f of failures) console.log(`  - ${f}`);
  process.exit(1);
}
