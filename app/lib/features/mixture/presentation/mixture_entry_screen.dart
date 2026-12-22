import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/session/refresh_all.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/attempt_key.dart';
import '../../../core/utils/clock.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/state_views.dart';
import '../../dashboard/domain/dashboard_models.dart';
import '../../inventory/data/inventory_repository.dart';
import '../../masters/data/masters_repository.dart';
import '../../masters/domain/masters.dart';
import '../../masters/presentation/widgets/entry_form.dart';
import '../data/mixture_repository.dart';
import '../../../core/widgets/responsive.dart';

/// Who is filling this form in.
///
/// One screen, two callers (A34). The material inputs, the running total, the
/// confirmation summary and the retry handling are identical either way — the
/// only real difference is where the machine comes from, so duplicating the
/// screen would have meant maintaining that arithmetic twice.
enum MaterialEntryMode {
  /// An administrator, who may record against any machine and is told which
  /// operator the batch will be credited to.
  admin,

  /// An operator, recording the machine they are assigned to. They cannot
  /// choose a different one — and the database refuses it anyway (DP006).
  operator,
}

/// Material Entry — what went into a machine (§15, §16, A34).
///
/// Production has two halves: material in, product out. This is the first half.
///
/// Access (A34, reversing A30): an operator records their **own** machine,
/// because they are the person loading it; an administrator may record any
/// machine. `consume_raw_materials()` enforces exactly that, so the screen
/// being scoped is a convenience rather than the protection.
///
/// Three things it has to get right, whichever mode it is in:
///
///   * the batch is credited to the right person — the operator themselves, or
///     for an admin, whoever runs the chosen machine, named before saving;
///   * every material shows what is actually in stock beside its input, so a
///     short batch is obvious before it is submitted rather than after;
///   * the submission carries one reference for the whole attempt, reused on
///     retry, so a double tap on a bad connection records one batch.
class MixtureEntryScreen extends ConsumerStatefulWidget {
  const MixtureEntryScreen({super.key, this.mode = MaterialEntryMode.admin});

  final MaterialEntryMode mode;

  @override
  ConsumerState<MixtureEntryScreen> createState() => _MixtureEntryScreenState();
}

class _MixtureEntryScreenState extends ConsumerState<MixtureEntryScreen> {
  final _quantities = <String, TextEditingController>{};
  final _remarks = TextEditingController();

  /// The day picked by hand, or null while the date follows the shift.
  ///
  /// Worked out each time rather than stored when the screen opened: this
  /// screen is a tab that stays alive for days, and a stored date went on
  /// dating batches to the day the app was started.
  DateTime? _pickedDate;

  String? _shiftId;

  /// Until somebody chooses a shift, it follows the clock or their assignment.
  bool _shiftChosen = false;

  bool _submitting = false;
  String? _error;

  final _attempt = AttemptKey();

  @override
  void dispose() {
    for (final controller in _quantities.values) {
      controller.dispose();
    }
    _remarks.dispose();
    super.dispose();
  }

  TextEditingController _controllerFor(String materialId) {
    return _quantities.putIfAbsent(materialId, () {
      final controller = TextEditingController();
      controller.addListener(() => setState(() {}));
      return controller;
    });
  }

  double _quantityOf(String materialId) {
    final text = _quantities[materialId]?.text.trim() ?? '';
    if (text.isEmpty) return 0;
    return double.tryParse(text) ?? 0;
  }

  List<MixtureLine> get _lines {
    final lines = <MixtureLine>[];
    for (final entry in _quantities.entries) {
      final quantity = _quantityOf(entry.key);
      if (quantity > 0) {
        lines.add(MixtureLine(rawMaterialId: entry.key, quantity: quantity));
      }
    }
    return lines;
  }

  double get _total =>
      _lines.fold<double>(0, (sum, line) => sum + line.quantity);

  void _reset() {
    for (final controller in _quantities.values) {
      controller.clear();
    }
    _remarks.clear();
    _attempt.clear();
    _error = null;
    // The next batch is today's unless somebody says otherwise. The shift they
    // chose stays: it is still the shift they are working.
    _pickedDate = null;
  }

  bool get _dirty => _lines.isNotEmpty || _remarks.text.trim().isNotEmpty;

