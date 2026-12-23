# Packaging, Two Shifts, and Admin-Only Material Entry

Covers the ERP change request of September 2026: bags alongside bundles, the
type → size → packaging mapping, a fixed two-shift master, wastage usage on
production entries, self-service profiles, the weekly My Entries view,
admin-only material entry, and attendance on the operator home.

Database: `supabase/migrations/0015_packaging_shifts_access.sql`.
Tests: `supabase/tests/packaging_access.test.mjs`.

Each decision below continues the register in `01-ambiguities-and-decisions.md`.

---

## A24. Where the packaging mapping lives — RESOLVED

The request asks for a "Type Master" with sizes configured under each type,
each carrying pipes-per-bag and pipes-per-bundle.

That structure already exists. `pipe_types` is the type master, and
`pipe_products` is one row per (type, size) — which is exactly "a size
configured under a type". It already carries `pipes_per_bundle`.

**Decision:** add `pipes_per_bag` to `pipe_products`. No new table. A second
mapping table keyed by the same pair would give every product two sources of
truth for its packaging, and they would drift.

The Products screen is regrouped by type so it reads as the requested
Type → Size → Packaging hierarchy. New sizes are still created once in the
Pipe Sizes master and then mapped under whichever types use them, so a size
shared by two types is not defined twice.

## A25. Bags are their own stock, not a conversion of bundles — RESOLVED

Two ways to model "20 bundles and 10 bags":

1. Count everything in pipes and treat bundles and bags as views of one pool.
2. Keep a bundle balance and a bag balance per product.

**Decision: (2).** Packed goods are physically in one packaging. A bundle on
the floor cannot be dispatched as bags without somebody unpacking and repacking
it, so a single pipe pool would let the system approve a bag dispatch the
storeroom cannot fill.

- `finished_goods_stock.quantity_bags` sits beside `quantity_bundles`.
- `finished_goods_transactions.packaging` (`BUNDLE` / `BAG`) says which balance
  a ledger row moved. Existing rows default to `BUNDLE`, so history is unchanged.
- Every reader that sums the ledger now filters by packaging —
  `v_stock_reconciliation` and `finished_goods_report()` included — otherwise a
  bag movement would have been silently counted as bundles.

Repacking bundles into bags is not modelled. If it happens, it is two
adjustments, one per packaging.

## A26. The mapping is used, not just stored — RESOLVED

"Use these mappings to calculate or validate the corresponding bags/bundles":

- **Validate.** A product can be produced or dispatched in bags only once both
  `pipes_per_bag` and `pipes_per_bundle` are configured. Bundles keep working
  without them, because every existing product and record predates the mapping.
- **Calculate weight.** A bag's weight is derived as
  `bundle_weight_kg × pipes_per_bag ÷ pipes_per_bundle` and snapshotted on the
  entry, exactly as bundle weight already is.
- **Calculate pipes.** Screens show the pipe count a quantity represents.

## A27. Production records bags too — RESOLVED (necessary consequence)

The request adds bags to dispatch but not explicitly to production. Bag stock
only ever comes from production, so without this every bag dispatch would fail
with zero stock.

**Decision:** production entries carry `bag_quantity` beside `bundle_quantity`.
Either may be zero; at least one must not be.

`output_weight_kg` is redefined to include bag output. It is a stored generated
column, so it was dropped and re-added with the new expression, and the three
views that read it were recreated verbatim. Every weight report — the material
balance, yield, the variance view and `production_report()` — is therefore
correct for bag production without any change to its own logic.

## A28. "Wastage material used" does not move stock — RESOLVED (assumption)

This is a different figure from the existing `wastage_quantity`:

| Column | Meaning |
|---|---|
| `wastage_quantity` | scrap **generated** by the run |
| `wastage_used_kg` | recycled material **consumed** by the run |

Recycled material is an ordinary raw material (A20) and its consumption is
recorded through Material Entry, which is now admin-only (A30). If the
production entry also deducted it, the same kilograms would leave stock twice.

**Decision:** the production entry records the declaration — `wastage_used`
and `wastage_used_kg` — for reporting and analysis, and moves no stock. The
database enforces the shape: `No` means the quantity is null, `Yes` means it is
greater than zero. A `No` with a quantity is refused rather than quietly
discarded.

## A29. Exactly two shifts — RESOLVED

Enforced by a trigger on `shifts`, not only by hiding a button:

- Only rows named Morning or Night can be created.
- They cannot be renamed, switched off or deleted.
- Any other shift cannot be switched back on.
- Times stay editable.

The legacy **Afternoon** shift is deactivated, not deleted — historical entries
reference it and must keep resolving. Open machine assignments that pointed at
it have their shift cleared, and administrators get a notification saying how
many need reassigning.

A second trigger refuses **new** entries (production, material, wastage,
shredding, attendance) against anything but an active Morning or Night shift.
It fires on insert only, so existing records are untouched.

Seeded times are Morning 06:00–18:00 and Night 18:00–06:00, since two shifts
must now cover the day. They are editable.

## A30. Material Entry is admin-only — RESOLVED

- `consume_raw_materials()` now calls `app.require_admin()`. An operator
  calling it directly over REST gets DP004. There was already no INSERT policy
  on the mixture tables, so the function was the only write path.
- The route moves from `/op/mixture` to `/admin/material`. The router's prefix
  guard sends an operator away from `/admin/*`, so the screen is unreachable
  even by typing the path.
- The operator bottom bar loses its Material tab and the home page loses the
  Raw Material Entry card.
- The admin chooses the machine. The batch is attributed to the operator
  currently assigned to that machine, or to the admin if nobody is.

Operators can still **read** consumption attributed to them — the home page's
"Material used today" is information, not entry.

## A31. Self-service profile — RESOLVED

`update_my_profile(p_name, p_phone)` changes the caller's name and phone and
nothing else. No UPDATE policy was opened on `profiles`: a policy would have
let an operator write their own `role` column too.

Phone numbers may be cleared. Otherwise, after stripping spaces and hyphens,
they must be 10–15 digits with an optional leading `+`.

## A32. My Entries shows seven days, oldest first — RESOLVED

"Last 1 week / 7 days" is today plus the six days before it. "Chronological
order" is taken literally: oldest day at the top, entries within a day in the
order they were recorded. Row level security already limits the rows to the
signed-in operator; the screen filters by the operator's own id as well.

## A33. Attendance on the operator home is read-only — RESOLVED

The request lists information to show — today's status, check-in and
check-out, recent attendance — so the section shows exactly that, from
`v_attendance_days`, which row level security already limits to the person
signed in. No punch button was added; that would be a new capability rather
than the information asked for.

---

## Verification

Database — `cd supabase/tests && npm test`, real Postgres in-process (PGlite):

| Suite | Checks |
|---|---|
| manufacturing | 70 |
| payroll | 52 |
| app contract (every column and RPC parameter the app uses) | 59 |
| **packaging and access (this change)** | **78** |

