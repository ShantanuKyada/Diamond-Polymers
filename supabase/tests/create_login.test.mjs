// The Edge Function an administrator creates logins with (A57).
//
// Runs the very file that is pasted into Supabase. Everything it asks of the
// database is answered by the real one, as whoever asked; Supabase Auth, which
// PGlite does not have, is stood in for by the few lines in `auth()`.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { build, asUser, SUP } from './harness.mjs';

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

const db = await build({ quiet: true });
const one = async (s, p = []) => (await db.query(s, p)).rows[0];

const ADMIN = randomUUID(), RAVI = randomUUID(), STRANGER = randomUUID();
await db.query(`insert into auth.users (id, email) values
  ($1,'admin@dp.local'), ($2,'ravi@dp.local'), ($3,'stranger@dp.local')`,
  [ADMIN, RAVI, STRANGER]);
await db.query(`update profiles set auth_user_id=$1 where employee_code='EMP-001'`, [ADMIN]);
await db.query(`update profiles set auth_user_id=$1 where employee_code='EMP-101'`, [RAVI]);

// ── Supabase, as the function sees it ────────────────────────────────────────

const env = {
  SUPABASE_URL: 'https://project.test',
  SUPABASE_SERVICE_ROLE_KEY: 'old-secret',
};
let calls = [];
let refuseLogin = null;   // [status, body] Supabase Auth answers with
let refuseLink = false;

const reply = (status, body) => new Response(JSON.stringify(body), { status });

async function auth(method, path, bearer, body, secret) {
  if (path === '/auth/v1/user') {
    const known = await one('select id, email from auth.users where id::text = $1', [bearer]);
    return known ? reply(200, known) : reply(403, { error_code: 'bad_jwt' });
  }
  // Everything else needs the secret key, in both places.
  if (bearer !== secret) return reply(403, { error_code: 'not_admin' });
  if (method === 'POST') {
    if (refuseLogin) return reply(...refuseLogin);
    if (await one('select 1 from auth.users where email = $1', [body.email])) {
      return reply(422, { error_code: 'email_exists', msg: 'already registered' });
    }
    return reply(200, await one(
      'insert into auth.users (email) values ($1) returning id, email', [body.email]));
  }
  await db.query('delete from auth.users where id = $1', [path.split('/').pop()]);
  return reply(200, {});
}

async function rest(url, bearer, body) {
  return asUser(db, bearer, async () => {
    try {
      if (url.pathname.endsWith('/rpc/link_profile_to_auth_user')) {
        if (refuseLink) return reply(400, { message: 'That login is already linked to EMP-101.' });
        return reply(200, (await one('select public.link_profile_to_auth_user($1,$2) as j',
          [body.p_employee_code, body.p_email])).j);
      }
      const [[, columns], [column, value]] = [...url.searchParams];
      const { rows } = await db.query(
        `select ${columns} from public.profiles where ${column}::text = $1`, [value.slice(3)]);
      return reply(200, rows);
    } catch (e) {
      return reply(400, { code: e.code, message: e.message });
    }
  });
}

globalThis.fetch = async (address, { method, headers, body }) => {
  const url = new URL(address);
  const sent = body && JSON.parse(body);
  const bearer = headers.Authorization.replace('Bearer ', '');
  calls.push({ call: `${method} ${url.pathname}`, bearer, sent });
  const secret = env.SUPABASE_SECRET_KEYS
    ? JSON.parse(env.SUPABASE_SECRET_KEYS).default : env.SUPABASE_SERVICE_ROLE_KEY;
  if (headers.apikey !== secret) return reply(401, { message: 'Invalid API key' });
  return url.pathname.startsWith('/auth/')
    ? auth(method, url.pathname, bearer, sent, secret)
    : rest(url, bearer, sent);
};

let handle;
globalThis.Deno = { env: { get: (name) => env[name] }, serve: (fn) => { handle = fn; } };
const source = readFileSync(join(SUP, 'functions/create-login/index.ts'), 'utf8');
await import(`data:text/javascript,${encodeURIComponent(source)}`);

async function create(as, body) {
  calls = [];
  const answer = await handle(new Request('https://project.test/functions/v1/create-login', {
    method: 'POST',
    headers: as ? { Authorization: `Bearer ${as}` } : {},
    body: typeof body === 'string' ? body : JSON.stringify(body),
  }));
  return { status: answer.status, ...(await answer.json()) };
}

