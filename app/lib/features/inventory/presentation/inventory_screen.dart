import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/session/refresh_all.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/attempt_key.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/panels.dart';
import '../../../core/widgets/responsive.dart';
import '../../../core/widgets/state_views.dart';
import '../../dashboard/domain/dashboard_models.dart';
import '../../masters/data/masters_repository.dart';
import '../../masters/domain/masters.dart';
import '../../masters/presentation/widgets/master_scaffold.dart';
import '../data/inventory_repository.dart';
import '../domain/inventory.dart';

/// Inventory (§13, §30, Phase 3).
///
/// Three tabs because there are three genuinely different inventories, not one
/// with a filter: raw material in kilograms, finished goods in bundles, and
/// regrind, which is raw material that used to be finished goods.
class InventoryScreen extends ConsumerWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Inventory'),
          bottom: const TabBar(
            tabs: [
              FitTab('Raw material'),
              FitTab('Finished goods'),
              FitTab('Regrind'),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => invalidateStock(ref),
            ),
          ],
        ),
        body: const PageBody(
          child: TabBarView(
            children: [
              _RawMaterialTab(),
              _FinishedGoodsTab(),
              _RegrindTab(),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Raw material
// =============================================================================

class _RawMaterialTab extends ConsumerWidget {
  const _RawMaterialTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materials = ref.watch(rawMaterialsProvider);

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(rawMaterialsProvider),
      child: AsyncView<List<RawMaterial>>(
        value: materials,
        onRetry: () => ref.invalidate(rawMaterialsProvider),
        builder: (context, rows) {
          if (rows.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 100),
                EmptyView(
                  message: 'No raw materials configured.',
                  icon: Icons.science_outlined,
                ),
              ],
            );
          }

          // Virgin first, regrind after: they are read differently, and mixing
          // them in one alphabetical list hides the split that matters.
          final virgin = rows.where((m) => !m.isRecycled).toList();
          final regrind = rows.where((m) => m.isRecycled).toList();

          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              for (final material in virgin)
                _MaterialTile(
                  material: material,
                  onStockIn: () => _stockIn(context, ref, material),
                  onAdjust: () => _adjust(context, ref, material),
                ),
              if (regrind.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: SectionHeader(title: 'Regrind'),
                ),
                for (final material in regrind)
                  _MaterialTile(
                    material: material,
                    onStockIn: () => _stockIn(context, ref, material),
                    onAdjust: () => _adjust(context, ref, material),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _stockIn(
    BuildContext context,
    WidgetRef ref,
    RawMaterial material,
  ) async {
    final quantity = TextEditingController();
    final remarks = TextEditingController();
    final attempt = AttemptKey();

    final saved = await showEditSheet(
      context: context,
      title: 'Stock in — ${material.name}',
      saveLabel: 'Add to stock',
      fields: (rebuild) => [
        _InStockNow(Fmt.qtyWithUnit(material.quantity, material.unit)),
        SheetField(
          controller: quantity,
          label: 'Quantity received (${material.unit})',
          required: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            final parsed = double.tryParse((value ?? '').trim());
            if (parsed == null) return 'Enter a number';
            if (parsed <= 0) return 'Must be greater than zero';
            return null;
          },
        ),
        SheetField(
          controller: remarks,
          label: 'Remarks',
          hint: 'Supplier, invoice number',
          maxLines: 2,
        ),
      ],
      onSave: () async {
        final amount = double.parse(quantity.text.trim());
        final note = _orNull(remarks.text);
        await ref.read(inventoryRepositoryProvider).stockIn(
              rawMaterialId: material.id,
              quantity: amount,
              clientRef: attempt.forEntry([amount, note]),
              remarks: note,
            );
      },
    );

    if (saved) {
      refreshAfterEntry(ref);
      if (context.mounted) showMessage(context, 'Stock added');
    }
  }

  Future<void> _adjust(
    BuildContext context,
    WidgetRef ref,
    RawMaterial material,
  ) {
    return _showAdjustSheet(
      context: context,
      ref: ref,
      name: material.name,
      unit: material.unit,
      inStock: material.quantity,
      onSave: (delta, reason, clientRef) =>
          ref.read(inventoryRepositoryProvider).adjust(
                rawMaterialId: material.id,
                delta: delta,
                clientRef: clientRef,
                remarks: reason,
              ),
    );
  }
}

String? _orNull(String text) => text.trim().isEmpty ? null : text.trim();

/// Corrects a stock figure that does not match what is on the floor.
///
/// One sheet for raw material and for finished goods. Which way the correction
/// goes is a choice rather than a minus sign: a sign is easy to leave out, and
/// leaving it out doubles the mistake instead of fixing it.
Future<void> _showAdjustSheet({
  required BuildContext context,
  required WidgetRef ref,
  required String name,
  required String unit,
  required double inStock,
  required Future<void> Function(double delta, String reason, String clientRef)
      onSave,
  bool wholeNumbers = false,
}) async {
  final quantity = TextEditingController();
  final reason = TextEditingController();
  final attempt = AttemptKey();
  var remove = true;

  final saved = await showEditSheet(
    context: context,
    title: 'Adjust $name',
    fields: (rebuild) => [
      _InStockNow(Fmt.qtyWithUnit(inStock, unit)),
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Remove')),
            ButtonSegment(value: false, label: Text('Add')),
          ],
          selected: {remove},
          showSelectedIcon: false,
          onSelectionChanged: (picked) {
            remove = picked.first;
            rebuild();
          },
        ),
      ),
      SheetField(
        controller: quantity,
        label: 'Quantity ($unit)',
        required: true,
        keyboardType: TextInputType.numberWithOptions(decimal: !wholeNumbers),
        validator: (value) {
          final text = (value ?? '').trim();
          final parsed =
              wholeNumbers ? int.tryParse(text) : double.tryParse(text);
          if (parsed == null) {
            return wholeNumbers ? 'Enter a whole number' : 'Enter a number';
          }
          if (parsed <= 0) return 'Must be greater than zero';
          if (remove && parsed > inStock) {
            return 'Only ${Fmt.qtyWithUnit(inStock, unit)} in stock';
          }
          return null;
        },
      ),
      SheetField(
        controller: reason,
        label: 'Reason',
        hint: 'Counted again, typed wrongly',
        required: true,
        maxLines: 2,
      ),
    ],
    onSave: () async {
      final amount = double.parse(quantity.text.trim());
      final delta = remove ? -amount : amount;
      final why = reason.text.trim();
      await onSave(delta, why, attempt.forEntry([delta, why]));
    },
  );

  if (saved) {
    refreshAfterEntry(ref);
    if (context.mounted) showMessage(context, 'Stock adjusted');
  }
}