The new suite covers each scenario the request lists — bundles only, bags only,
both, different types and sizes, wastage used and not used, Morning and Night,
several operators, admin against operator — plus atomicity (a dispatch short on
bags moves no stock at all), per-packaging ledger reconciliation, and the
upgrade of a live database that still has an Afternoon shift and history
recorded against it.

App — `cd app && flutter analyze && flutter test`: no issues, 103 tests.
`test/change_request_test.dart` drives the demo app end to end: the operator
bottom bar, attendance on the home page, bags offered only for bagged
products, the wastage question gating its quantity, the seven-day
chronological My Entries, profile editing and its validation, and the fixed
shift master.

## Applying to an existing project

Run `0015_packaging_shifts_access.sql` in the SQL editor after 0014. It is
safe on a database with history: existing entries and dispatches keep their
meaning, the Afternoon shift is switched off rather than deleted, and any
operator assigned to it is left without a shift and reported to
administrators in the notification centre.

---

# September 2026, second change request

## A34. Material Entry returns to the operator — RESOLVED (reverses A30)

**A30 was wrong about who does this job.** It moved Material Entry to
administrators on the reasoning that drawing down raw stock is an
administrative act. The factory's answer: every operator has their own machine
and is the person physically loading it, so routing the record through an
administrator produced late entries, not safer ones — the material moves whether
or not anybody is free to write it down.

**Decision:** an operator records material for **their own assigned machine**.
An administrator keeps every power they had, including recording for any machine
and naming the operator.

The boundary did not disappear; it moved from *"administrators only"* to *"your
own machine only"*, which is narrower than A30 for everybody except the person
standing at the machine. `consume_raw_materials()` now routes non-admins through
`app.assert_can_record()` — the same guard `record_production()` has always used,
so the two halves of production are finally governed by one rule instead of two:

| Attempt | Result |
|---|---|
| Operator records their own machine | allowed |
| Operator records another machine | `DP006` |
| Operator records for another person | `DP004` |
| Administrator records any machine | allowed |

Unchanged: there is still no INSERT policy on the mixture tables, so the
function remains the only write path; the basket is still validated whole before
anything is deducted; and the client reference still makes a retry safe.

**In the app:** the operator bottom bar regains a **Material** tab, placed
*before* Production because that is the order the work happens in. The machine is
stated rather than chosen — a disabled dropdown would invite tapping, and the
database would refuse any other machine anyway. One screen serves both callers
(`MaterialEntryMode`), since only the source of the machine differs.

Migration `0016_operator_material_entry.sql`. It replaces one authorisation
block and nothing else.

## A35. "Settings" renamed to "Configuration" — RESOLVED

The **More → System → Settings** entry held the factory's catalogues (products,
pipe types, sizes, raw materials, shifts) and the rules the database calculates
by. None of that is a preference, and the name sent people looking for something
else. Renamed to **Configuration**; the route stays `/admin/settings`, which is
internal.

## A36. Dispatch paperwork is a challan, not an invoice — RESOLVED

The factory asked for "an invoice with all the details" attached to a dispatch.
There are no prices anywhere in this system — accounting and GST were excluded
by design — so an invoice in the strict sense could not be produced without a
price list, GST rates, HSN codes and a statutory numbering series.

**Decision:** produce a **delivery challan** now, and build it so prices can be
added later without redrawing it. That matches how most factories already work:
the challan travels with the goods, accounts raise the tax invoice separately.

The document states plainly on its face: *"Not a tax invoice. Issued for
delivery of goods only."* — so nobody files it as one.

**Designed for the later addition.** The line table is assembled from a list of
column descriptors, so a rate and an amount become two more entries plus a
totals block. The header, the layout and the sharing path do not change.

**The number is derived, not counted.** `DC-20260926-A1B2` — prefix, dispatch
date, and four characters from the dispatch id. A statutory sequential series
needs decisions this project has not taken (when it resets, what happens to a
cancelled number, who owns the gap), and those belong with the invoice work.
Deriving it means the number on the paper always leads back to exactly one
record, which is what makes a challan useful in a dispute.

**The factory's own details are configuration** (`0017_factory_identity.sql`):
address, phone, GSTIN, challan prefix and an optional footer, all editable under
Configuration. They default to blank, so an unfinished challan looks unfinished
rather than carrying a convincing placeholder out to a buyer. A blank GSTIN line
is omitted entirely rather than printed empty.

A missing address warns but does not block — the lorry is waiting, and a challan
with a visible gap beats no challan.

Shared or printed through `printing`, which covers WhatsApp, email and a printer
from one sheet and works with no signal.

## A37. A production run belongs to the batch that fed it — RESOLVED (answers A12)

A12 left this open on purpose:

> "The factory has not defined a recipe, a batch yield, or whether one mix feeds
> several entries. `production_entries.mixture_entry_id` is deliberately **not**
> added, because that column would encode a guess about the process."

The factory has now described the process, and it is the obvious one: an
operator comes on shift, charges the machine with raizin, colour and the rest,
records that, runs the machine, and records the output when it is done. Two
halves of one run.

**Decision:** `production_entries.mixture_entry_id`, and production is refused
without it.

### What it buys

Yield for **this batch**, not an average over a machine-day.
`v_production_material_balance` answers *"did this machine balance today"*;
`v_batch_yield` answers *"did this run go well"*, which is the question an
operator can still do something about.

### The three shape decisions, as the factory answered them

| Question | Answer | How it is enforced |
|---|---|---|
| Can one batch feed several runs? | Usually one, but do not forbid it | No constraint. The screen offers the newest batch and marks one that has already produced. A batch yielding two sizes is two entries by A11. |
| Is the link required? | Yes, refuse without it | `DP012`, configurable through `production_requires_batch` |
| Which batches may be chosen? | Any recent one on the same machine | Only the machine is checked |

The time window is deliberately loose. Constraining it to the same shift or date
would refuse the ordinary case of a machine charged near the end of a shift and
run out in the next — which the Night shift, crossing midnight, does every time.

### History

The column is **nullable**. The 26 production entries recorded before this
migration have no batch, and inventing one would be worse than admitting the
gap: `v_batch_yield` simply does not see them, while the daily material balance
still does. Nothing goes missing; it is only not attributable to a batch.

### In the app

The production screen picks the newest batch on the machine by default, because
that is almost always the one just charged. With no batch at all it does not
show a dead dropdown — it offers the Material tab, which is where the operator
has to go anyway.

The demo twin enforces the same rule. It previously kept no batches at all,
because nothing read them back; it does now, or the demo APK would contradict
the live one.

Migration `0018_production_batch_link.sql`.

---

## A38. Payroll is a salary, less what was taken — RESOLVED

The factory described how they actually pay people:

> "Every worker is assigned some salary — say worker A has 1000 for the month.
> He gets that at the end of the month. If he needs some of it mid-month he
> asks, we give him 300, and we reduce it from his monthly salary. Just like
> this."

That is the entire calculation:

```
net payable = monthly salary − advances taken − deductions entered by hand
```

What migrations 0012–0014 built was an engine for a different factory: one that
prorates pay by days present and pays statutory overtime at twice the derived
hourly rate. Neither rule is used here.

**Decision:** remove them rather than switch them off. A dormant rule is one
somebody later assumes is running, and five settings that nothing reads are five
promises the system has stopped keeping.

### The one thing that had to be asked

The description above says what happens to somebody who takes money early. It
does not say what happens to somebody who is away for three weeks — and the
answer decides whether attendance can be cut loose from pay at all.

Two readings were possible: absence still reduces pay automatically, or it is
judged case by case. They were put as exactly that, and the factory confirmed
(1 October 2026) the second:

> **No automatic proration.** A long absence is handled by entering a one-off
> deduction for that month, by hand. That is the only manual lever; overtime,
> bonus schemes and attendance-based proration all go.

This is recorded because it is not recoverable from the code. A future reader
finding that `attendance_days` exists, is populated, and is ignored by
`run_payroll()` would reasonably suspect a bug. It is not one.

### What went

| Removed | Why |
|---|---|
| `basic_amount`, `gross_amount` | With nothing added and nothing prorated, both were always the monthly salary |
| `payable_days`, `present_days`, `absent_days`, `calendar_days` | Attendance does not move the figure |
| `overtime_hours`, `overtime_amount`, `overtime_rate_per_hour` | No overtime is paid |
| `additions_amount`, and BONUS / INCENTIVE adjustments | Nothing adds to a salary |
| `salary_structures.overtime_rate_per_hour`, `.standard_hours_per_day` | A salary is a number, not a structure of rates |
| `payroll_fixed_days`, `payroll_overtime_multiplier`, `payroll_proration_basis`, `payroll_unmarked_day_policy` | Every one of them drove the above |

### What stayed, and why

**Advances**, ledgered exactly as before. This is the part the factory actually
described, and the part that has to be right: every movement is a row carrying
the balance before and after it, recovery is capped so a payslip can never come
out negative, and the remainder carries to the next month.

**One deduction, entered by hand.** This is how a long absence is handled — a
judgement made case by case, not a figure computed from a register. It is the
only manual lever left in the calculation.

**Draft and finalise.** Not ceremony: finalising is the single point at which
the recoveries shown on the payslips actually come off the advance ledger, so
recalculating a draft — which happens freely — can never take the same money
twice.

**Attendance.** `punch_in`, `punch_out`, `set_attendance` and the register are
untouched, and the factory can still see who was in. It simply no longer decides
pay. The two were coupled and the factory says they are not.

### One thing the module never had

A deduction could be added and never taken back: `staff_adjustments` is
admin-readable with no write path but `add_staff_adjustment`. Under the old
engine a mistyped one was merely wrong on a payslip. Under this one a deduction
larger than the salary stops the month's payroll — the run refuses it by name
rather than storing a negative payslip — and with no way to remove it the month
would be stuck.

`remove_staff_adjustment()` closes that: administrators only, refused once the
month is finalised, and safe because a draft's payslips are rebuilt from scratch
on every run.

### In the app

Salary was a read-only screen, so no salary could ever be set from the app and
the payslip list was always going to be empty. It is now the three things an
administrator does, in the order the work happens:

| Tab | What it does |
|---|---|
| **Pay** | Pick a month, calculate it, read the payslips, finalise |
| **Advances** | Give somebody part of their salary before salary day |
| **Salaries** | What each person is on; set it or change it |

A raise is still never an edit. The database closes the old period and opens a
new one, so a payslip already issued keeps the rate it was paid at — and
`v_staff_pay` reports the salary **in force today**, with a raise dated ahead
shown separately, so the roster never reads a future figure as this month's pay.

Anybody with no salary set is named on the Salaries tab rather than silently
left off the payroll.

### History

None to migrate. Every payroll table was empty on the live project when this was
applied: no payslip, salary structure, advance, adjustment or attendance row
existed, so the module was rebuilt rather than converted.

Migration `0019_simple_payroll.sql`.

---

## A39. Paying the salary — RESOLVED

A38 worked out what a worker is owed. It had no way to record that they were
actually paid, so every payslip sat at "owed" forever and the factory kept the
real answer somewhere else. The request that followed asked for worker profiles,
individual salary dates, per-month tracking of advances and payments, and a PDF
salary slip.

### The one idea the whole thing rests on

An advance and a salary payment are **the same act** — money handed to a worker
— separated only by when it happens. The factory described it in exactly those
terms:

> "Worker A has a monthly salary of ₹5,000 and receives a ₹2,000 advance during
> the month… Monthly Salary ₹5,000, Advance Paid ₹2,000, Remaining Salary
> ₹3,000. When the salary date arrives, the admin can record the remaining
> ₹3,000 payment, completing that month's salary."

So they are not modelled twice. An advance already reduces `net_payable` through
the advance ledger built in 0012; `salary_payments` records what is handed over
after that:

```
monthly salary        5000   salary_structures
− deductions             0   staff_adjustments
− advance taken       2000   advance_transactions   (recovered on finalise)
= net payable         3000   payslips
− paid                3000   salary_payments        ← new in 0020
= outstanding            0
```

**Decision:** one ledger per kind of movement, and every rupee in exactly one of
them. The brief asked to "support multiple advances and partial salary payments
without double-counting transactions" — this makes double-counting structurally
impossible rather than merely unlikely, because there is no second place a
payment could be recorded.

### Why a payment needs a finalised month

A draft is rebuilt from scratch on every run and its figures move. Paying
against a number that can still change is how a system ends up paying one
amount and reporting another, so `record_salary_payment()` refuses a draft and
says to finalise first.

The foreign key is `ON DELETE RESTRICT` rather than `CASCADE`. `run_payroll()`
deletes a draft's payslips to rebuild them, and paying needs a finalised month,
so the restriction never fires in normal use. It is there so that a later change
breaking that rule fails loudly instead of quietly deleting what somebody was
paid.

### Payment status

| Status | Means |
|---|---|
| `DRAFT` | The month is not agreed yet. Nothing is payable. |
| `UNPAID` | Agreed and owed in full. |
| `PARTIAL` | Something has been handed over, not all of it. |
| `PAID` | Nothing left. |

`DRAFT` is a separate state on purpose. A draft payslip with nothing paid
against it would otherwise read as `UNPAID` — as a debt — when in fact nobody
has decided the figure yet.

A salary entirely drawn as advances comes out `PAID` with no payment recorded,
which is the honest answer: the money went out, just earlier in the month.

### The profile fields payroll needed

`profiles.joined_on` and `profiles.salary_day`, both **nullable**. The staff
already on the roll have no recorded joining date, and inventing one would put a
false fact in a record the factory may rely on. A null salary day means "no
fixed day", which is reported as such rather than defaulted to the 1st.

