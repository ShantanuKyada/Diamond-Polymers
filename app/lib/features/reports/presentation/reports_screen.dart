import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/clock.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/panels.dart';
import '../../../core/widgets/state_views.dart';
import '../../dashboard/domain/dashboard_models.dart';
import '../../dispatch/data/dispatch_repository.dart';
import '../../inventory/data/inventory_repository.dart';
import '../../masters/data/masters_repository.dart';
import '../../masters/domain/masters.dart';
import '../../mixture/data/mixture_repository.dart';
import '../../production/domain/production.dart';
import '../../wastage/data/wastage_repository.dart';
import '../data/report_data.dart';
import '../../../core/widgets/responsive.dart';

/// Reports (§49).
///
/// Adds up every live entry of the period, read for the purpose
/// ([reportProvider]). The period selector drives everything at once.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  int _days = 7;

  String get _periodLabel => switch (_days) {
        0 => 'Today',
        7 => 'Last 7 days',
        30 => 'Last 30 days',
        _ => 'Last $_days days',
      };

  @override
  Widget build(BuildContext context) {
    // A date without a time, so the key is the same on every build.
    final today = ref.watch(todayProvider);
    final from = _days == 0
        ? today
        : DateTime(today.year, today.month, today.day - (_days - 1));

    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: PageBody(child: RefreshIndicator(
        onRefresh: () async {
          invalidateStock(ref);
          return ref.refresh(reportProvider(from).future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _PeriodPicker(
              selected: _days,
              onSelect: (days) => setState(() => _days = days),
            ),

            AsyncView<ReportData>(
              value: ref.watch(reportProvider(from)),
              onRetry: () => ref.invalidate(reportProvider(from)),
              builder: (context, report) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ProductionSection(
                    entries: report.production,
                    periodLabel: _periodLabel,
                  ),
                  _MaterialSection(used: report.materialUsed),
                  _DispatchSection(dispatches: report.dispatches),
                  _WastageSection(entries: report.wastage),
                ],
              ),
            ),
            const _ClosingStockSection(),
          ],
        ),
      )),
    );
  }
}

class _PeriodPicker extends StatelessWidget {
  const _PeriodPicker({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    // A Wrap rather than a Row: three chips plus their padding are wider than
    // a 412dp phone, and a fourth range would make it worse.
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (days, label) in const [
          (0, 'Today'),
          (7, '7 days'),
          (30, '30 days'),
        ])
          Padding(
            padding: EdgeInsets.zero,
            child: ChoiceChip(
              label: Text(label),
              selected: selected == days,
              onSelected: (_) => onSelect(days),
            ),
          ),
      ],
    );
  }
}

class _ProductionSection extends ConsumerWidget {
  const _ProductionSection({required this.entries, required this.periodLabel});

  final List<ProductionEntry> entries;
  final String periodLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundles = entries.fold<int>(0, (sum, e) => sum + e.bundleQuantity);
    final bags = entries.fold<int>(0, (sum, e) => sum + e.bagQuantity);
    final scrap =
        entries.fold<double>(0, (sum, e) => sum + e.wastageQuantity);
    final used =
        entries.fold<double>(0, (sum, e) => sum + (e.wastageUsedKg ?? 0));
    final usedEntries = entries.where((e) => e.wastageUsed).length;

    final sizes = _sizes(ref);
    Widget by(String title, String Function(ProductionEntry) key) {
      final amounts = <String, _Amount>{};
      for (final e in entries) {
        amounts.putIfAbsent(key(e), _Amount.new).add(
              e.bundleQuantity,
              e.bagQuantity,
              sizes[(e.pipeTypeId, e.pipeSizeId)],
            );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [SectionHeader(title: title), _Breakdown(amounts: amounts)],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: 'Production · $periodLabel'),
        StatGrid(
          children: [
            StatTile(
              label: 'Bundles produced',
              value: Fmt.count(bundles),
              icon: Icons.inventory_2_outlined,
            ),
            StatTile(
              label: 'Bags produced',
              value: Fmt.count(bags),
              icon: Icons.shopping_bag_outlined,
            ),
          ],
        ),
        const SizedBox(height: 12),
        StatGrid(
          children: [
            StatTile(
              label: 'Wastage material used',
              value: Fmt.quantity(used),
              unit: 'kg',
              icon: Icons.recycling_outlined,
              tone: used > 0 ? AppTheme.good : null,
            ),
            StatTile(
              label: 'Scrap generated',
              value: Fmt.quantity(scrap),
              unit: 'kg',
              icon: Icons.delete_outline_rounded,
              tone: scrap > 0 ? AppTheme.low : null,
            ),
          ],
        ),
        if (entries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text(
              'Wastage material was used in $usedEntries of '
              '${entries.length} ${entries.length == 1 ? 'entry' : 'entries'}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No production in this period.'),
              ),
            ),
          )
        else ...[
          by('By shift', (e) => e.shiftName),
          by('By machine', (e) => e.machineName),
          by('By operator', (e) => e.operatorName),
          by('By product', (e) => e.product),
        ],
      ],
    );
  }
}

class _MaterialSection extends StatelessWidget {
  const _MaterialSection({required this.used});

