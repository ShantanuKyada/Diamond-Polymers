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

/// Wastage (§24, §25).
///
/// The source matters more than the quantity. Material that never reached a
/// mixture is a genuine loss and comes off raw stock; scrap generated from
/// material already consumed does not, because that material has been counted
/// out once already. `record_wastage()` applies that rule; this layer only has
/// to make the operator's choice between the two unambiguous.
enum WastageSource {
  rawMaterialLoss('RAW_MATERIAL_LOSS', 'Material loss',
      'Spilled or spoiled before it reached a machine. Comes off raw stock.'),
  productionScrap('PRODUCTION_SCRAP', 'Production scrap',
      'Offcuts and purge from a run. Already counted out of raw stock.');

  const WastageSource(this.wire, this.label, this.description);

  final String wire;
  final String label;
  final String description;

  static WastageSource fromWire(String? value) =>
      values.firstWhere((s) => s.wire == value, orElse: () => productionScrap);
}

double _toDouble(Object? value) => switch (value) {
      final num n => n.toDouble(),
      final String s => double.tryParse(s) ?? 0,
      _ => 0,
    };

class WastageEntry implements Cancellable {
  const WastageEntry({
    required this.id,
    required this.entryDate,
    required this.materialName,
    required this.source,
    required this.quantity,
    required this.unit,
    required this.reusable,
    required this.createdAt,
    this.machineName,
    this.operatorName,
    this.shiftName,
    this.remarks,
    this.cancellation,
  });

  final String id;
  final DateTime entryDate;
  final String materialName;
  final WastageSource source;
  final double quantity;
  final String unit;
  final bool reusable;
  final DateTime createdAt;
  final String? machineName;
  final String? operatorName;
  final String? shiftName;
  final String? remarks;

  @override
  final Cancellation? cancellation;

  factory WastageEntry.from(Map<String, dynamic> row) => WastageEntry(
        id: row['id'] as String? ?? '',
        entryDate: DateTime.tryParse(row['entry_date'] as String? ?? '') ??
            DateTime.now(),
        materialName: row['raw_material_name'] as String? ?? '—',
        source: WastageSource.fromWire(row['source'] as String?),
        quantity: _toDouble(row['quantity']),
        unit: row['unit'] as String? ?? 'kg',
        reusable: row['reusable'] as bool? ?? false,
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? '') ??
            DateTime.now(),
        machineName: row['machine_name'] as String?,
        operatorName: row['operator_name'] as String?,
        shiftName: row['shift_name'] as String?,
        remarks: row['remarks'] as String?,
        cancellation: Cancellation.from(row),
      );
}

class WastageRepository {
  const WastageRepository(this._client);

  final SupabaseClient _client;

  Future<Map<String, dynamic>> record({
    required String rawMaterialId,
    required WastageSource source,
    required double quantity,
    required String clientRef,
    bool reusable = false,
    String? machineId,
    String? shiftId,
    DateTime? entryDate,
    String? remarks,
  }) async {
    try {
      return await _client.rpc<Map<String, dynamic>>(
        'record_wastage',
        params: {
          'p_raw_material_id': rawMaterialId,
          'p_source': source.wire,
          'p_quantity': quantity,
          'p_client_ref': clientRef,
          'p_reusable': reusable,
          'p_machine_id': machineId,
          'p_shift_id': shiftId,
          'p_entry_date': Fmt.isoDate(entryDate ?? DateTime.now()),
          'p_remarks': remarks,
        },
      );
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }

  /// The newest entries, in whole days (A55).
  Future<History<WastageEntry>> history({int atLeast = historyStep}) async {
    try {
      final (rows, hasOlder) = await latestDays(
        _client.from('v_wastage_entries').select(),
        day: 'entry_date',
        atLeast: atLeast,
      );
      return History(
        rows.map(WastageEntry.from).toList(growable: false),
        hasOlder: hasOlder,
      );
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }

  /// Every entry from [from] on, for adding up.
  Future<List<WastageEntry>> since(DateTime from) async {
    try {
      final rows = await everyRow(_client
          .from('v_wastage_entries')
          .select()
          .gte('entry_date', Fmt.isoDate(from))
          .order('created_at', ascending: true)
          .order('id', ascending: true));
      return rows.map(WastageEntry.from).toList(growable: false);
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }
}

final wastageRepositoryProvider = Provider<WastageRepository>((ref) {
  ref.watch(signedInIdProvider);
  return WastageRepository(ref.watch(supabaseClientProvider));
});

/// The size is read, not watched: see [ShowOlder].
final wastageEntriesProvider = FutureProvider<History<WastageEntry>>((ref) async {
  return ref
      .watch(wastageRepositoryProvider)
      .history(atLeast: ref.read(historySizeProvider(EntryKind.wastage)));
});
