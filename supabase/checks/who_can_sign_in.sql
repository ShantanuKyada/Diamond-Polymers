-- =============================================================================
-- who_can_sign_in.sql — every login, and what stands in its way
--
-- Run in the Supabase SQL editor. Read-only: it changes nothing.
--
-- "password_accepted" is the last time Supabase accepted the password. If it
-- is a moment ago and the app still turned the person away, the password was
-- right and "result" says what was not.
-- =============================================================================
select
  u.email,
  coalesce(
    to_char(u.last_sign_in_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI'),
    'never') as password_accepted,
  p.name  as staff_name,
  p.role::text as opens,
  case
    when u.email_confirmed_at is null then 'EMAIL NOT CONFIRMED'
    when p.id is null                 then 'NOT LINKED to a staff profile'
    when not p.active                 then 'STAFF PROFILE IS SWITCHED OFF'
    when u.last_sign_in_at is null    then 'set up, but the password was never accepted'
    else 'ready'
  end as result
from auth.users u
left join public.profiles p on p.auth_user_id = u.id
order by u.last_sign_in_at desc nulls last, u.email;