A salary day is on `profiles`, not `salary_structures`: changing *when* somebody
is paid is not a pay revision and should not create a new effective-dated row.
A day past the end of a short month is clamped — somebody paid on the 31st is
due on the 28th of February — by `app.salary_due_on()`.

### One admin action, one transaction

The profile editor now carries a monthly salary, which lives in an
effective-dated table rather than on the row. Doing that as two calls from the
app would let the profile save and the salary fail, leaving a worker on the roll
at the wrong money with nothing to say why. `save_worker_profile()` does both or
neither.

It writes a salary row **only when the figure changed**. Re-saving a profile
must not litter the salary history with revisions that changed nothing, or a
real raise becomes impossible to find.

### Correcting a payment

A reversal, never an edit: a negative row pointing at what it reverses, with a
unique index so a double tap cannot reverse twice. The question "what did we pay
this worker in October" has to keep the same answer a year from now — including
the wrong payment and its correction. The slip prints both.

### The salary slip

A worker asks "why is this the amount?", so the slip does not print a single net
figure and stop. It carries the monthly salary, every advance with its date,
anything deducted, every payment with its date, what is left, and the status.
Somebody who took ₹2,000 mid-month can see exactly that on the day they were
paid the rest.

Where the advances listed do not add up to what the payslip recovered — because
some of it was brought forward from an earlier month — the slip says so rather
than printing a list that does not reconcile with the figure above it.

### A defect this uncovered

The `pdf` package draws with Helvetica unless a font is bundled, and **Helvetica
has no rupee sign and no em dash**. It drops what it cannot draw and only warns
on a console nobody reads.

A salary slip would have printed `5,000.00` with no currency at all. Worse, the
delivery challan from A36 has been printing `Type  Size` with a hole in it since
the day it shipped — nobody noticed because the surrounding text still looked
fine.

`Fmt.pdfSafe()` is now the single place that decides what reaches a page, and
both documents route every string through it, including the names, addresses and
notes the factory types. `Fmt.pdfMoney()` spells ₹ as "Rs.", which is what
Indian salary slips print anyway.

**The residual limit, stated rather than hidden:** a name in Gujarati or
Devanagari is *dropped*, not printed wrongly. The employee code beside it is
always ASCII, so the worker on the slip stays identifiable. If the factory ever
enters non-Latin names, the real fix is bundling a Unicode font — a few hundred
kilobytes in every APK, which is a decision for them rather than a default.

### In the app

**More → Operators** creates and edits workers, now with a joining date, a
monthly salary and a salary day. The roster shows each person's salary, or says
plainly that they have none — which is what keeps somebody off the payroll, so
it belongs where it can be seen rather than discovered at month end.

**Salary → Pay** gains, per payslip: paid, outstanding, a payment status chip, a
**Pay** action that records a full or partial payment and shows the history
behind it, and a **Slip** action that shares or prints the PDF. The month's
header shows what has been paid and how many workers are settled.

**Profile → My pay** is the worker's own side of it, reached from Profile rather
than made a sixth bottom-bar tab — five is already tight on a 360px phone, and
pay is a personal thing, which is what that screen is for. It shows the working
rather than a figure: the month's salary, what they took during the month,
anything deducted, what is left, and when each payment arrived. They can produce
their own slip; the policies already allowed it. The operator Home shows a row
only when something is owed, so a screen whose point is one tap to record work
does not grow a line that permanently says "nothing".

**Draft months are left out of the worker's view entirely.** A figure the office
has not agreed yet can still change, and showing it to a worker would read as a
promise.

That screen exposed a gap in the demo twin rather than in the database: the
store has no row level security, so in demo mode the operator's pay screen would
have listed the whole factory's wages — the precise leak those policies exist to
prevent, in the build that gets handed to people. The payroll twins now apply the
same rule the policies do, and `demoScope` takes who is acting.

Migration `0020_worker_profiles_and_salary_payments.sql`.

---

## A40. Employee types, any machine, leaving, and tablets — RESOLVED

Four changes asked for together. Three are related — they are all about who a
person is and what they may do — and the fourth is about screen size.

### Role is not type

`profiles.role` is what somebody may *see* in the app: an ADMIN sees the
factory, an OPERATOR sees their own work. The factory was asking a different
question — what somebody does for a living — and the two had been the same
column by accident.

Conflating them would have meant a labourer could only be put on the payroll by
making them an app operator, and the administrator's own record claiming they
run a machine.

**Decision:** `profiles.employee_type`, a separate enum — `OPERATOR`,
`LABOURER`, `OFFICE`.

`OFFICE` was not asked for. It is here because the roll already contains
somebody who is neither an operator nor a labourer, and a default of `OPERATOR`
applied to everybody would have quietly told the factory that their
administrator runs a machine. The existing rows are **backfilled from `role`**
rather than defaulted, so nobody is labelled something they are not.

The app refuses `ADMIN` + `OPERATOR` as a pair — in the database, in the demo
twin, and by not offering it in the form — because the two sides of the app are
chosen by `role` and letting them disagree puts an administrator on a machine
roster.

### A labourer is on the payroll and nothing else

| They get | They do not get |
|---|---|
| A profile, a salary, a salary day, payslips, advances, their own pay screen | Material Entry, Production Entry, a machine assignment |

Enforced in three places because there are three ways to reach it: the shared
guard `app.assert_can_record()` refuses the entry, a trigger on
`machine_assignments` refuses the assignment, and the operator shell does not
show the two machine tabs. The last one matters most in practice — tabs that
could only ever fail are worse than tabs that are not there.

`DP006` survives with a narrower meaning. It used to say "you are not assigned
to that machine"; it now says "you are not a machine operator", which is the one
remaining reason a person may not record a run. Same code, same kind of refusal,
and the app already maps it to an authorisation failure.

### An operator may work on any machine

The obvious reading of this is to delete `machine_assignments`. That would be
wrong twice over: it is the history of who ran what, which the reports use, and
it is the best available guess about which machine somebody is standing at right
now.

**Decision:** the assignment stays and stops being a gate. What changed is one
function — `app.assert_can_record()` no longer consults it — and because every
operator-facing RPC already went through that one guard, the restriction lifted
everywhere at once.

The forms now ask. Both operator entry screens show every running machine, with
the assigned one marked `· yours` and already selected, so the common case is
still no taps. Picking another says so plainly rather than refusing:

> Not your usual machine — that is fine, the entry is recorded against the one
> you picked.

`v_operator_machines` is the read model, so the rule about which machines are
available lives in the database and the app does not keep a second copy of it.

This reverses the machine half of **A34**. The other half of A34 stands: an
operator still records their own material, and still cannot record somebody
else's work (`DP004`).

### Leaving the factory

`profiles.active` already existed and the admin form already had the switch, so
most of this was built. What was missing:

1. **An action, not a buried switch.** Taking somebody off the roll happens on
   the day they leave; it is not an edit to their details. It is now its own
   item in the roster menu, with a confirmation that says what is kept.