const loginOf = async (code) => (await one(
  `select u.email from profiles p left join auth.users u on u.id = p.auth_user_id
    where p.employee_code = $1`, [code])).email;
const logins = async () => (await one('select count(*)::int as n from auth.users')).n;
const suresh = { employee_code: 'EMP-103', email: ' Suresh@DP.local ', password: 'suresh-1' };

// ── Who may ──────────────────────────────────────────────────────────────────

section('Who may create a login');
const before = await logins();
for (const [who, as, status] of [
  ['nobody signed in', null, 401],
  ['a made-up session', 'nonsense', 401],
  ['an operator', RAVI, 403],
  ['a login with no staff profile', STRANGER, 403],
]) {
  const r = await create(as, suresh);
  check(`${who} is refused`, r.status === status && r.error, JSON.stringify(r));
}
await db.query(`update profiles set active = false where employee_code = 'EMP-001'`);
const left = await create(ADMIN, suresh);
check('an administrator who is off the roll is refused', left.status === 403, JSON.stringify(left));
await db.query(`update profiles set active = true where employee_code = 'EMP-001'`);
check('and none of them made one', await logins() === before);

// ── What is sent ─────────────────────────────────────────────────────────────

section('What an administrator can get wrong');
for (const [what, change, status, text] of [
  ['no email', { email: '' }, 400, 'valid email'],
  ['an email with a space', { email: 'a b@c.d' }, 400, 'valid email'],
  ['a short password', { password: 'abc' }, 400, 'at least 6'],
  ['a worker ID nobody has', { employee_code: 'EMP-999' }, 404, 'EMP-999'],
  ['somebody who has a login', { employee_code: 'EMP-101' }, 409, 'already has a login'],
  ['an email that has a login', { email: 'ravi@dp.local' }, 422, 'Attach an existing login'],
]) {
  const r = await create(ADMIN, { ...suresh, ...change });
  check(`${what}: says so`, r.status === status && r.error.includes(text), JSON.stringify(r));
}
check('something that is not JSON is refused', (await create(ADMIN, 'hello')).status === 400);
refuseLogin = [422, { error_code: 'weak_password', msg: 'Password should contain a number.' }];
const weak = await create(ADMIN, suresh);
check("the project's own password rule is passed on",
  weak.status === 422 && weak.error === 'Password should contain a number.', JSON.stringify(weak));
refuseLogin = null;
check('and none of that made one', await logins() === before);

// ── It works ─────────────────────────────────────────────────────────────────

section('A login, attached');
const done = await create(ADMIN, suresh);
check('it is created', done.status === 200 && done.email === 'suresh@dp.local', JSON.stringify(done));
check('and belongs to that person', await loginOf('EMP-103') === 'suresh@dp.local');
const making = calls.find((c) => c.call === 'POST /auth/v1/admin/users');
check('confirmed, with the password that was typed',
  making.sent.email_confirm === true && making.sent.password === 'suresh-1');
check('the secret key does that and nothing else',
  calls.filter((c) => c.bearer === 'old-secret').length === 1
  && calls.filter((c) => c.bearer === ADMIN).length === 4, JSON.stringify(calls.map((c) => c.call)));
check('a second one for the same person is refused',
  (await create(ADMIN, { ...suresh, email: 'other@dp.local' })).status === 409);

section('When it cannot be attached');
refuseLink = true;
const n = await logins();
const undone = await create(ADMIN, { ...suresh, employee_code: 'EMP-104', email: 'x@dp.local' });
check('it says why', undone.status === 422 && undone.error.includes('EMP-101'), JSON.stringify(undone));
check('and the login is taken away again', await logins() === n && await loginOf('EMP-104') === null);
refuseLink = false;

section('The newer kind of key');
env.SUPABASE_SECRET_KEYS = '{"default":"new-secret"}';
const newer = await create(ADMIN, { ...suresh, employee_code: 'EMP-104', email: 'x@dp.local' });
check('is used when the project has one', newer.status === 200
  && calls.some((c) => c.bearer === 'new-secret'), JSON.stringify(newer));

console.log(`\n${'='.repeat(60)}\n  ${pass} passed, ${fail} failed\n${'='.repeat(60)}`);
if (fail) { for (const f of failures) console.log(`  - ${f}`); process.exit(1); }
process.exit(0);