  /// The day the batch counts against. A night shift belongs to the day it
  /// started, so at 2 AM this is yesterday, the same as production (A47).
  DateTime _entryDate(List<Shift> shifts) {
    if (_pickedDate != null) return _pickedDate!;
    final shift = shifts.where((s) => s.id == _shiftId).firstOrNull;
    return shift?.workingDate(ref.read(clockProvider)()) ??
        ref.read(todayProvider);
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(operatorMachinesProvider)
      ..invalidate(machinesProvider)
      ..invalidate(shiftsProvider)
      ..invalidate(assignmentsProvider);
    invalidateStock(ref);
  }

  String? _machineId;

  bool get _isOperator => widget.mode == MaterialEntryMode.operator;

  @override
  Widget build(BuildContext context) {
    ref.listen(todayProvider, (_, _) {
      // A date left over from yesterday, with nothing entered against it.
      if (!_dirty && _pickedDate != null) setState(() => _pickedDate = null);
    });
    ref.watch(todayProvider);

    // An operator's form is a tab and keeps its contents, so only the
    // administrator's page can be lost by going back.
    return LeaveGuard(
      dirty: !_isOperator && _dirty,
      child: _isOperator ? _buildOperator(context) : _buildAdmin(context),
    );
  }

  /// The operator picks the machine they are standing at (A40).
  ///
  /// It used to be read off their assignment and shown as a fact, because the
  /// database refused any other machine with DP006. The factory moves people
  /// between machines during a shift, so that refusal is gone and this is a
  /// choice — defaulted to their usual machine, which is almost always the
  /// right one.
  Widget _buildOperator(BuildContext context) {
    final mine = ref.watch(operatorMachinesProvider);
    final materials = ref.watch(rawMaterialsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Material entry')),
      body: PageBody(
        child: AsyncView<List<OperatorMachine>>(
          value: mine,
          onRetry: () => ref.invalidate(operatorMachinesProvider),
          builder: (context, machines) {
            if (machines.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: EmptyView(
                  message:
                      'No machines are running, so material cannot be '
                      'recorded. Ask an administrator.',
                  icon: Icons.precision_manufacturing_outlined,
                ),
              );
            }

            final all = machines
                .map((m) => m.asMachine)
                .toList(growable: false);
            final usual = machines.where((m) => m.isMine).firstOrNull;

            // Their usual machine where they have one, otherwise the first on the
            // list — a choice they can change, not a decision made for them.
            _machineId ??= MachinePickerCard.defaultFor(
              all,
              usualMachineId: usual?.machineId,
            );

            return AsyncView<List<RawMaterial>>(
              value: materials,
              onRetry: () => ref.invalidate(rawMaterialsProvider),
              builder: (context, allMaterials) {
                final usable = allMaterials
                    .where((m) => m.active)
                    .toList(growable: false);
                if (usable.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: EmptyView(
                      message: 'No raw materials are configured.',
                      icon: Icons.science_outlined,
                    ),
                  );
                }
                return _form(
                  context,
                  all,
                  usable,
                  usualMachineId: usual?.machineId,
                  usualShiftId: usual?.myShiftId,
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildAdmin(BuildContext context) {
    final machines = ref.watch(machinesProvider);
    final materials = ref.watch(rawMaterialsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Material entry')),
      body: PageBody(
        child: AsyncView<List<Machine>>(
          value: machines,
          onRetry: () => ref.invalidate(machinesProvider),
          builder: (context, allMachines) {
            final usableMachines = allMachines
                .where((m) => m.active)
                .toList(growable: false);

            if (usableMachines.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: EmptyView(
                  message: 'No machines are configured yet.',
                  icon: Icons.precision_manufacturing_outlined,
                ),
              );
            }

            return AsyncView<List<RawMaterial>>(
              value: materials,
              onRetry: () => ref.invalidate(rawMaterialsProvider),
              builder: (context, allMaterials) {
                final usable = allMaterials
                    .where((m) => m.active)
                    .toList(growable: false);

                if (usable.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: EmptyView(
                      message: 'No raw materials are configured.',
                      icon: Icons.science_outlined,
                    ),
                  );
                }

                return _form(context, usableMachines, usable);
              },
            );
          },
        ),
      ),
    );
  }

  /// The chosen machine, in the shape the confirmation and submit steps use.
  OperatorAssignment? _target(List<Machine> machines, List<Shift> shifts) {
    final machine = machines.where((m) => m.id == _machineId).firstOrNull;
    if (machine == null) return null;
    final shift = shifts.where((s) => s.id == _shiftId).firstOrNull;

    return OperatorAssignment(
      machineId: machine.id,
      machineName: machine.name,
      machineCode: machine.code,
      machineStatus: machine.status.wire,
      shiftId: shift?.id,
      shiftName: shift?.name,
      startTime: shift?.startTime,
      endTime: shift?.endTime,
    );
  }

  /// Who the database will credit the batch to: the operator on this machine
  /// and shift, then anyone on this machine (A30).
  String? _creditedTo(List<MachineAssignment> assignments) {
    final onMachine = assignments
        .where((a) => a.machineId == _machineId)
        .toList();
    if (onMachine.isEmpty) return null;
    final onShift = onMachine.where((a) => a.shiftId == _shiftId);
    return (onShift.isNotEmpty ? onShift.first : onMachine.first).operatorName;
  }

  Widget _form(
    BuildContext context,
    List<Machine> machines,
    List<RawMaterial> materials, {
    String? usualMachineId,
    String? usualShiftId,
  }) {
    final shifts = ref.watch(shiftsProvider).value ?? const <Shift>[];
    final assignments =
        ref.watch(assignmentsProvider).value ?? const <MachineAssignment>[];

    // An operator's shift comes from the assignment on their usual machine
    // where there is one; otherwise, as for an admin, from the clock. Either
    // way it stays editable — somebody covering a different shift says so.
    if (!_shiftChosen) {
      _shiftId =
          shifts
              .where((s) => s.active && s.id == usualShiftId)
              .firstOrNull
              ?.id ??
          Shift.current(shifts, ref.read(clockProvider)())?.id;
    }
    final target = _target(machines, shifts);
    final date = _entryDate(shifts);

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                MachinePickerCard(
                  machines: machines,
                  selectedId: _machineId,
                  usualMachineId: usualMachineId,
                  date: date,
                  onSelect: (id) => setState(() => _machineId = id),
                  onPickDate: () => _pickDate(date),
                  // An operator is always credited with their own batch, so
                  // naming them back would be noise; an admin needs to know who
                  // the database will credit.
                  note: _isOperator
                      ? null
                      : switch (_creditedTo(assignments)) {
                          final String name => 'Credited to $name.',
                          null => 'Will be recorded against your account.',
                        },
                ),
                const SizedBox(height: 16),
                if (shifts.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: _shiftId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Shift *',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final shift in shifts.where((s) => s.active))
                        DropdownMenuItem(
                          value: shift.id,
                          child: Text('${shift.name} · ${shift.range}'),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _shiftId = value;
                      _shiftChosen = true;
                    }),
                  ),
                const SizedBox(height: 20),
                Text(
                  'Materials used',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                for (final material in materials)
                  _MaterialInput(
                    material: material,
                    controller: _controllerFor(material.id),
                    entered: _quantityOf(material.id),
                  ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _remarks,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Remarks (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  FormErrorCard(_error!),
                ],
              ],
            ),
          ),
        ),
        _SubmitBar(
          total: _total,
          lineCount: _lines.length,
          busy: _submitting,
          onSubmit: _lines.isEmpty || _shiftId == null || target == null
              ? null
              : () => _review(context, target, materials, date),
        ),
      ],
    );
  }

  Future<void> _pickDate(DateTime current) async {
    final picked = await pickEntryDate(context, ref, current);
    if (picked != null) setState(() => _pickedDate = picked);
  }

  /// §44: a confirmation summary before anything is written.
  Future<void> _review(
    BuildContext context,
    OperatorAssignment assignment,
    List<RawMaterial> materials,
    DateTime date,
  ) async {
    final byId = {for (final m in materials) m.id: m};

    final confirmed = await showAppSheet<bool>(
      context: context,
      builder: (context) => _ConfirmSheet(
        assignment: assignment,
        entryDate: date,
        lines: _lines,
        materials: byId,
        total: _total,
      ),
    );

    if (confirmed != true || !mounted) return;
    await _submit(assignment, date);
  }

  Future<void> _submit(OperatorAssignment assignment, DateTime date) async {
    final remarks = _remarks.text.trim();
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final result = await ref
          .read(mixtureRepositoryProvider)
          .consume(
            machineId: assignment.machineId,
            shiftId: _shiftId!,
            lines: _lines,
            clientRef: _attempt.forEntry([
              assignment.machineId,
              _shiftId,
              Fmt.isoDate(date),
              for (final line in _lines)
                '${line.rawMaterialId}=${line.quantity}',
              remarks,
            ]),
            entryDate: date,
            remarks: remarks.isEmpty ? null : remarks,
          );

      if (!mounted) return;

      refreshAfterEntry(ref);

      final message = result.duplicate
          ? 'That batch was already recorded — nothing was deducted twice.'
          : 'Batch recorded: ${Fmt.quantity(result.totalQuantity)} kg.';

      setState(() {
        _submitting = false;
        _reset();
      });

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } on AppException catch (error) {
      if (!mounted) return;
      // The figures beside each input were out of date, or this would have been
      // caught before it was sent.
      if (error.kind == AppErrorKind.insufficientStock) invalidateStock(ref);
      setState(() {
        _submitting = false;
        _error = _explain(error);
      });
    }
  }

  /// Insufficient stock carries the numbers in `data`; using them turns
  /// "not enough Raizin" into something an operator can act on.
  String _explain(AppException error) {
    if (error.kind != AppErrorKind.insufficientStock) {
      return entryErrorMessage(error);
    }

    final available = error.data['available'];
    final requested = error.data['requested'];
    if (available == null || requested == null) return error.message;

    final short = (_asDouble(requested) - _asDouble(available)).abs();
    return '${error.message} You entered '
        '${Fmt.quantity(_asDouble(requested))} — '
        '${Fmt.quantity(short)} more than there is. Nothing was deducted.';
  }

  static double _asDouble(Object? value) => switch (value) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s) ?? 0,
    _ => 0,
  };
}

