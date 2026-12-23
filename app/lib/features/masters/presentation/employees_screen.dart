import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/panels.dart';
import '../../auth/domain/app_user.dart';
import '../data/masters_repository.dart';
import '../domain/masters.dart';
import 'widgets/master_scaffold.dart';

/// Staff master data and machine assignment (§10, §32).
///
/// An operator *is* a profile row (A2), and it may exist with no login at all
/// (A3) — common where one shared device sits on the floor. The tile therefore
/// distinguishes "has no login" from "is inactive"; they are different problems
/// with different fixes.
class EmployeesScreen extends ConsumerWidget {
  const EmployeesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(staffProvider);
    final assignments = ref.watch(assignmentsProvider).value ?? const [];
    // Fetched ahead of the forms that need them, so those open at once.
    ref.watch(employeeTypesProvider);
    ref.watch(machinesProvider);
    ref.watch(shiftsProvider);

    return MasterScaffold<StaffMember>(
      // Not "Operators" any more: the factory has labourers and office staff on
      // the same roll, and only operators run machines (A40).
      title: 'Employees',
      items: staff,
      addLabel: 'Employee',
      emptyMessage: 'Nobody on the roll yet.',
      emptyIcon: Icons.badge_outlined,
      onRefresh: () {
        ref.invalidate(staffProvider);
        ref.invalidate(assignmentsProvider);
      },
      onAdd: () => _edit(context, ref, null),
      itemBuilder: (context, person) {
        MachineAssignment? assignment;
        for (final a in assignments) {
          if (a.operatorId == person.id) {
            assignment = a;
            break;
          }
        }

        return _StaffTile(
          person: person,
          assignment: assignment,
          onEdit: () => _edit(context, ref, person),
          // Machine actions only for the people who run machines. A labourer
          // offered an "Assign to machine" menu would be offered something the
          // database refuses.
          onAssign: person.runsMachines && person.active
              ? () => _assign(context, ref, person, assignment)
              : null,
          onCreateLogin: () => _createLogin(context, ref, person),
          onLink: () => _link(context, ref, person),
          onEndAssignment: assignment == null
              ? null
              : () => _endAssignment(context, ref, person),
          onSetActive: () => _setActive(context, ref, person),
        );
      },
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    StaffMember? existing,
  ) async {
    // The roles the factory has, loaded rather than hard-coded (A41).
    final allRoles =
        await loadForForm(context, () => ref.read(employeeTypesProvider.future));
    if (allRoles == null || !context.mounted) return;

    final name = TextEditingController(text: existing?.name ?? '');
    final code = TextEditingController(text: existing?.employeeCode ?? '');
    final phone = TextEditingController(text: existing?.phone ?? '');
    final salary = TextEditingController(
      text: existing?.monthlySalary == null
          ? ''
          : Fmt.plainAmount(existing!.monthlySalary!),
    );
    var role = existing?.role ?? UserRole.operator.wire;
    final roles = allRoles
        .where((t) => t.active || t.code == existing?.employeeTypeCode)
        .toList(growable: false);
    var typeCode = existing?.employeeTypeCode ?? EmployeeType.operatorCode;
    EmployeeType? roleFor(String code) =>
        roles.where((t) => t.code == code).firstOrNull;
    var active = existing?.active ?? true;
    var joinedOn = existing?.joinedOn;
    var salaryDay = existing?.salaryDay;

    final saved = await showEditSheet(
      context: context,
      title: existing == null ? 'Add person' : 'Edit ${existing.name}',
      fields: (rebuild) => [
        // First, because it decides what the rest of the form is for (A40).
        // The list is whatever roles the factory has made (A41).
        SheetDropdown<String>(
          label: 'Employee type',
          value: typeCode,
          required: true,
          helper: roleFor(typeCode)?.description,
          items: [
            for (final t in roles)
              DropdownMenuItem(value: t.code, child: Text(t.name)),
          ],
          onChanged: (value) {
            typeCode = value ?? typeCode;
            // An administrator is not a floor worker — the database refuses
            // that pair, so the form does not offer it.
            if ((roleFor(typeCode)?.runsMachines ?? false) &&
                role == UserRole.admin.wire) {
              role = UserRole.operator.wire;
            }
            rebuild();
          },
        ),
        SheetField(
          controller: name,
          label: 'Name',
          hint: 'Ravi Kumar',
          required: true,
        ),
        SheetField(
          controller: code,
          label: 'Worker ID',
          hint: 'EMP-105',
          required: true,
        ),
        SheetField(
          controller: phone,
          label: 'Phone',
          keyboardType: TextInputType.phone,
        ),
        _PickedDate(
          label: 'Joining date',
          value: joinedOn,
          firstDate: DateTime(DateTime.now().year - 40),
          lastDate: DateTime.now(),
          onChanged: (value) {
            joinedOn = value;
            rebuild();
          },
        ),
        SheetField(
          controller: salary,
          label: 'Monthly salary',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          helper: existing?.monthlySalary == null
              ? 'Without a salary they are left off the payroll.'
              : 'A change counts from today.',
          validator: (value) {
            final text = (value ?? '').trim();
            if (text.isEmpty) return null;
            final amount = double.tryParse(text);
            if (amount == null || amount <= 0) {
              return 'Enter an amount greater than zero, or leave it blank.';
            }
            return null;
          },
        ),
        _SalaryDayPicker(
          value: salaryDay,
          onChanged: (value) {
            salaryDay = value;
            rebuild();
          },
        ),
        SheetDropdown<String>(
          label: 'App access',
          value: role,
          required: true,
          helper: 'What they see if they sign in.',
          items: [
            DropdownMenuItem(
              value: UserRole.operator.wire,
              child: const Text('Their own work'),
            ),
            // An administrator is not a machine operator; the database refuses
            // that pair, so the form does not offer it rather than letting
            // somebody pick it and be told no.
            if (!(roleFor(typeCode)?.runsMachines ?? false))
              DropdownMenuItem(
                value: UserRole.admin.wire,
                child: const Text('The whole factory (administrator)'),
              ),
          ],
          onChanged: (value) {
            role = value ?? role;
            rebuild();
          },
        ),
        SwitchListTile(
          value: active,
          onChanged: (value) {
            active = value;
            rebuild();
          },
          title: const Text('On the roll'),
          subtitle: const Text(
            'Off removes them from entry forms and payroll.',
          ),
          contentPadding: EdgeInsets.zero,
        ),
      ],
      onSave: () => ref.read(mastersRepositoryProvider).saveStaff(
            id: existing?.id,
            name: name.text,
            employeeCode: code.text,
            role: role,
            employeeType: typeCode,
            active: active,
            phone: phone.text,
            joinedOn: joinedOn,
            salaryDay: salaryDay,
            monthlySalary: double.tryParse(salary.text.trim()),
          ),
    );

    if (saved) {
      ref.invalidate(staffProvider);
      ref.invalidate(assignmentsProvider);
      ref.invalidate(employeeTypesProvider);
      if (context.mounted) {
        showMessage(context, existing == null ? 'Employee added' : 'Saved');
      }
    }
  }