2. **The assignment stayed open.** Deactivating somebody left their machine
   assignment open, so a machine went on showing a manned operator who had left.
   A trigger on `profiles` now closes it — with an end date, never a delete,
   which is how every other period in this schema ends. Moving somebody off
   operator work does the same, for the same reason.
3. **Nobody off the roll can be put back on a machine.** The assignment trigger
   refuses it.

Nothing is deleted, and that is tested: the payslips, entries, advances and
closed assignments all survive, and reactivating is the same switch the other
way.

### Phones and tablets

The app was built phone-first — 360dp, one thumb, a bottom bar — and that was
right, because it is what the floor uses. On a tablet it was *not broken*, which
is a different thing from working.

**Two mechanisms, no second design.** `PageBody` centres a page's content and
caps it at 840dp, so a tablet shows a comfortable column instead of a stretched
phone; below the cap it returns its child untouched, so a phone pays nothing for
it. `Breakpoint` moves navigation to a `NavigationRail` at 600dp, which is
Material's own guidance and the practical answer on a 10" screen held in two
hands. Modal sheets are capped at 640dp through one helper rather than
case-by-case.

A factory app that reads well in one column on every device beats a second
tablet layout nobody maintains.

### What the responsive work actually found

The widget tests set a viewport of **1080 logical pixels** and called it a
phone. Every test that asserted a bottom bar was unknowingly asserting it on a
tablet, and the phone layout those tests are named for went unexercised.

Setting it to a real 412dp phone surfaced three overflows that had been shipping:

| Where | What |
|---|---|
| Operator Home | The attendance summary ran 15px off the right edge |
| Production records | A "Wastage used 12.5 kg" tag overflowed its row |
| Reports | Three date-range chips were 25px wider than the screen |

Each is fixed at its cause — a `Flexible` where text has to shrink, a `Wrap`
where chips have to break — not by widening the test.

Migration `0021_employee_types_and_any_machine.sql`.

---

## A41. The factory names its own roles — RESOLVED

A40 gave staff a type, as a Postgres enum of three values: `OPERATOR`,
`LABOURER`, `OFFICE`. The factory asked to add their own — a supervisor, a
helper, a fitter — which an enum cannot do without a migration every time.

**Decision:** the enum becomes a master table, like machines and pipe types
already are.

### The one question a role has to answer

Everything the system does with a type comes down to one thing: **does this
person run machines?** It decides whether they get the Material and Production
screens, whether they may be assigned to a machine, and whether the database
accepts a run from them.

So `runs_machines` is a column on the role, answered by whoever creates it.
Without it a new role would be a label with no meaning, and the code would have
to guess — or, worse, match on the name. `app.assert_can_record()` now reads
that flag instead of comparing against `'OPERATOR'`, so a role the factory
invented this morning works exactly like the built-in one.

### What cannot be taken away

`is_system` marks **Operator**. It cannot be switched off and its
`runs_machines` cannot be turned off, because a factory with no machine-running
role is one where nobody can record production at all. Everything else about it
— its display name, its position in the list — is the factory's to change.

A role is **never deleted, only retired**, and only while nobody active holds
it. Deleting one would orphan the history of everybody who ever did.

### Code and name are different things

The **code** is derived from the name when a role is created (`Shift
Supervisor` → `SHIFT_SUPERVISOR`) and never changes. It is what the database,
the app and every existing profile refer to. The **name** is what the factory
reads, and renaming is free — which the tests pin, because a rename that
silently moved the code would reassign everybody on it.

### Two bugs the tests caught

**A rename was a demotion.** `p_runs_machines` defaulted to `false`, so editing
only a role's name told the database that role no longer runs machines —
grounding everybody on it and closing their assignments. Null now means "leave
as it is", and `false` only ever arrives because somebody chose it.

**`NOT NULL` with no default broke every direct insert.** `employee_type_id`
cannot carry a column `DEFAULT`, because Postgres will not take a subquery for
one. Without something, a hand-written insert — including one an administrator
types into the SQL editor — fails on a column they have never heard of. A
`BEFORE INSERT` trigger fills it with Operator.

### In the app

**More → Employee roles** lists every role with how many people hold it, which
is what tells an administrator whether one can be retired. The built-in one is
marked and its switches are disabled rather than hidden, so the reason is
visible.

**More → Employees** now builds its type dropdown from that list. The rule that
an administrator cannot hold a machine-running role still holds, and is still
enforced in the database, the demo twin and the form.

### What else moved

`profiles.employee_type` (the enum) became `employee_type_id` (a reference), and
the enum type was dropped — leaving one answer to "what roles exist" rather than
two that can disagree. The session query embeds the role rather than joining by
hand, because what it needs is `runs_machines`.

The migration-window tests changed too: each `*_verify.sql` now runs against a
database at **its own** migration rather than the latest one. A verify script
describes the state right after the migration it belongs to, and 0022 legitimately
replaced what 0021's script asks about. Running them all at the end would make
every new migration break every older script.

Migration `0022_employee_roles_master.sql`.

---

## A42. The logo, the Bags box, and typed configuration — RESOLVED

Three unrelated things asked together.

### The logo

What arrived was a **presentation mockup**: the mark photographed on an office
wall, 4344×3258, with furniture and glass behind it. Using it whole would have
put an office interior on the launcher icon.

No rasteriser was available on the machine — no ImageMagick, no poppler, no
Python — but none was needed. The PDF holds one embedded bitmap, so it was
extracted directly: ASCII85 decode, inflate, and a PNG encoder written against
the spec. The mark was then separated from the wall by **flood-filling from the
border**, which is what makes the dark diamond at the centre survive: the fill
cannot reach it without crossing the bright ring, so enclosed dark areas stay
part of the mark where a brightness threshold would have punched holes in them.

| Output | Where |
|---|---|
| `ic_launcher.png` at five densities | the legacy launcher icon, on the brand navy |
| `ic_launcher_foreground.png` + `ic_launcher_background` | the adaptive icon, artwork inside the inner two thirds so no mask clips it |
| `assets/brand/logo.png` | transparent, used on the sign-in screen |
| `assets/brand/logo_tile.png` | the same mark flattened onto navy |

**This is as good as a mockup gets.** A clean logo file — SVG, or PNG with real
transparency — would give a sharper icon, because the edges here carry the
photograph's lighting and a faint shadow rather than the artwork's own.

### Why the Bags box was disabled

Working as designed, and saying so badly.

A bag needs `pipes_per_bag` before the database can weigh one (A26), so until
somebody sets it the field is disabled. It said **"Not packed in bags"**, which
reads as a fact about the product. An empty field and a product that genuinely
has no bags are indistinguishable in the data, and the operator looking at a
greyed-out box cannot tell which they have.

It now says **"No pipes-per-bag set for this product"**, and the Products list
says `Not set` rather than `Not bagged`, matching the bundle figure beside it.
Nothing about the rule changed — only whether somebody can tell what to do.

