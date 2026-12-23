# Sending password reset codes

"Forgot password?" emails a code. Supabase's own email service only writes to
members of your Supabase team, two emails an hour, so staff get nothing until an
email account is connected. This is done once, takes about ten minutes, and does
not need a new APK.

## 1. An email account to send from

Any provider with SMTP will do. With Gmail:

1. Use an account that belongs to the business, not to a person.
2. Google Account → Security → turn on **2-Step Verification**.
3. Go to `myaccount.google.com/apppasswords`, create one called "Factory app"
   and copy the 16 letters. This is not the normal Gmail password.

## 2. Connect it

Supabase → **Authentication → Emails → SMTP Settings** → turn on custom SMTP:

| Field | With Gmail |
|---|---|
| Sender email | the Gmail address |
| Sender name | Diamond Polymers |
| Host | `smtp.gmail.com` |
| Port | `465` |
| Username | the Gmail address |
| Password | the 16-letter app password |

The password goes in this form only: not in the app, GitHub or a chat.

## 3. Put the code in the email

Supabase → **Authentication → Emails → Templates → Reset password**. The one
that comes with Supabase holds a link, which this app does not use.

Subject:

```
Your code for the factory app
```

Body:

```html
<h2>Set a new password</h2>
<p>Type this code in the app:</p>
<p style="font-size: 28px; letter-spacing: 4px"><strong>{{ .Token }}</strong></p>
<p>It works once, for one hour. If you did not ask for it, ignore this email.</p>
```

`{{ .Token }}` has to stay exactly as it is.

## 4. Try it

On the phone: **Forgot password?** → your email → **Send code** → the code and a
new password → **Save and sign in**.

| What happens | What to do |
|---|---|
| "The app cannot send email yet" | Step 2 is not saved, or the app password is wrong |
| The email has a link and no code | Step 3 is not saved |
| No email | Look in Spam. Check that the address is under Authentication → Users; the app does not say when it is not |
| "Too many tries" | One code a minute for each person. Wait and try again |

## Staff without a real email address

A code cannot reach a made-up address such as `ravi@factory.local`. Change it to
a real one, or set a password for them in the SQL editor:

```sql
update auth.users
set encrypted_password = extensions.crypt('the new password', extensions.gen_salt('bf'))
where email = 'their login email';
```

Then have them sign in with it, and clear the editor. This is the usual way in
Supabase; it has not been tried on this project yet.
