import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/utils/clock.dart';
import '../../../../core/utils/formatters.dart';
import '../../data/settings_values.dart';
import '../../domain/masters.dart';

/// What the forms that record work on the floor have in common: material,
/// production, dispatch and wastage.

/// Kilograms as they are typed: digits and one point, nothing else.
final List<TextInputFormatter> kilogramInput = [
  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}')),
];

/// Asks which day an entry belongs to. Null when nothing was chosen.
///
/// Recording a past shift is routine; recording tomorrow's work is not. Both
/// ends are the database's rule (A46), read from the same setting it reads.
Future<DateTime?> pickEntryDate(
  BuildContext context,
  WidgetRef ref,
  DateTime current,
) {
  final today = ref.read(todayProvider);
  final earliest = DateTime(
    today.year,
    today.month,
    today.day - ref.read(entryBackdatingDaysProvider),
  );
  return showDatePicker(
    context: context,
    // A night shift dates itself back a day, which is outside the range when
    // the factory allows today only.
    initialDate: current.isBefore(earliest)
        ? earliest
        : current.isAfter(today)
            ? today
            : current,
    firstDate: earliest,
    lastDate: today,
  );
}

/// What to say when an entry was not saved.
///
/// With no connection nobody knows whether it arrived, and the fear is that
/// pressing again counts it twice. It does not, so it says that.
String entryErrorMessage(AppException error) =>
    error.kind == AppErrorKind.network
        ? 'No connection. Send it again when you are back online — it will '
            'not be counted twice.'
        : error.message;

/// The reason an entry was refused, inside the form that was refused.
class FormErrorCard extends StatelessWidget {
  const FormErrorCard(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded,
              size: 20, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks before a half-filled form is thrown away by the back button.
class LeaveGuard extends StatelessWidget {
  const LeaveGuard({super.key, required this.dirty, required this.child});

  /// Whether there is anything in the form worth asking about.
  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        final leave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Leave without saving?'),
            content: const Text('What you have entered will be lost.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Leave'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Keep editing'),
              ),
            ],
          ),
        );
        if (leave == true && navigator.mounted) navigator.pop();
      },
      child: child,
    );
  }
}

/// Which machine an entry is for, and which day (A40).
///
/// A choice rather than a fact read off an assignment, because people move
/// between machines during a shift. Their usual machine is marked and already
/// selected, so the common case needs no tap.
class MachinePickerCard extends StatelessWidget {
  const MachinePickerCard({
    super.key,
    required this.machines,
    required this.selectedId,
    required this.date,
    required this.onSelect,
    required this.onPickDate,
    this.usualMachineId,
    this.note,
  });

  final List<Machine> machines;
  final String? selectedId;

  /// The machine this person is assigned to. Null for an administrator.
  final String? usualMachineId;
  final DateTime date;
  final ValueChanged<String> onSelect;
  final VoidCallback onPickDate;

  /// A line under the machines, such as who the entry is credited to.
  final String? note;

  /// The machine to start on: their own if it is running, otherwise the first
  /// that is. One under maintenance is never chosen for anybody.
  static String? defaultFor(List<Machine> machines, {String? usualMachineId}) {
    final running = machines.where((m) => !_stopped(m));
    return (running.where((m) => m.id == usualMachineId).firstOrNull ??
            running.firstOrNull)
        ?.id;
  }

  static bool _stopped(Machine m) => m.status == MachineStatus.maintenance;

  /// A machine that broke down this morning still has this morning's work to
  /// be written down, so it can be picked — but not by a slip of the thumb.
  Future<void> _choose(BuildContext context, Machine machine) async {
    if (_stopped(machine) && machine.id != selectedId) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${machine.name} is under maintenance'),
          content: const Text('Record this entry for it anyway?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Yes, use it'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    onSelect(machine.id);
  }

  String _name(Machine machine) => [
        machine.name,
        if (machine.id == usualMachineId) 'yours',
        if (_stopped(machine)) 'maintenance',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ordered = [
      ...machines.where((m) => !_stopped(m)),
      ...machines.where(_stopped),
    ];
    final line = selectedId == null
        ? 'Choose the machine.'
        : usualMachineId != null && selectedId != usualMachineId
            ? 'Not your usual machine.'
            : note;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.precision_manufacturing_outlined,
                    color: scheme.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Machine',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: onPickDate,
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(Fmt.relativeDay(date)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // A Wrap, not a Row: how many machines there are is up to the
            // factory, and eight would run off a phone.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final machine in ordered)
                  ChoiceChip(
                    label: Text(_name(machine)),
                    selected: machine.id == selectedId,
                    onSelected: (_) => _choose(context, machine),
                  ),
              ],
            ),
            if (line != null) ...[
              const SizedBox(height: 10),
              Text(
                line,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
