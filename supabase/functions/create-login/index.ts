// create-login — an administrator gives somebody on the roll a login (A57).
//
// Creating a login takes the project's secret key, which must never be in an
// APK. So it happens here, inside Supabase, where that key already is: there is
// nothing to fill in. docs/19-creating-logins.md puts it in place.
//
// It decides for itself whether the caller may do this, so it is safe with
// "Verify JWT" on or off. The secret key is used for two things only: making
// the login, and taking it away again when it could not be attached. The rest
// is asked in the caller's own name, under the caller's own permissions.
//
// No types and no imports, so that supabase/tests can run this very file.

const project = Deno.env.get('SUPABASE_URL');

// Newer projects hold named keys, older ones a single key.
function secretKey() {
  try {
    const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}');
    const key = keys.default ?? Object.values(keys)[0];
    if (key) return key;
  } catch {
    // Not in that form: use the older one.
  }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
}

const refuse = (status, error) => Response.json({ error }, { status });

Deno.serve(async (request) => {
  const secret = secretKey();

  // Asks Supabase something, as whoever [authorization] is.
  async function ask(authorization, method, path, body) {
    const answer = await fetch(project + path, {
      method,
      headers: {
        apikey: secret,
        Authorization: authorization,
        'Content-Type': 'application/json',
      },
      body: body && JSON.stringify(body),
    });
    return { ok: answer.ok, data: await answer.json().catch(() => null) };
  }

  const caller = request.headers.get('Authorization') ?? '';
  const asCaller = (...call) => ask(caller, ...call);
  const asProject = (...call) => ask(`Bearer ${secret}`, ...call);

  const profile = async (columns, column, value) => {
    const found = await asCaller('GET',
      `/rest/v1/profiles?select=${columns}&${column}=eq.${encodeURIComponent(value)}`);
    return found.ok ? found.data[0] : undefined;
  };

  // Who is asking.
  const user = caller.startsWith('Bearer ')
    ? await asCaller('GET', '/auth/v1/user')
    : null;
  if (!user?.ok || !user.data?.id) {
    return refuse(401, 'Please sign in again.');
  }
  const me = await profile('role,active', 'auth_user_id', user.data.id);
  if (me?.role !== 'ADMIN' || me.active !== true) {
    return refuse(403, 'Only an administrator can create a login.');
  }

  // For whom.
  const sent = await request.json().catch(() => null);
  const code = String(sent?.employee_code ?? '').trim();
  const email = String(sent?.email ?? '').trim().toLowerCase();
  const password = String(sent?.password ?? '');
  if (!/^[^\s@]+@[^\s@]+$/.test(email)) {
    return refuse(400, 'Enter a valid email.');
  }
  if (password.length < 6) {
    return refuse(400, 'Use a password of at least 6 characters.');
  }
  const person = await profile('name,auth_user_id', 'employee_code', code);
  if (!person) return refuse(404, `Nobody has the worker ID ${code}.`);
  if (person.auth_user_id) {
    return refuse(409, `${person.name} already has a login.`);
  }

  // Confirmed at once: an administrator is vouching for it, and many of these
  // addresses have no mailbox to confirm from.
  const made = await asProject('POST', '/auth/v1/admin/users',
    { email, password, email_confirm: true });
  if (!made.ok) {
    const { error_code: reason, msg } = made.data ?? {};
    return refuse(422, reason === 'email_exists'
      ? 'That email already has a login. Use "Attach an existing login".'
      : msg || 'Supabase could not create the login. Please try again.');
  }

  const linked = await asCaller('POST', '/rest/v1/rpc/link_profile_to_auth_user',
    { p_employee_code: code, p_email: email });
  if (!linked.ok) {
    // A login that belongs to nobody would only hold on to the address.
    await asProject('DELETE', `/auth/v1/admin/users/${made.data.id}`);
    return refuse(422, linked.data?.message
      || 'The login could not be attached. Please try again.');
  }

  return Response.json({ name: person.name, email });
});
