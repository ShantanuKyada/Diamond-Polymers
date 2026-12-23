import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../cancelling/domain/cancellation.dart';
import '../../dispatch/data/dispatch_repository.dart';
import '../../production/data/production_repository.dart';
import '../../production/domain/production.dart';
import '../../wastage/data/wastage_repository.dart';

/// Every live entry of a period (A53).
class ReportData {
  const ReportData({
    required this.production,
    required this.dispatches,
    required this.wastage,
  });

  final List<ProductionEntry> production;
  final List<Dispatch> dispatches;
  final List<WastageEntry> wastage;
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
  final dispatches = ref.watch(dispatchRepositoryProvider).since(from);
  final wastage = ref.watch(wastageRepositoryProvider).since(from);
  await Future.wait([production, dispatches, wastage]);

  return ReportData(
    production: (await production).live.toList(growable: false),
    dispatches: (await dispatches).live.toList(growable: false),
    wastage: (await wastage).live.toList(growable: false),
  );
});