class _InStockNow extends StatelessWidget {
  const _InStockNow(this.quantity);

  final String quantity;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(
        'In stock now: $quantity',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile({
    required this.material,
    required this.onStockIn,
    required this.onAdjust,
  });

  final RawMaterial material;
  final VoidCallback onStockIn;
  final VoidCallback onAdjust;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      title: Row(
        children: [
          Expanded(child: Text(material.name)),
          StatusChip(status: material.status),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    Fmt.qtyWithUnit(material.quantity, material.unit),
                    style: AppTheme.numeric(context, size: 22),
                  ),
                  Text(
                    material.minimumStock == 0
                        ? '${material.code} · no reorder level'
                        : '${material.code} · reorder at '
                            '${Fmt.qtyWithUnit(material.minimumStock, material.unit)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onStockIn, child: const Text('Stock in')),
            TextButton(onPressed: onAdjust, child: const Text('Adjust')),
          ],
        ),
      ),
      isThreeLine: true,
    );
  }
}

// =============================================================================
// Finished goods
// =============================================================================

class _FinishedGoodsTab extends ConsumerWidget {
  const _FinishedGoodsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stock = ref.watch(finishedGoodsProvider);
    // Weights come from the product catalogue, so bundles can also be shown in
    // kilograms. A pair with no product has no weight, which is itself worth
    // saying: production of it would be refused.
    final products = ref.watch(productsProvider).value ?? const <PipeProduct>[];
    final weights = {
      for (final p in products) '${p.pipeTypeId}|${p.pipeSizeId}': p.bundleWeightKg,
    };
    final bagged = {
      for (final p in products)
        if (p.hasBagPacking) '${p.pipeTypeId}|${p.pipeSizeId}',
    };

