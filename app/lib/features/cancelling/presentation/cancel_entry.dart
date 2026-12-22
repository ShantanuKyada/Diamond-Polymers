import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/session/refresh_all.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/panels.dart';
import '../../masters/presentation/widgets/master_scaffold.dart';
import '../data/cancel_repository.dart';
import '../domain/cancellation.dart';

/// Asks for a reason, cancels the entry and refreshes everything it touched.
///
/// [entry] names what is being cancelled and [effect] says what happens to the
/// stock, so the wrong row is noticed here rather than afterwards.
Future<void> cancelEntry(
  BuildContext context,
  WidgetRef ref, {
  required EntryKind kind,
  required String id,
  required String entry,
  required String details,
  String? effect,
}) async {
  final what = kind == EntryKind.dispatch ? 'dispatch' : 'entry';
  final reason = TextEditingController();

  final cancelled = await showEditSheet(
    context: context,
    title: 'Cancel this $what?',
    saveLabel: 'Cancel $what',
    dismissLabel: 'Keep $what',
    destructive: true,
    fields: (_) => [
      _Summary(entry: entry, details: details, effect: effect),
      const SizedBox(height: 18),
      SheetField(
        controller: reason,
        label: 'Reason',
        required: true,
        maxLines: 2,
      ),
    ],
    onSave: () =>
        ref.read(cancelRepositoryProvider).cancel(kind, id, reason.text.trim()),
  );

  if (!cancelled || !context.mounted) return;
  refreshAfterCancel(ref);
  showMessage(
    context,
    kind == EntryKind.dispatch ? 'Dispatch cancelled' : 'Entry cancelled',
  );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.entry, required this.details, this.effect});

  final String entry;
  final String details;
  final String? effect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          details,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (effect != null) ...[
          const SizedBox(height: 10),
          Text(effect!, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }
}

/// The ⋮ on an entry in an administrator's list. Behind a menu, so that it is
/// not pressed by a thumb that was scrolling.
class EntryMenu extends StatelessWidget {
  const EntryMenu({
    super.key,
    required this.onCancel,
    this.label = 'Cancel entry',
  });

  final VoidCallback onCancel;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      child: PopupMenuButton<void>(
        tooltip: 'More',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.more_vert_rounded, size: 20),
        itemBuilder: (_) => [
          PopupMenuItem<void>(
            onTap: onCancel,
            child: Text(label),
          ),
        ],
      ),
    );
  }
}

/// "Cancelled", with the reason, who and when.
class CancelledNote extends StatelessWidget {
  const CancelledNote(this.cancellation, {super.key});

  final Cancellation cancellation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final at = cancellation.at.toLocal();
    final by = cancellation.by;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StatusChip(status: 'CANCELLED'),
          const SizedBox(height: 4),
          Text(cancellation.reason, style: theme.textTheme.bodySmall),
          Text(
            [
              if (by != null && by.isNotEmpty) by,
              '${Fmt.relativeDay(at)}, ${Fmt.time(at)}',
            ].join(' · '),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// How a cancelled entry's name and figures are drawn: struck through, and
/// quieter than the entries that count.
TextStyle? cancelledStyle(BuildContext context, TextStyle? style) =>
    style?.copyWith(
      decoration: TextDecoration.lineThrough,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