  /// Takes somebody off the roll, or puts them back (A40).
  ///
  /// Reachable from the roster as its own action, not only as a switch buried
  /// in the edit form — taking somebody off the roll is a thing an
  /// administrator does on the day they leave, not an edit to their details.
  ///
  /// Nothing is deleted. The database closes their open machine assignment and
  /// keeps every payslip, entry and advance exactly as it was.
  Future<void> _setActive(
    BuildContext context,
    WidgetRef ref,
    StaffMember person,
  ) async {
    final deactivating = person.active;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(deactivating
            ? 'Take ${person.name} off the roll?'
            : 'Put ${person.name} back on the roll?'),
        content: Text(deactivating
            ? 'They are removed from entry forms, the payroll and their '
                'machine. Their records are kept.'
            : 'They appear on entry forms and the payroll again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(deactivating ? 'Take off the roll' : 'Put back'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await ref.read(mastersRepositoryProvider).saveStaff(
            id: person.id,
            name: person.name,
            employeeCode: person.employeeCode,
            role: person.role,
            employeeType: person.employeeTypeCode,
            active: !person.active,
            phone: person.phone,
            joinedOn: person.joinedOn,
            salaryDay: person.salaryDay,
          );
      ref.invalidate(staffProvider);
      ref.invalidate(assignmentsProvider);
      if (context.mounted) {
        showMessage(
            context,
            deactivating
                ? '${person.name} is off the roll. Their history is kept.'
                : '${person.name} is back on the roll.');
      }
    } on AppException catch (error) {
      if (context.mounted) showMessage(context, error.message, error: true);
    }
  }

  Future<void> _assign(
    BuildContext context,
    WidgetRef ref,
    StaffMember person,
    MachineAssignment? current,
  ) async {
    final lists = await loadForForm(
      context,
      () async => (
        await ref.read(machinesProvider.future),
        await ref.read(shiftsProvider.future),
      ),
    );
    if (lists == null || !context.mounted) return;
    final (machines, allShifts) = lists;
    final shifts = allShifts.where((s) => s.active).toList();

    final runnable = machines.where((m) => m.active).toList();
    if (runnable.isEmpty) {
      showMessage(context, 'Add a machine first.', error: true);
      return;
    }

    // Only what the lists still offer: a machine or shift retired since would
    // be a choice that is not among the choices.
    String? machineId =
        runnable.where((m) => m.id == current?.machineId).firstOrNull?.id;
    String? shiftId =
        shifts.where((s) => s.id == current?.shiftId).firstOrNull?.id;

    final saved = await showEditSheet(
      context: context,
      title: 'Usual machine — ${person.name}',
      fields: (rebuild) => [
        if (current != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              'On ${current.machineName} since '
              '${Fmt.date(current.effectiveFrom)}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        SheetDropdown<String>(
          label: 'Machine',
          value: machineId,
          required: true,
          items: [
            for (final m in runnable)
              DropdownMenuItem(value: m.id, child: Text('${m.code} — ${m.name}')),
          ],
          onChanged: (value) {
            machineId = value;
            rebuild();
          },
        ),
        SheetDropdown<String>(
          label: 'Shift',
          value: shiftId,
          items: [
            const DropdownMenuItem(value: null, child: Text('No fixed shift')),
            for (final s in shifts)
              DropdownMenuItem(value: s.id, child: Text('${s.name} · ${s.range}')),
          ],
          onChanged: (value) {
            shiftId = value;
            rebuild();
          },
        ),
      ],
      onSave: () => ref.read(mastersRepositoryProvider).assignOperator(
            operatorId: person.id,
            machineId: machineId!,
            shiftId: shiftId,
          ),
    );

    if (saved) {
      ref.invalidate(assignmentsProvider);
      ref.invalidate(operatorMachinesProvider);
      if (context.mounted) showMessage(context, 'Usual machine saved');
    }
  }

  Future<void> _endAssignment(
    BuildContext context,
    WidgetRef ref,
    StaffMember person,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${person.name} from their usual machine?'),
        content: const Text(
          'They can still record entries, and will choose the machine each '
          'time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await ref.read(mastersRepositoryProvider).endAssignment(person.id);
      ref.invalidate(assignmentsProvider);
      ref.invalidate(operatorMachinesProvider);
      if (context.mounted) showMessage(context, 'Usual machine removed');
    } on AppException catch (error) {
      if (context.mounted) showMessage(context, error.message, error: true);
    }
  }

  /// Gives somebody a login of their own (A57). The administrator tells them
  /// both, so the password is typed in plain sight.
  Future<void> _createLogin(
    BuildContext context,
    WidgetRef ref,
    StaffMember person,
  ) async {
    final email = TextEditingController();
    final password = TextEditingController();

    final saved = await showEditSheet(
      context: context,
      title: 'Create login — ${person.name}',
      saveLabel: 'Create login',
      fields: (rebuild) => [
        SheetField(
          controller: email,
          label: 'Email',
          keyboardType: TextInputType.emailAddress,
          helper: 'A real one lets them reset a forgotten password.',
          validator: (value) => (value ?? '').contains('@')
              ? null
              : 'Enter the email they will sign in with',
        ),
        SheetField(
          controller: password,
          label: 'Password',
          keyboardType: TextInputType.visiblePassword,
          helper: 'Write it down for them. It is not shown again.',
          validator: (value) => (value ?? '').length < 6
              ? 'Use at least 6 characters'
              : null,
        ),
      ],
      onSave: () => ref.read(mastersRepositoryProvider).createLogin(
            employeeCode: person.employeeCode,
            email: email.text,
            password: password.text,
          ),
    );

    if (saved) {
      ref.invalidate(staffProvider);
      if (context.mounted) showMessage(context, '${person.name} can sign in now');
    }
  }

  /// Attaching a login that was made in Supabase to a profile (A3).
  Future<void> _link(
    BuildContext context,
    WidgetRef ref,
    StaffMember person,
  ) async {
    final email = TextEditingController();

    final saved = await showEditSheet(
      context: context,
      title: 'Attach login — ${person.name}',
      saveLabel: 'Attach',
      fields: (rebuild) => [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            'The login must already exist. Enter its email to attach it to '
            '${person.employeeCode}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        SheetField(
          controller: email,
          label: 'Login email',
          hint: 'ravi@diamondpolymers.local',
          keyboardType: TextInputType.emailAddress,
          required: true,
        ),
      ],
      onSave: () async {
        await ref.read(mastersRepositoryProvider).linkLogin(
              employeeCode: person.employeeCode,
              email: email.text,
            );
      },
    );

    if (saved) {
      ref.invalidate(staffProvider);
      if (context.mounted) showMessage(context, 'Login attached');
    }
  }
}