    return RefreshIndicator(
      onRefresh: () async => invalidateStock(ref),
      child: AsyncView<List<FinishedGoodsStock>>(
        value: stock,
        onRetry: () => ref.invalidate(finishedGoodsProvider),
        builder: (context, rows) {
          if (rows.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 100),
                EmptyView(
                  message: 'No pipe types and sizes configured yet.',
                  icon: Icons.category_outlined,
                ),
              ],
            );
          }

          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: rows.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final row = rows[index];
              return _FinishedGoodsTile(
                row: row,
                bundleWeightKg: weights[row.productKey],
                packedInBags: bagged.contains(row.productKey),
                onAdjust: () => _showAdjustSheet(
                  context: context,
                  ref: ref,
                  name: row.label,
                  unit: 'bundles',
                  inStock: row.bundles.toDouble(),
                  wholeNumbers: true,
                  onSave: (delta, reason, clientRef) =>
                      ref.read(inventoryRepositoryProvider).adjustFinishedGoods(
                            pipeTypeId: row.pipeTypeId,
                            pipeSizeId: row.pipeSizeId,
                            delta: delta.round(),
                            clientRef: clientRef,
                            remarks: reason,
                          ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _FinishedGoodsTile extends StatelessWidget {
  const _FinishedGoodsTile({
    required this.row,
    required this.bundleWeightKg,
    required this.onAdjust,
    this.packedInBags = false,
  });

  final FinishedGoodsStock row;
  final double? bundleWeightKg;
  final VoidCallback onAdjust;

  /// Bags are a separate balance (A25), shown only where the product is packed
  /// in bags or bag stock exists.
  final bool packedInBags;

  Widget _amount(BuildContext context, int count, String unit) => Text.rich(
        TextSpan(
          text: Fmt.count(count),
          style: AppTheme.numeric(context, size: 22),
          children: [
            TextSpan(
              text: ' $unit',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      title: Row(
        children: [
          Expanded(child: Text(row.label)),
          StatusChip(status: row.status),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 14,
                    children: [
                      _amount(context, row.bundles, 'bundles'),
                      if (packedInBags || row.bags > 0)
                        _amount(context, row.bags, 'bags'),
                    ],
                  ),
                  Text(
                    [
                      bundleWeightKg == null
                          // Actionable, not decorative: this pair cannot be
                          // produced.
                          ? 'No bundle weight set'
                          : '≈ ${Fmt.quantity(row.bundles * bundleWeightKg!)} kg',
                      if (row.minimumStock > 0)
                        'reorder at ${Fmt.count(row.minimumStock)}',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: bundleWeightKg == null
                              ? AppTheme.low
                              : scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onAdjust, child: const Text('Adjust')),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Regrind
// =============================================================================

class _RegrindTab extends ConsumerWidget {
  const _RegrindTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stock = ref.watch(recycledStockProvider);

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(recycledStockProvider),
      child: AsyncView<List<RecycledStock>>(
        value: stock,
        onRetry: () => ref.invalidate(recycledStockProvider),
        builder: (context, rows) {
          if (rows.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 100),
                EmptyView(
                  message: 'No regrind yet. Add a raw material with the '
                      'category Recycled.',
                  icon: Icons.recycling_outlined,
                ),
              ],
            );
          }

          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 6, bottom: 24),
            children: [
              for (final pool in rows)
                Card(
                  margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pool.name,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            _Figure(
                              label: 'In stock',
                              value: Fmt.quantity(pool.quantity),
                              unit: pool.unit,
                              tone: AppTheme.good,
                            ),
                            _Figure(
                              label: 'From shredding',
                              value: Fmt.quantity(pool.totalRecovered),
                              unit: pool.unit,
                            ),
                            _Figure(
                              label: 'Used',
                              value: Fmt.quantity(pool.totalConsumed),
                              unit: pool.unit,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.label,
    required this.value,
    required this.unit,
    this.tone,
  });

  final String label;
  final String value;
  final String unit;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              text: value,
              style: AppTheme.numeric(context, size: 18)
                  .copyWith(color: tone ?? scheme.onSurface),
              children: [
                TextSpan(
                  text: ' $unit',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