class _MaterialInput extends StatelessWidget {
  const _MaterialInput({
    required this.material,
    required this.controller,
    required this.entered,
  });

  final RawMaterial material;
  final TextEditingController controller;
  final double entered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A hint, not a verdict: the database holds the authoritative balance and
    // may have moved since this screen loaded. It still catches the common case
    // before a batch is thrown away.
    final short = entered > material.quantity;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  material.name,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  'In stock ${Fmt.qtyWithUnit(material.quantity, material.unit)}'
                  '${material.isRecycled ? ' · regrind' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: short ? AppTheme.critical : scheme.onSurfaceVariant,
                    fontWeight: short ? FontWeight.w700 : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 120,
            child: TextFormField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: kilogramInput,
              textAlign: TextAlign.right,
              decoration: InputDecoration(
                hintText: '0',
                suffixText: material.unit,
                isDense: true,
                border: const OutlineInputBorder(),
                errorText: short
                    ? 'Only ${Fmt.quantity(material.quantity)}'
                    : null,
                errorStyle: const TextStyle(fontSize: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubmitBar extends StatelessWidget {
  const _SubmitBar({
    required this.total,
    required this.lineCount,
    required this.busy,
    required this.onSubmit,
  });

  final double total;
  final int lineCount;
  final bool busy;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      elevation: 8,
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Batch total',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        text: Fmt.quantity(total),
                        style: AppTheme.numeric(context, size: 24),
                        children: [
                          TextSpan(
                            text:
                                '  kg · $lineCount '
                                '${lineCount == 1 ? 'material' : 'materials'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: busy ? null : onSubmit,
                style: FilledButton.styleFrom(minimumSize: const Size(120, 52)),
                child: busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Review'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.assignment,
    required this.entryDate,
    required this.lines,
    required this.materials,
    required this.total,
  });

  final OperatorAssignment assignment;
  final DateTime entryDate;
  final List<MixtureLine> lines;
  final Map<String, RawMaterial> materials;
  final double total;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Text(
            'Confirm this batch',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            [
              assignment.machineName,
              if (assignment.shiftName != null) assignment.shiftName!,
              Fmt.date(entryDate),
            ].join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      materials[line.rawMaterialId]?.name ?? 'Material',
                    ),
                  ),
                  Text(
                    Fmt.qtyWithUnit(
                      line.quantity,
                      materials[line.rawMaterialId]?.unit ?? 'kg',
                    ),
                    style: AppTheme.numeric(context, size: 16),
                  ),
                ],
              ),
            ),
          const Divider(height: 28),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Total',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '${Fmt.quantity(total)} kg',
                style: AppTheme.numeric(context, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            child: const Text('Record batch'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Go back and change it'),
          ),
        ],
      ),
    );
  }
}