class _StaffTile extends StatelessWidget {
  const _StaffTile({
    required this.person,
    required this.assignment,
    required this.onEdit,
    required this.onAssign,
    required this.onCreateLogin,
    required this.onLink,
    required this.onEndAssignment,
    required this.onSetActive,
  });

  final StaffMember person;
  final MachineAssignment? assignment;
  final VoidCallback onEdit;

  /// Null for anybody who does not run machines (A40).
  final VoidCallback? onAssign;
  final VoidCallback onCreateLogin;
  final VoidCallback onLink;
  final VoidCallback? onEndAssignment;
  final VoidCallback onSetActive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: CircleAvatar(
        backgroundColor: person.active
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        child: Text(
          person.initials,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: person.active ? scheme.onPrimaryContainer : scheme.outline,
          ),
        ),
      ),
      title: Row(
        children: [
          Expanded(child: Text(person.name)),
          if (person.isAdmin)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Admin',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(person.employeeCode,
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                // What they do, and — for an operator — which machine they
                // usually run. Two short items rather than one long sentence:
                // the subtitle is a Wrap, and a single string carrying both
                // overflowed a 360px phone.
                _Fact(
                  icon: person.runsMachines
                      ? Icons.precision_manufacturing_outlined
                      : Icons.engineering_outlined,
                  label: person.employeeTypeName,
                ),
                // A labourer gets no machine item at all: "No machine" would
                // read as something missing from their record rather than as
                // the normal state for somebody who does not run one (A40).
                if (person.runsMachines)
                  _Fact(
                    icon: Icons.settings_outlined,
                    label: assignment == null
                        ? 'Any machine'
                        : '${assignment!.machineCode}'
                            '${assignment!.shiftName == null ? '' : ' · ${assignment!.shiftName}'}',
                  ),
                // A person with no login is a normal, supported state — not an
                // error — so it reads as information, not a warning.
                _Fact(
                  icon: person.hasLogin
                      ? Icons.lock_outline_rounded
                      : Icons.no_accounts_outlined,
                  label: person.hasLogin ? 'Can sign in' : 'No login',
                ),
                // The salary, or the fact that there isn't one — which is what
                // keeps somebody off the payroll, so it has to be visible from
                // the roster rather than discovered at month end.
                _Fact(
                  icon: Icons.payments_outlined,
                  label: person.hasSalary
                      ? Fmt.money(person.monthlySalary) +
                          (person.salaryDay == null
                              ? ''
                              : ' · ${Fmt.ordinalDay(person.salaryDay!)}')
                      : 'No salary set',
                  tone: person.hasSalary ? null : AppTheme.low,
                ),
                if (person.joinedOn != null)
                  _Fact(
                    icon: Icons.event_available_outlined,
                    label: 'Joined ${Fmt.date(person.joinedOn!)}',
                  ),
                if (!person.active) const StatusChip(status: 'INACTIVE'),
              ],
            ),
          ],
        ),
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (value) => switch (value) {
          'edit' => onEdit(),
          'assign' => onAssign?.call(),
          'login' => onCreateLogin(),
          'link' => onLink(),
          'end' => onEndAssignment?.call(),
          'active' => onSetActive(),
          _ => null,
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: 'edit', child: Text('Edit details')),
          if (onAssign != null)
            const PopupMenuItem(
                value: 'assign', child: Text('Usual machine')),
          if (onEndAssignment != null)
            const PopupMenuItem(value: 'end', child: Text('Clear usual machine')),
          if (!person.hasLogin) ...[
            if (person.active)
              const PopupMenuItem(value: 'login', child: Text('Create a login')),
            const PopupMenuItem(
                value: 'link', child: Text('Attach an existing login')),
          ],
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'active',
            child: Text(person.active ? 'Take off the roll' : 'Put back on the roll'),
          ),
        ],
      ),
      onTap: onEdit,
    );
  }
}

