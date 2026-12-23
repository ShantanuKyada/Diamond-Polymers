import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/supabase/every_row.dart';
import '../../../core/supabase/latest_days.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/history.dart';
import '../../auth/presentation/session_controller.dart';
import '../../cancelling/domain/cancellation.dart';

/// Recording a mixture batch (§15, §16, Phase 3).
///
/// One call, one transaction. `consume_raw_materials()` validates the entire
/// basket before deducting any of it, so a batch short on one material deducts
/// none of the others — which is what §16 actually demands and what a
/// line-by-line client loop could never guarantee.
///
/// `clientRef` is the idempotency key. The same reference returns the entry that
/// already exists rather than creating a second one, so a double tap, or a
/// timeout followed by a retry, cannot post the batch twice. The caller must
/// keep the reference across retries and only mint a new one for a genuinely
/// new batch.
class MixtureRepository {
  const MixtureRepository(this._client);

  final SupabaseClient _client;

  Future<MixtureResult> consume({
    required String machineId,
    required String shiftId,
    required List<MixtureLine> lines,
    required String clientRef,
    DateTime? entryDate,
    String? remarks,
  }) async {
    try {
      final response = await _client.rpc<Map<String, dynamic>>(
        'consume_raw_materials',
        params: {
          'p_machine_id': machineId,
          'p_shift_id': shiftId,
          'p_lines': [
            for (final line in lines)
              {
                'raw_material_id': line.rawMaterialId,
                'quantity': line.quantity,
              },
          ],
          'p_client_ref': clientRef,
          'p_entry_date': Fmt.isoDate(entryDate ?? DateTime.now()),
          'p_remarks': remarks,
        },
      );
      return MixtureResult.from(response);
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }

  /// Recent batches on a machine, newest first (A37).
  ///
  /// Only the machine is filtered on, deliberately: a machine charged near the
  /// end of a shift is often run out in the next, and the Night shift crosses
  /// midnight every time. Narrowing to today or to one shift would hide the
  /// batch the operator is actually standing in front of.
  Future<List<MixtureBatch>> recentBatches({
    required String machineId,
    int limit = 15,
  }) async {
    try {
      final rows = await _client
          .from('v_batch_yield')
          .select()
          .eq('machine_id', machineId)
          .order('created_at', ascending: false)
          .limit(limit);
      return rows.map(MixtureBatch.from).toList(growable: false);
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }

  /// The newest material entries, in whole days (A55), cancelled ones included
  /// (A52).
  Future<History<MaterialEntry>> history({int atLeast = historyStep}) async {
    try {
      final (rows, hasOlder) = await latestDays(
        _client.from('v_mixture_entries_wide').select(),
        day: 'entry_date',
        atLeast: atLeast,
      );
      return History(
        rows.map(MaterialEntry.from).toList(growable: false),
        hasOlder: hasOlder,
      );
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }

  /// Every material entry from [from] on, for adding up.
  Future<List<MaterialEntry>> since(DateTime from) async {
    try {
      final rows = await everyRow(_client
          .from('v_mixture_entries_wide')
          .select()
          .gte('entry_date', Fmt.isoDate(from))
          .order('created_at', ascending: true)
          .order('id', ascending: true));
      return rows.map(MaterialEntry.from).toList(growable: false);
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }
}

class MixtureLine {
  const MixtureLine({required this.rawMaterialId, required this.quantity});

  final String rawMaterialId;
  final double quantity;
}

class MixtureResult {
  const MixtureResult({
    required this.id,
    required this.duplicate,
    required this.totalQuantity,
  });

  final String id;

  /// True when the reference had already been used — the batch was recorded by
  /// an earlier attempt, so this one changed nothing.
  final bool duplicate;
  final double totalQuantity;

  factory MixtureResult.from(Map<String, dynamic> row) => MixtureResult(
        id: row['id'] as String? ?? '',
        duplicate: row['duplicate'] as bool? ?? false,
        totalQuantity: switch (row['total_quantity']) {
          final num n => n.toDouble(),
          final String s => double.tryParse(s) ?? 0,
          _ => 0,
        },
      );
}

final mixtureRepositoryProvider = Provider<MixtureRepository>((ref) {
  ref.watch(signedInIdProvider);
  return MixtureRepository(ref.watch(supabaseClientProvider));
});

/// A material batch an operator can attribute production to (A37).
///
/// Read from `v_batch_yield`, which already knows what was charged and how many
/// runs have come off it. `runs` is what lets the screen say "this batch has
/// already produced once" rather than silently allowing a double-count the
/// operator did not intend.
class MixtureBatch {
  const MixtureBatch({
    required this.id,
    required this.entryDate,
    required this.machineId,
    required this.chargedKg,
    required this.runs,
    required this.createdAt,
    this.usedKg = 0,
    this.shiftName,
    this.operatorName,
  });

  final String id;
  final DateTime entryDate;
  final String machineId;
  final double chargedKg;
  final int runs;

  /// What earlier runs have already accounted for: pipe made and scrap thrown.
  final double usedKg;
  final DateTime createdAt;
  final String? shiftName;
  final String? operatorName;

  bool get hasProduction => runs > 0;

  /// What is left of the batch to make pipe from.
  double get leftKg => usedKg > chargedKg ? 0 : chargedKg - usedKg;

  static double _kg(Object? value) => switch (value) {
        final num n => n.toDouble(),
        final String s => double.tryParse(s) ?? 0,
        _ => 0,
      };

  factory MixtureBatch.from(Map<String, dynamic> row) => MixtureBatch(
        id: row['mixture_entry_id'] as String,
        entryDate: DateTime.tryParse(row['entry_date'] as String? ?? '') ??
            DateTime.now(),
        machineId: row['machine_id'] as String,
        chargedKg: _kg(row['charged_kg']),
        usedKg: _kg(row['produced_kg']) + _kg(row['wastage_kg']),
        runs: switch (row['runs']) {
          final num n => n.toInt(),
          final String s => int.tryParse(s) ?? 0,
          _ => 0,
        },
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? '') ??
            DateTime.now(),
        shiftName: row['shift_name'] as String?,
        operatorName: row['operator_name'] as String?,
      );
}

/// The batches offered on the production screen, for one machine.
final machineBatchesProvider =
    FutureProvider.family<List<MixtureBatch>, String>((ref, machineId) {
  return ref.watch(mixtureRepositoryProvider).recentBatches(machineId: machineId);
});

/// How much of one raw material.
typedef MaterialAmount = ({String name, double quantity, String? unit});

/// One material entry as an administrator reads it back (A52).
class MaterialEntry implements Cancellable {
  const MaterialEntry({
    required this.id,
    required this.entryDate,
    required this.materials,
    required this.totalKg,
    required this.runs,
    required this.createdAt,
    this.machineName,
    this.shiftName,
    this.operatorName,
    this.remarks,
    this.cancellation,
  });

  final String id;
  final DateTime entryDate;

  /// What went into the machine, most of it first.
  final List<MaterialAmount> materials;
  final double totalKg;

  /// Live production entries made from it, which have to be cancelled first.
  final int runs;
  final DateTime createdAt;
  final String? machineName;
  final String? shiftName;
  final String? operatorName;
  final String? remarks;

  @override
  final Cancellation? cancellation;

  /// "Raizin 40 kg · Chemical 5 kg".
  String get summary => materials.isEmpty
      ? 'Material'
      : [
          for (final m in materials)
            '${m.name} ${Fmt.qtyWithUnit(m.quantity, m.unit)}',
        ].join(' · ');

  String get where =>
      [machineName, shiftName, operatorName].nonNulls.join(' · ');

  factory MaterialEntry.from(Map<String, dynamic> row) {
    return MaterialEntry(
      id: row['id'] as String? ?? '',
      entryDate: DateTime.tryParse(row['entry_date'] as String? ?? '') ??
          DateTime.now(),
      materials: [
        for (final Object? line in row['materials'] as List<dynamic>? ?? const [])
          if (line is Map<String, dynamic>)
            (
              name: line['name'] as String? ?? '—',
              quantity: MixtureBatch._kg(line['quantity']),
              unit: line['unit'] as String?,
            ),
      ],
      totalKg: MixtureBatch._kg(row['total_quantity']),
      runs: MixtureBatch._kg(row['runs']).toInt(),
      createdAt: DateTime.tryParse(row['created_at'] as String? ?? '') ??
          DateTime.now(),
      machineName: row['machine_name'] as String?,
      shiftName: row['shift_name'] as String?,
      operatorName: row['operator_name'] as String?,
      remarks: row['remarks'] as String?,
      cancellation: Cancellation.from(row),
    );
  }
}

/// The size is read, not watched: see [ShowOlder].
final materialEntriesProvider = FutureProvider<History<MaterialEntry>>((ref) async {
  return ref
      .watch(mixtureRepositoryProvider)
      .history(atLeast: ref.read(historySizeProvider(EntryKind.material)));
});