  final List<MaterialAmount> used;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Raw material used'),
        Card(
          child: used.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No raw material used in this period.'),
                )
              : Column(
                  children: [
                    for (final (i, material) in used.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      DataRow2(
                        label: material.name,
                        value: Fmt.qtyWithUnit(material.quantity, material.unit),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _DispatchSection extends ConsumerWidget {
  const _DispatchSection({required this.dispatches});

  final List<Dispatch> dispatches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundles = dispatches.fold<int>(0, (sum, d) => sum + d.totalBundles);
    final bags = dispatches.fold<int>(0, (sum, d) => sum + d.totalBags);

    final sizes = _sizes(ref);
    final byCustomer = <String, _Amount>{};
    for (final dispatch in dispatches) {
      final amount =
          byCustomer.putIfAbsent(dispatch.customerName, _Amount.new);
      for (final line in dispatch.lines) {
        amount.add(line.bundleQuantity, line.bagQuantity,
            sizes[(line.pipeTypeId, line.pipeSizeId)]);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Dispatch'),
        StatGrid(
          children: [
            StatTile(
              label: 'Bundles dispatched',
              value: Fmt.count(bundles),
              icon: Icons.inventory_2_outlined,
            ),
            StatTile(
              label: 'Bags dispatched',
              value: Fmt.count(bags),
              icon: Icons.shopping_bag_outlined,
            ),
            StatTile(
              label: 'Vehicles',
              value: Fmt.count(vehiclesIn(dispatches)),
              icon: Icons.local_shipping_outlined,
            ),
          ],
        ),
        if (byCustomer.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Breakdown(amounts: byCustomer),
        ],
      ],
    );
  }
}

class _WastageSection extends StatelessWidget {
  const _WastageSection({required this.entries});

  final List<WastageEntry> entries;

  @override
  Widget build(BuildContext context) {
    double sum(bool Function(WastageEntry) test) =>
        entries.where(test).fold<double>(0, (total, w) => total + w.quantity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Wastage'),
        StatGrid(
          children: [
            StatTile(
              label: 'Material loss',
              value: Fmt.quantity(
                  sum((w) => w.source == WastageSource.rawMaterialLoss)),
              unit: 'kg',
              icon: Icons.delete_outline_rounded,
              tone: AppTheme.low,
            ),
            StatTile(
              label: 'Collected for reuse',
              value: Fmt.quantity(sum((w) => w.reusable)),
              unit: 'kg',
              icon: Icons.recycling_outlined,
              tone: AppTheme.good,
            ),
          ],
        ),
      ],
    );
  }
}

class _ClosingStockSection extends ConsumerWidget {
  const _ClosingStockSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final finished = ref.watch(finishedGoodsProvider);
    final materials = ref.watch(rawMaterialsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Closing stock'),
        AsyncView<List<RawMaterial>>(
          value: materials,
          onRetry: () => ref.invalidate(rawMaterialsProvider),
          builder: (context, rows) => Card(
            child: Column(
              children: [
                for (final (i, material) in rows.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  DataRow2(
                    label: material.name,
                    value: Fmt.qtyWithUnit(material.quantity, material.unit),
                    trailing: StatusChip(status: material.status),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        AsyncView<List<FinishedGoodsStock>>(
          value: finished,
          onRetry: () => ref.invalidate(finishedGoodsProvider),
          builder: (context, rows) {
            final bundles = rows.fold<int>(0, (sum, r) => sum + r.bundles);
            final bags = rows.fold<int>(0, (sum, r) => sum + r.bags);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StatGrid(
                  children: [
                    StatTile(
                      label: 'Bundles in stock',
                      value: Fmt.count(bundles),
                      icon: Icons.warehouse_outlined,
                    ),
                    StatTile(
                      label: 'Bags in stock',
                      value: Fmt.count(bags),
                      icon: Icons.shopping_bag_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      for (final (i, item) in rows.indexed) ...[
                        if (i > 0) const Divider(height: 1),
                        _GoodsRow(item: item),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// One finished product in stock. The quantity is under the name, because two
/// figures and a status do not fit beside it.
class _GoodsRow extends StatelessWidget {
  const _GoodsRow({required this.item});

  final FinishedGoodsStock item;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.label, style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 2),
                Text(
                  Fmt.packed(item.bundles, item.bags),
                  style: AppTheme.numeric(context, size: 14),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          StatusChip(status: item.status),
        ],
      ),
    );
  }
}

/// The products, by type and size, for judging a bag against a bundle.
Map<(String, String), PipeProduct> _sizes(WidgetRef ref) => {
      for (final product in ref.watch(productsProvider).value ?? const [])
        (product.pipeTypeId, product.pipeSizeId): product,
    };

/// Bundles and bags added up side by side, and how much they come to together
/// for the bar and the order. Only the two counts are ever shown.
class _Amount {
  int bundles = 0;
  int bags = 0;
  double size = 0;

  void add(int bundles, int bags, PipeProduct? product) {
    this.bundles += bundles;
    this.bags += bags;
    size += product?.inBundles(bundles: bundles, bags: bags) ?? bundles;
  }
}

/// A ranked breakdown with proportion bars. Rank plus share answers "who and
/// how much" faster than a table of numbers does.
class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.amounts});

  final Map<String, _Amount> amounts;

  @override
  Widget build(BuildContext context) {
    final entries = amounts.entries.toList()
      ..sort((a, b) => b.value.size.compareTo(a.value.size));
    final max = entries.first.value.size;

    return Card(
      child: Column(
        children: [
          for (final (i, entry) in entries.indexed) ...[
            if (i > 0) const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(flex: 2, child: Text(entry.key)),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: Text(
                          Fmt.packed(entry.value.bundles, entry.value.bags),
                          textAlign: TextAlign.end,
                          style: AppTheme.numeric(context, size: 15),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: max == 0 ? 0 : entry.value.size / max,
                      minHeight: 6,
                      backgroundColor:
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