**The fix for the factory is data:** More → Configuration → Products, set
"Pipes per bag" on the products that are bagged.

### Typed configuration

Every setting is stored as text, which is right for a key-value table and wrong
for a screen. A free text box for a true/false rule invites `yes`, `TRUE`, `1`
and a typo — each of which silently falls back to the default the next time the
database reads it, with nothing to say so. The old helper admitted as much: *"an
invalid value is rejected when it is next used, not here."*

Each setting now gets the control its value deserves:

| Kind | Settings |
|---|---|
| Two named choices | the three rules — each option says what happens, not "on" and "off" |
| Dropdown | timezone, currency, wastage unit |
| Bounded number | shred tolerance, 0–100% |
| Text / multiline | names, address, GSTIN, footers |

A key the app has never heard of still gets a plain text box, so a migration can
add a setting without an app release.

### Two settings that did nothing

The work turned up `recycled_input_mode`, which **nothing has ever read**. It
recorded a real decision — shredded pipe is stocked as a RECYCLED raw material —
but it was a label, not a switch, and changing it did nothing. The same
reasoning retired four payroll settings in A38: a setting nobody reads is a
promise the system has stopped keeping.

Writing the guard then found a second, `low_stock_banner_enabled`: the dashboard
shows that banner whenever something is low, regardless of the value.

Both are deleted by `0023`. The decisions they recorded live in comments beside
the code that implements them, which is where a decision belongs.

`checks.test.mjs` now fails if any row in `app_settings` is not read by a
migration or by the app. Judging "read" by counting mentions does not work — a
migration that DELETEs a key mentions it too, and that first attempt passed
every retired setting it was meant to catch. It looks for `app.setting('<key>'`
in SQL and the key in Dart, and excludes the demo store, which mirrors the
database rather than reading it.

Migration `0023_retire_unread_setting.sql`.

## A43. A clean start — RESOLVED

> *"Clean all the dummy data of employees, salaries, production, materials.
> Keep the master data as it is."*

The question that decides this one is **what counts as master data**. The answer
used here: anything the factory cannot record a single entry without, and nothing
that is a record of work.

| Kept | Removed |
|---|---|
| Machines, shifts | Production, material batches, wastage, shredding |
| Pipe types, sizes, products, **their packaging** | Dispatch and its lines |
| Raw material definitions **and reorder levels** | Attendance, payslips, payroll periods, salary payments, structures, advances, adjustments |
| Employee types and roles | Every stock movement, in all three ledgers |
| Settings, factory identity | Notifications and their read marks |
| One administrator, `EMP-001` | The four invented operators and their machine assignments |
| | Every balance, reset to zero |

Packaging is the easy one to get wrong. `pipes_per_bag` and `bundle_weight_kg`
look like figures, so a sweep aimed at "materials" takes them — and then nobody
can record a bag, because the database has no way to weigh one (A26). They are
the product's definition, not its stock, and they stay. `clean_start_test.dart`
asserts exactly that.

### Three places, because there are three copies of the data

1. **The demo app.** `DemoStore` now seeds an empty factory by default;
   `DemoStore(withSampleData: true)` brings back the week of invented work. The
   tests ask for it, the shipped APK does not. One flag rather than two stores,
   so the sample data cannot drift away from the real shape.
2. **A fresh install.** `seed.sql` is now master data and one administrator —
   211 lines instead of 503. Everything invented moved to `seed_sample.sql`,
   which the test harness loads on top and a live project never runs.
3. **A database already seeded for a demo.** `supabase/checks/clean_demo_data.sql`,
   one transaction, safe to run twice, with eight verification rows that must all
   read `true`.

### Who survives the live cleanup

Not "everybody except EMP-001". The script keeps anybody with `auth_user_id`
set — a person who has been given a login is a real employee, added after the
demo, and deleting them because they are not the administrator is the one
mistake this script could make that nobody would notice until that person tried
to sign in. The sample operators have no login, which is what distinguishes
them.

The ledgers have no delete policy, by design: the running app may only append to
them. This script deletes directly because it is maintenance run by the owner in
the SQL editor, not by the app — and that is the only place in the system where
that is true.

`supabase/tests/clean_demo_data.test.mjs` rehearses it: seed everything, add a
month of payroll through the real RPCs so the pay tables are not trivially empty,
run the script, prove the masters and the administrator survive and the balances
read zero, run it again, and then record fresh production on what is left — which
is the actual claim being made, that the factory can start working immediately.

## A44. The logo at launch, and clearing everything — RESOLVED

> *"Make sure that the logo appears instead of the application. And clear all
> the sample data except admin login and one employee login shantanu."*

### The logo was already there; the splash was not

The PDF sent with this request is byte-for-byte the one applied in A42 — same
MD5 — so the launcher icon needed nothing. What had been missed is the half
second after you tap it. `drawable/launch_background.xml` was still the Flutter
template: a white rectangle with the bitmap line commented out. The icon was
the factory's, and then the app opened into a blank white page.

Three fixes, because Android draws that half second three different ways:

| Android | What draws it | What was done |
|---|---|---|
| 11 and below | the app's `windowBackground` | `launch_background.xml` and `drawable-v21/` centre the mark on the brand navy, at five densities |
| 12 and above, light | the system splash API, which ignores `windowBackground` entirely | new `values-v31/styles.xml` sets `windowSplashScreenBackground` to the same navy, so the adaptive icon's own background disappears into it and the mark floats |
| 12 and above, dark | the same | new `values-night-v31/styles.xml` — this file has to exist, because night mode outranks platform version when Android picks a resource folder, and `values-night/` alone would have put the logo on black |

### A43 kept the master data. This time it goes too.

A43 answered *"keep the master data as it is"*. Asked again on the day the
factory starts, the answer was the other one: the catalogue is four machines,
two pipe types, eight products and five raw materials that were invented for a
demonstration, and the factory does not own any of them. The decision was put
in those terms and **clear everything** was chosen.

So there are two live scripts, and they are not interchangeable:

| | Clears | Keeps |
|---|---|---|
| `checks/clean_demo_data.sql` (A43) | records of work | the catalogue, so the factory can record an entry the moment it finishes |
| `scripts/go_live_clear_demo_data.sql` (A44) | records of work **and** the catalogue | configuration, employee roles, shifts, raw-material categories, and the two people who sign in |

`docs/16-going-live.md` has the steps for the second, including what to enter
first to build the real catalogue back up — nothing can be recorded until it
exists.

Two things the second script keeps that look like candidates for deletion. The
**raw-material categories** stay because `shred_pipe()` stocks regrind against
the Recycled category: deleting it would break shredding on day one, for a
table that holds the factory's own taxonomy rather than invented data. And the
**keep list is two employee codes**, not "anybody with a login" as in A43,
because that is what was asked — so the preflight's third row refuses to pass
when somebody outside that list holds a login, and names them. It is the one
mistake this script could make that nobody would notice until that person tried
to sign in.

### The order is the whole script, and the seed could not prove it