/// A date shown as a tappable row, for use inside [showEditSheet].
///
/// A text field for a date invites "12/3" and all the ambiguity that follows.
/// A picker cannot produce a date that does not exist, and an unset date stays
/// genuinely unset — which is the right answer for staff who were on the roll
/// before anybody recorded a joining date.
class _PickedDate extends StatelessWidget {
  const _PickedDate({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.firstDate,
    required this.lastDate,
  });

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                value == null ? 'Not recorded' : Fmt.date(value!),
                style: value == null
                    ? theme.textTheme.bodyLarge
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)
                    : theme.textTheme.bodyLarge,
              ),
            ),
            if (value != null)
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Clear',
                onPressed: () => onChanged(null),
              ),
            IconButton(
              icon: const Icon(Icons.event_outlined, size: 20),
              tooltip: 'Pick a date',
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: value ?? lastDate,
                  firstDate: firstDate,
                  lastDate: lastDate,
                );
                if (picked != null) onChanged(picked);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Which day of the month somebody is paid on.
///
/// 1 to 31, and "no fixed day" as a real choice rather than a blank. A worker
/// paid on the 31st is due on the last day of a short month, which the database
/// works out — so 29, 30 and 31 are offered without a caveat here.
class _SalaryDayPicker extends StatelessWidget {
  const _SalaryDayPicker({required this.value, required this.onChanged});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DropdownButtonFormField<int?>(
        initialValue: value,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Salary day',
          border: OutlineInputBorder(),
        ),
        items: [
          const DropdownMenuItem(value: null, child: Text('No fixed day')),
          for (var day = 1; day <= 31; day++)
            DropdownMenuItem(
              value: day,
              child: Text('${Fmt.ordinalDay(day)} of the month'),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// One short icon-and-label fact in a tile's subtitle.
///
/// Kept deliberately short and never wrapped in a Flexible: these sit in a
/// [Wrap], which lays them out on the next line when they do not fit. The
/// overflow this replaced came from one long string that a Wrap could not
/// break, which is invisible on a tablet and 83 pixels wrong on a phone.
class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.label, this.tone});

  final IconData icon;
  final String label;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final color = tone ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tone,
                fontWeight: tone == null ? null : FontWeight.w600,
              ),
        ),
      ],
    );
  }
}
