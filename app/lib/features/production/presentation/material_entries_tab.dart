import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/history.dart';
import '../../../core/widgets/panels.dart';
import '../../../core/widgets/show_older.dart';
import '../../../core/widgets/state_views.dart';
import '../../cancelling/domain/cancellation.dart';
import '../../cancelling/presentation/cancel_entry.dart';
import '../../masters/presentation/widgets/master_scaffold.dart';
import '../../mixture/data/mixture_repository.dart';

/// Every material entry in the factory, newest day first (A52).
///
/// Beside the production it fed: until now an administrator could see what came
/// out of a machine and not what had been recorded going in, so a wrong batch
/// had nowhere to be found, let alone cancelled.
class MaterialEntriesTab extends ConsumerWidget {
  const MaterialEntriesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(materialEntriesProvider);

    return RefreshIndicator(
      onRefresh: () async => ref.refresh(materialEntriesProvider.future),
      child: AsyncView<History<MaterialEntry>>(
        value: entries,
        onRetry: () => ref.invalidate(materialEntriesProvider),
        builder: (context, history) {
          final rows = history.rows;
          if (rows.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 120),
                EmptyView(
                  message: 'No material has been recorded yet.',
                  icon: Icons.science_outlined,
                ),
              ],
            );
          }

          final byDay = <String, List<MaterialEntry>>{};
          for (final row in rows) {
            byDay.putIfAbsent(Fmt.isoDate(row.entryDate), () => []).add(row);
          }
          final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));

          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: days.length + 1,
            itemBuilder: (context, index) {
              if (index == days.length) {
                return ShowOlder(
                  value: entries,
                  list: EntryKind.material,
                  reload: () => ref.invalidate(materialEntriesProvider),
                );
              }

              final onDay = byDay[days[index]]!;
              final day = onDay.first.entryDate;
              final total = onDay.live.fold<double>(
                0,
                (sum, e) => sum + e.totalKg,
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionHeader(
                    title: '${Fmt.relativeDay(day)} · ${Fmt.weekday(day)}',
                    trailing: Text(
                      '${Fmt.quantity(total)} kg',
                      style: AppTheme.numeric(context, size: 14),
                    ),
                  ),
                  Card(
                    child: Column(
                      children: [
                        for (final (i, entry) in onDay.indexed) ...[
                          if (i > 0) const Divider(height: 1),
                          _MaterialTile(entry: entry),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _MaterialTile extends ConsumerWidget {
  const _MaterialTile({required this.entry});

  final MaterialEntry entry;

  void _cancel(BuildContext context, WidgetRef ref) {
    // The database refuses this too; said here so nobody writes a reason first.
    if (entry.runs > 0) {
      showMessage(
        context,
        'Production was recorded from this material. Cancel that production '
        'entry first.',
        error: true,
      );
      return;
    }
    cancelEntry(
      context,
      ref,
      kind: EntryKind.material,
      id: entry.id,
      entry: entry.materials,
      details: '${entry.where} · ${Fmt.relativeDay(entry.entryDate)}',
      effect: '${Fmt.quantity(entry.totalKg)} kg goes back into stock.',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cancellation = entry.cancellation;

    final name = theme.textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final figure = AppTheme.numeric(context, size: 17);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, cancellation == null ? 4 : 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.materials,
                  style: cancellation == null
                      ? name
                      : cancelledStyle(context, name),
                ),
                const SizedBox(height: 2),
                Text(
                  entry.where,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (entry.remarks?.isNotEmpty ?? false) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.remarks!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                if (cancellation != null) CancelledNote(cancellation),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${Fmt.quantity(entry.totalKg)} kg',
                style: cancellation == null
                    ? figure
                    : cancelledStyle(context, figure),
              ),
              const SizedBox(height: 4),
              Text(
                Fmt.time(entry.createdAt.toLocal()),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.outline,
                ),
              ),
            ],
          ),
          if (cancellation == null)
            EntryMenu(onCancel: () => _cancel(context, ref)),
        ],
      ),
    );
  }
}
