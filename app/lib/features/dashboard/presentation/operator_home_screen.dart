import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/clock.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/panels.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/session_controller.dart';
import '../../masters/data/settings_values.dart';
import '../../staff/data/staff_repository.dart';
import '../data/dashboard_repository.dart';
import '../domain/dashboard_models.dart';
import '../../../core/widgets/responsive.dart';

/// The operator's home. Deliberately much simpler than the admin dashboard:
/// the two entries that make up a run are one tap away, material first because a
/// run is recorded against the material that fed it (A45), and attendance is
/// visible without asking for it (§28, A33). Somebody who does not run a
/// machine is offered neither (A40).
class OperatorHomeScreen extends ConsumerWidget {
  const OperatorHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(operatorDashboardProvider);
    final user = ref.watch(currentUserProvider);
    final factoryName = ref.watch(factoryNameProvider);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Home'),
            Text(
              factoryName,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: PageBody(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(myAttendanceProvider);
            return ref.refresh(operatorDashboardProvider.future);
          },
          child: AsyncView<OperatorDashboard>(
            value: snapshot,
            onRetry: () => ref.invalidate(operatorDashboardProvider),
            builder: (context, data) => _Content(
              data: data,
              operatorName: user?.name ?? '',
              employeeCode: user?.employeeCode ?? '',
              runsMachines: user?.runsMachines ?? false,
            ),
          ),
        ),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content({
    required this.data,
    required this.operatorName,
    required this.employeeCode,
    required this.runsMachines,
  });