Several of these foreign keys are `ON DELETE RESTRICT`, which Postgres checks
row by row rather than at the end of the statement, so a child emptied after
its parent fails the run. A shred restricts the production entry whose bundle
it destroyed; a production entry restricts the batch it came out of; a salary
payment restricts the payslip it settles. Settings and roles both record who
last touched them, pointing at profiles that are about to go, so those
references are released before the people are deleted.

The seed links no shred to a production entry, links no production to a batch,
and carries no payroll at all: three restricting links and nine tables that a
test would otherwise be proved against while empty. Reordering the deletes and
running them against the bare seed **passed**.

That is not hypothetical. `clean_demo_data.sql` from A43 deletes
`mixture_entries` before `production_entries`, and since A37 every production
entry belongs to the batch that fed it. On the seed, where `mixture_entry_id`
is null in all twenty-four rows, it ran clean and its test agreed. On a
database that has actually made pipe it stopped dead:

```
update or delete on table "mixture_entries" violates RESTRICT setting of
foreign key constraint "production_entries_mixture_entry_id_fkey"
```

The order is corrected, and both tests now bring the demonstration data up to
the shape of a live database before clearing it — links the batches, links a
shred, and runs a real month of payroll through the RPCs with an advance, a
deduction, a part payment and a reversal. Each of the new script's three
non-obvious steps was then checked by breaking it on purpose; all three fail
now, and so does the A43 ordering, which is how the bug above was found.


## A45–A50. What the audit found — RESOLVED

A full pass over access, calculations, naming, edge cases and flow. Six things
were wrong or unclear; two more were raised as questions and answered by the
factory rather than guessed at.

### A45. Consuming recycled stock was open to everybody

`consume_reusable_wastage()` was the one stock-moving write with no role check.
Every other one is `require_admin()` or goes through `app.assert_can_record()`;
this one called `app.require_profile()`, which only asks that somebody is
signed in. Any operator — any labourer — could draw down a factory-wide
balance.

It had no caller in the app, which is why nobody had hit it, and exactly why it
mattered: an API nothing uses is an API nobody is watching.

Admin-only now. It moves a balance that belongs to no particular machine, so
there is no "their own" for `assert_can_record()` to check — which is how it
ended up with no guard rather than the wrong one.

### A46. An entry's date was limited by the date picker and nothing else

The production form offered the last 30 days and no future. The database
enforced neither. "Do not rely only on hiding the button" is the standard the
rest of this schema is held to, and a date that moves stock earns it.

The rule is now `app.assert_entry_date()`, on BEFORE INSERT triggers over
`production_entries`, `mixture_entries`, `wastage_entries`, `shred_entries` and
`dispatches` — on the tables rather than inside five RPC bodies, so the sixth
write path inherits it instead of forgetting it. INSERT only: shortening the
window must not make last month's entries retroactively invalid.

The window is `entry_backdating_days`, default 30, on the Configuration screen.
The date picker reads the same setting instead of carrying its own copy.

### A47. A night shift belonged to two days

Night runs 18:00–06:00. `entry_date` defaulted to the device's date, so a
bundle recorded at 02:00 landed on the next calendar day — one shift split
across two days in every report, with neither half reading as a shift.

**The factory counts a night shift against the day it started.** `Shift
.workingDate()` applies that, and the form follows the shift until somebody
picks a date by hand, after which the date is theirs.

Work is often written down after the shift is over, so the morning still belongs
to the night that has just ended: a run recorded at 06:10 is last night's. The
nearer night wins, which puts the change at noon for an 18:00–06:00 shift. At
20:00 the shift started today. Material follows the same rule as production, so
a batch and the run made from it carry the same date.

### A48. A corrected entry could be swallowed by its own retry

One `client_ref` was kept across retries, which is what makes a retry safe: if
the first attempt reached the database and only the reply was lost, the second
is recognised and nothing is counted twice.

That holds only while it is the same entry. Somebody who got an error,
corrected the bundle count and sent it again meant something different by it —
and the key was reused, so the database answered "already recorded" and threw
the correction away under a message saying all was well.

The key is now tied to a signature of what is being sent. Same entry, same key.
Changed entry, new key.

### A49. Monthly attendance ignored the month it was asked for

The demo repository returned every row whatever month was requested. Harmless
while one screen asked for one month; the Salary screen asks for the month it
is showing, and would have reported January's absences against June's payslip.

### A50. Attendance and pay had no line between them

Asked whether absences should prorate pay automatically. **The factory's
answer: leave it manual.** Pay is the monthly figure less what an administrator
enters by hand, and nothing in `run_payroll()` reads attendance — which is A38,
and deliberate.

What was missing was the connection. The app recorded attendance in one screen
and calculated pay in another, so the person deciding a deduction had to go and
look the figure up. Each payslip now shows *"3 days absent, not deducted"*.
Labelled that way so nobody reads it as something already taken off.

### A51. A phone on the floor is never restarted, and is shared

The app was correct for one person, on one day, doing one thing. A full
walk-through found what happens otherwise.

**The day moves.** `todayProvider` changes at midnight and whenever the app
comes back to the front; everything on screen is fetched again when it does, and
also after two minutes out of sight. Before, a phone left open went on showing,
and dating entries to, the day it was started. A date in a form is worked out
until somebody picks one, and a picked date lasts for one entry.

**The person changes.** Every repository belongs to the signed-in person
(`signedInIdProvider`), so the second operator of the day no longer sees the
first one's machine and bundle total. The root widget keeps those subscriptions
alive (`followSignedInPerson`): with nothing subscribed on the login screen the
change was noticed only while the next screen was being drawn.

**Production follows the material at once.** A batch recorded in one tab is in
the production form in the next (`refreshAfterEntry`), and the form asks for the
material first instead of refusing at the end with DP012.

**Unlikely quantities are questioned.** The confirm sheet compares the weight of
the output with what is left of the batch and warns above a tenth over. It is a
warning, not a refusal: bundle weights are nominal.

**Finished goods can be corrected.** Inventory has *Adjust* there too, using
`adjust_finished_goods_stock()`, which existed with nothing calling it. Adding
or removing is a choice and not a minus sign, and a reason is required.

**The first tap waits.** A form that offers a list waits for the list
(`loadForForm`). Reading one that had not arrived gave an empty one, and "Add
product" answered that there were no pipe types.

**A48 applies everywhere.** Material, dispatch, wastage, salary payments,
advances, deductions and stock adjustments all tie the retry reference to the
contents of the entry (`AttemptKey`).

**Less to read.** Explanations of how the system works were removed from the
screens; they belong here. What is left says what to do.

Not done: bag stock cannot be adjusted. It needs a new database function.

### A52. A saved entry can be cancelled, never deleted

Until now a wrong entry stayed wrong: the stock could be adjusted beside it, and
every production and dispatch figure went on counting it. `cancel_entry()`
(migration 0025) covers the four things the floor records: material, production,
dispatch and wastage.

