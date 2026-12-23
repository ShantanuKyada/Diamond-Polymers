# Creating staff logins from the app

**Employees → a person → ⋮ → Create a login** needs one small function in
Supabase. It is put there once, takes about five minutes, and needs no new APK.

There is no key to copy. The function runs inside Supabase, which gives it the
project's own.

## Put it in place

1. Supabase → **Edge Functions** → **Deploy a new function** → **Via Editor**.
2. Name it exactly `create-login`.
3. Delete the example code. Paste all of
   `supabase/functions/create-login/index.ts` in its place.
4. **Deploy function**.

## Try it

In the app, signed in as an administrator: **More → Employees**, somebody who
says **No login**, **⋮ → Create a login**. Type an email and a password, and tell
them both. Then sign in as them on another phone.

| What the app says | What to do |
|---|---|
| "This has not been set up in Supabase yet" | The name is not exactly `create-login`, or it is not deployed. If both are right, open the function's settings and turn **Verify JWT** off: the function checks who is asking by itself |
| "Only an administrator can create a login" | The person signed in has "Their own work" as App access |
| "That email already has a login" | It was made in Supabase before. Use **⋮ → Attach an existing login** |
| Anything about the password | It is the rule set in Supabase for passwords |

An administrator is made the same way: set **App access** to "The whole factory"
under **Edit details**, then create the login.

A made-up email such as `ravi@factory.local` works for signing in. It cannot
receive a code when the password is forgotten (`docs/18-password-reset-email.md`).