  final OperatorDashboard data;
  final String operatorName;
  final String employeeCode;
  final bool runsMachines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final assignment = data.assignment;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // ---- Who and where ------------------------------------------------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: scheme.primaryContainer,
                      child: Text(
                        operatorName.isEmpty ? '?' : operatorName[0],
                        style: TextStyle(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            operatorName,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            employeeCode,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      Fmt.relativeDay(data.date),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                // Only when somebody has one. Nobody needs a usual machine to
                // record work (A47), so its absence is not worth a warning.
                if (runsMachines && assignment != null) ...[
                  const Divider(height: 28),
                  Row(
                    children: [
                      Expanded(
                        child: _Fact(
                          icon: Icons.precision_manufacturing_outlined,
                          label: 'Usual machine',
                          value: assignment.machineName,
                        ),
                      ),
                      Expanded(
                        child: _Fact(
                          icon: Icons.schedule_rounded,
                          label: 'Shift',
                          value: assignment.shiftName ?? 'Not set',
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),

        // ---- Primary action (§28: one tap) ----------------------------------
        if (runsMachines) ...[
          const SectionHeader(title: 'Record'),
          _ActionCard(
            icon: Icons.science_outlined,
            label: 'Material entry',
            caption: 'What went into the machine',
            onTap: () => context.goNamed(AppRoute.operatorMaterialEntry.name),
          ),
          const SizedBox(height: 10),
          _ActionCard(
            icon: Icons.add_box_outlined,
            label: 'Production entry',
            caption: 'Bundles and bags made',
            onTap: () => context.goNamed(AppRoute.productionEntry.name),
          ),
        ],

        // ---- Attendance (A33) ---------------------------------------------
        const SectionHeader(title: 'Attendance'),
        const _AttendanceSection(),

        // ---- Pay (A39) ------------------------------------------------------
        // Only when there is something to say. A row that permanently reads
        // "nothing owed" is one more thing to scroll past on a screen whose
        // whole point is one tap to record work; the full history is under
        // Profile either way.
        const _PayPrompt(),

        if (runsMachines) ...[
          // ---- Today ----------------------------------------------------------
          const SectionHeader(title: 'Today'),
          StatGrid(
            children: [
              StatTile(
                label: 'Bundles produced',
                value: Fmt.count(data.bundlesToday),
                icon: Icons.inventory_2_outlined,
              ),
              StatTile(
                label: 'Entries',
                value: Fmt.count(data.entryCount),
                icon: Icons.checklist_rounded,
              ),
            ],
          ),

          if (data.consumptionToday.isNotEmpty) ...[
            const SectionHeader(title: 'Material used today'),
            Card(
              child: Column(
                children: [
                  for (final (index, line)
                      in data.consumptionToday.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    DataRow2(
                      label: line.name,
                      value: Fmt.qtyWithUnit(line.consumed, line.unit),
                    ),
                  ],
                ],
              ),
            ),
          ],

          // ---- Recent ----------------------------------------------------------
          const SectionHeader(title: 'Recent entries'),
          if (data.recentProduction.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                child: Center(child: Text('Nothing recorded yet today.')),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (final (index, entry)
                      in data.recentProduction.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    ListTile(
                      title: Text(
                        '${entry.pipeTypeName} · ${entry.pipeSizeName}',
                      ),
                      subtitle: Text(
                        '${entry.shiftName} · ${Fmt.dateTime(entry.createdAt)}',
                      ),
                      trailing: Text(
                        Fmt.count(entry.bundles),
                        style: AppTheme.numeric(context, size: 16),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.label,
    required this.onTap,
    this.caption,
  });

  final IconData icon;
  final String label;
  final String? caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      color: scheme.primaryContainer,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 18),
          child: Row(
            children: [
              Icon(icon, size: 32, color: scheme.onPrimaryContainer),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (caption != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        caption!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onPrimaryContainer.withValues(
                            alpha: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: scheme.onPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Today's attendance, then the week behind it (A33).
///
/// Read-only: the section reports what has been recorded. Row level security
/// limits `v_attendance_days` to the person signed in.
class _AttendanceSection extends ConsumerWidget {
  const _AttendanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(myAttendanceProvider);

    return days.when(
      loading: () => const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (error, stack) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.error_outline_rounded),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('Attendance could not be loaded right now.'),
              ),
              TextButton(
                onPressed: () => ref.invalidate(myAttendanceProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
      data: (rows) {
        final todayIso = Fmt.isoDate(ref.watch(todayProvider));
        AttendanceDay? today;
        for (final row in rows) {
          if (Fmt.isoDate(row.workDate) == todayIso) today = row;
        }
        final earlier = rows
            .where((r) => Fmt.isoDate(r.workDate) != todayIso)
            .toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TodayAttendance(day: today),
            if (earlier.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                      child: Row(
                        children: [
                          Text(
                            'This week',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${earlier.where((d) => d.status == 'PRESENT').length} '
                              'of ${earlier.length} present',
                              textAlign: TextAlign.end,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final (index, day) in earlier.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      _AttendanceRow(day: day),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TodayAttendance extends StatelessWidget {
  const _TodayAttendance({required this.day});

  final AttendanceDay? day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = day;

    final (headline, tone, icon) = switch (today) {
      null => ('Not checked in yet', AppTheme.neutral, Icons.login_rounded),
      final d when d.isOnSite => (
        'On shift now',
        AppTheme.good,
        Icons.badge_outlined,
      ),
      final d when d.punchOutAt != null => (
        'Shift complete',
        AppTheme.good,
        Icons.task_alt_rounded,
      ),
      final d when d.status == 'ABSENT' => (
        'Marked absent',
        AppTheme.critical,
        Icons.event_busy_outlined,
      ),
      final d when d.status == 'PAID_LEAVE' => (
        'On leave today',
        AppTheme.neutral,
        Icons.beach_access_outlined,
      ),
      _ => (
        'Attendance marked',
        AppTheme.neutral,
        Icons.event_available_outlined,
      ),
    };

    String time(DateTime? value) =>
        value == null ? '—' : Fmt.time(value.toLocal());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: tone.withValues(alpha: 0.14),
                  child: Icon(icon, color: tone, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        today?.shiftName == null
                            ? 'Today'
                            : 'Today · ${today!.shiftName} shift',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (today != null) StatusChip(status: today.status),
              ],
            ),
            if (today != null) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: _TimeFact(
                      label: 'Checked in',
                      value: time(today.punchInAt),
                    ),
                  ),
                  Expanded(
                    child: _TimeFact(
                      label: 'Checked out',
                      value: time(today.punchOutAt),
                    ),
                  ),
                  Expanded(
                    child: _TimeFact(
                      label: 'Hours',
                      value: today.workedHours > 0
                          ? Fmt.quantity(today.workedHours)
                          : '—',
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimeFact extends StatelessWidget {
  const _TimeFact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(value, style: AppTheme.numeric(context, size: 17)),
      ],
    );
  }
}

class _AttendanceRow extends StatelessWidget {
  const _AttendanceRow({required this.day});

  final AttendanceDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final times = [
      if (day.punchInAt != null) Fmt.time(day.punchInAt!.toLocal()),
      if (day.punchOutAt != null) Fmt.time(day.punchOutAt!.toLocal()),
    ].join(' – ');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Fmt.relativeDay(day.workDate),
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  [
                    if (day.shiftName != null) day.shiftName!,
                    if (times.isNotEmpty) times,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (day.workedHours > 0) ...[
            Text(
              '${Fmt.quantity(day.workedHours)} h',
              style: AppTheme.numeric(context, size: 14),
            ),
            const SizedBox(width: 10),
          ],
          StatusChip(status: day.status),
        ],
      ),
    );
  }
}

/// Says so when the factory owes this worker money, and otherwise says nothing.
///
/// Draft months are excluded: a figure the office has not agreed yet is not a
/// debt, and showing it as one would promise something that can still change.
class _PayPrompt extends ConsumerWidget {
  const _PayPrompt();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final payslips = ref.watch(myPayslipsProvider).value;
    if (payslips == null) return const SizedBox.shrink();

    final owed = payslips
        .where((p) => !p.isDraft)
        .fold<double>(0, (sum, p) => sum + p.outstanding);
    if (owed <= 0) return const SizedBox.shrink();

    final symbol = ref.watch(currencySymbolProvider);

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Card(
        child: ListTile(
          leading: Icon(Icons.payments_outlined, color: AppTheme.low),
          title: Text('${Fmt.money(owed, symbol: symbol)} still to come'),
          subtitle: const Text('Tap to see your payslips'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoute.myPay.name),
        ),
      ),
    );
  }
}
