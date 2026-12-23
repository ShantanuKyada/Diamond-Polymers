import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../cancelling/domain/cancellation.dart';
import '../../dispatch/data/dispatch_repository.dart';
import '../../mixture/data/mixture_repository.dart';
import '../../production/data/production_repository.dart';
import '../../production/domain/production.dart';
import '../../wastage/data/wastage_repository.dart';

/// Every live entry of a period (A53).
class ReportData {
  const ReportData({
    required this.production,
    required this.material,
    required this.dispatches,
    required this.wastage,
  });

  final List<ProductionEntry> production;
  final List<MaterialEntry> material;
  final List<Dispatch> dispatches;
  final List<WastageEntry> wastage;

  /// Each raw material put into the machines, most of it first (A58).
  List<MaterialAmount> get materialUsed {
    final used = <(String, String?), double>{};
    for (final entry in material) {
      for (final m in entry.materials) {
        used.update((m.name, m.unit), (sum) => sum + m.quantity,
            ifAbsent: () => m.quantity);
      }
    }
    return [
      for (final MapEntry(key: (name, unit), value: quantity) in used.entries)
        (name: name, quantity: quantity, unit: unit),
    ]..sort((a, b) => b.quantity.compareTo(a.quantity));
  }
}

/// What the Reports screen adds up, from a day until now.
///
/// Not the lists the other screens show: those stop at the newest hundred or
/// so, which is right for reading and made every total here too low once a
/// period held more. If any part cannot be read the whole report says so,
/// rather than showing a figure that is missing something.
final reportProvider =
    FutureProvider.family<ReportData, DateTime>((ref, from) async {
  final production = ref.watch(productionRepositoryProvider).since(from);
  final material = ref.watch(mixtureRepositoryProvider).since(from);
  final dispatches = ref.watch(dispatchRepositoryProvider).since(from);
  final wastage = ref.watch(wastageRepositoryProvider).since(from);
  await Future.wait([production, material, dispatches, wastage]);

  return ReportData(
    production: (await production).live.toList(growable: false),
    material: (await material).live.toList(growable: false),
    dispatches: (await dispatches).live.toList(growable: false),
    wastage: (await wastage).live.toList(growable: false),
  );
});