**The entry stays, marked.** Who, when and why are kept with it, and a reason is
required. The lists show it struck through; an operator sees it in *My entries*
with the reason. Everything that adds up leaves it out: day totals, dashboards,
reports, the material balance and the yield of a batch.

**The stock goes back by opposite movements**, linked to the ones they undo
(`reverses_id`), each at most once. The ledgers stay append-only and still
explain every balance.

**Administrators only**, like every other correction to stock.

**It is refused when it cannot be true:**

| Cancelling | Refused when | Code |
|---|---|---|
| Material | live production was made from it; cancel that first | `DP014` |
| Production | its goods are no longer all in stock | `DP002` |
| Wastage | what was collected for reuse has been used | `DP003` |

A dispatch can always be cancelled. Production cannot be recorded from a
cancelled batch. For a wrong quantity whose goods have partly left, save the
correct entry first and then cancel the wrong one; the refusal says so.

There is no editing. A changed entry would need its own history to be trusted,
and cancelling and recording again leaves that history by itself.

**Production has a Material tab.** Material entries had no list anywhere, so a
wrong one could not be found. It shows the newest hundred.

`docs/17-applying-0025.md` applies it. Until then the app works as before and
the cancel button answers that the database needs an update.

### A53. Reports add up every entry, and bags as well as bundles

Reports summed the lists the other screens show. Those stop at the newest 100
production entries, 100 wastage entries and 200 dispatch lines, so once a period
held more, every total was too low and nothing said so.

It now has a read of its own (`since()` on the three repositories, combined in
`reportProvider`) that goes on until it has every row. Raising the limit would
only have moved the fault: Supabase answers with at most 1,000 rows a request
and does not mention the rest. If a page fails the report shows the error, never
a partial figure.

The breakdowns by shift, machine, operator, product and customer show both
counts, and closing stock does too. A day packed only in bags used to read
"0 bundles". For the order and the bars a bag counts for its share of a bundle,
pipe for pipe; that figure is not shown, because stock is never converted (A25).

### A54. A refused sign-in says why

The first live APK dropped everybody back on an empty sign-in form with nothing
said. The session announced "loading" while it signed in, the router took that
for a session being restored and swapped the form for the splash, and the
refusal went to a form that no longer existed. The demo never showed it, because
the demo refuses nobody. The session no longer announces it; the form shows its
own progress and stays where it is, with what was typed.

The messages are told apart, because each has a different cure: a wrong
password, no internet, too many tries, a login with no staff profile, and an app
built with the wrong Supabase key or address. The last two turned everybody away
while reading as "please try again".

Two things keep a badly configured APK from being made at all. The address is
cut back to the project's own, since Supabase also shows it with `/rest/v1/` on
the end. And the build asks Supabase whether it accepts the pair before
compiling, and refuses the secret key outright.

`supabase/checks/who_can_sign_in.sql` lists every login and what stands in its
way.

### A55. A history list is whole days, and goes back to the first

Production, Material and Wastage stopped at the newest 100 entries and Dispatch
at 200 product lines, with nothing to say so. Older entries could not be seen or
cancelled; the last day on the list showed a total that was too low; and the
last dispatch could be missing products, on its challan as well.

`latestDays()` loads at least 100 rows and goes on to the end of the day it is
in, so no day and no dispatch is ever cut. "Show older" asks for twice as many.
The lists are ordered by the day of the entry, then the time it was recorded; a
dispatch entered late now sits under its own day, as production always has.

The Production filter counted one day too many: "Last 7 days" covered eight. It
now holds a number of days, today included, the same as Reports. It used to hold
a date, so on a phone left open overnight it also grew by a day.

### A56. A forgotten password

"Forgot password?" on the sign-in form emails a code, takes a new password with
it, and signs the person in. A code and not a link: a link has to find its way
from the mail app back into this one, and mail scanners open links, which uses
them up.

The app does not say whether an address has a login, because Supabase does not
either: the answer would tell anybody who works here. Leaving before a password
is saved signs the session of that code out again.

It needs an email account connected in Supabase once:
`docs/18-password-reset-email.md`. Until then the app says that it cannot send
email yet.

### A57. Logins are created in the app

Employees → a person → **Create a login** takes an email and a password. It used
to take the Supabase dashboard, and then attaching the login by hand.

Creating a login needs the project's secret key, which must never be in an APK
(§56). So the app asks `supabase/functions/create-login`, an Edge Function,
which has that key inside Supabase. It checks for itself that the caller is an
administrator who is on the roll; does everything it can in that person's own
name; and takes the login away again if it could not be attached. The secret key
makes the login, and nothing else.

`supabase/tests/create_login.test.mjs` runs that very file against the real
schema. It has to be put into Supabase once: `docs/19-creating-logins.md`. Until
then the app says that this has not been set up yet.

### A58. Raw material used, and vehicles

Reports shows how much of each raw material went into the machines in the
period, from the material entries, cancelled ones left out.

"Vehicles", there and on Dispatch, counted dispatches: one lorry with two
customers was two. It now counts each vehicle number once in the period shown.
A dispatch without a number is not counted, because there is no knowing.

### A59. The version is on every screen

A small pale number at the top right, `v1.0.46`, so that a screenshot of a
problem says which build it came from. The last part goes up by one with each
run of *Build APK*, and the download on GitHub has the same number in its name,
so the two can be compared. An app that was not built by GitHub says `dev`.

Android gets the same numbers, and shows them under App info.

### Naming

One thing, one word. The admin side said **Punches** where the operator side of
the same app said **Attendance**, and the database says `attendance_days`.
Punches is payroll jargon; it is Attendance everywhere now, including the
route.

`Material Entry`, `My Entries` → sentence case, matching `Employee roles` and
`My pay` beside them. The internals caught up with the screen: `/admin/operators`
and `OperatorsScreen` are `/admin/employees` and `EmployeesScreen`, which is
what the menu has always called them.

**Configuration was left alone.** It is not an inconsistency with "Settings" —
it was chosen on purpose in A42, for a reason recorded beside it, and the
screen genuinely is the factory's catalogues rather than a preferences page.

### Flow

The admin **More** list was grouped by which part of the schema it touched, so
Machines and Employees — set up once and left for months — sat beside Material
entry, which is opened every shift. Regrouped by how often somebody opens it:
**Every day**, **Staff**, **Factory setup**.

The disabled Bags field said what was wrong and not who could fix it. The
screen lives under `/op`, so a link would be a door the reader is not allowed
through; it now names the administrator and the exact place instead.

### Deliberately not done

**An offline queue.** Every write is online-only, and a dropped connection on
the shop floor means re-typing. The idempotency key means a retry is *safe*,
and the form keeps its values, but there is no durable queue and no automatic
retry. That is a feature — local persistence, a sync pass, and an answer for
what happens when a queued entry is refused on arrival — not a fix, and it is
not in this change.

**Bulk entry.** An operator recording several products in one shift repeats the
form each time. Also a feature.
