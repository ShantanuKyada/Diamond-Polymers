/// Production read models (§18, §20).
library;

import '../../cancelling/domain/cancellation.dart';

double _toDouble(Object? value) => switch (value) {
      final num n => n.toDouble(),
      final String s => double.tryParse(s) ?? 0,
      _ => 0,
    };

int _toInt(Object? value) => switch (value) {
      final num n => n.toInt(),
      final String s => int.tryParse(s) ?? 0,
      _ => 0,
    };

/// One row of `v_production_entries`.
class ProductionEntry implements Cancellable {
  const ProductionEntry({
    required this.id,
    required this.entryDate,
    required this.machineId,
    required this.machineName,
    required this.operatorId,
    required this.operatorName,
    required this.shiftName,
    required this.pipeTypeId,
    required this.pipeTypeName,
    required this.pipeSizeId,
    required this.pipeSizeName,
    required this.bundleQuantity,
    required this.wastageQuantity,
    required this.createdAt,
    this.remarks,
    this.bagQuantity = 0,
    this.wastageUsed = false,
    this.wastageUsedKg,
    this.cancellation,
  });

  final String id;
  final DateTime entryDate;
  final String machineId;
  final String machineName;
  final String operatorId;
  final String operatorName;
  final String shiftName;
  final String pipeTypeId;
  final String pipeTypeName;
  final String pipeSizeId;
  final String pipeSizeName;
  final int bundleQuantity;
  final double wastageQuantity;
  final DateTime createdAt;
  final String? remarks;
  final int bagQuantity;

  /// Whether recycled material went into this run, and how much (A28).
  final bool wastageUsed;
  final double? wastageUsedKg;

  @override
  final Cancellation? cancellation;

  String get product => '$pipeTypeName · $pipeSizeName';

  factory ProductionEntry.from(Map<String, dynamic> row) => ProductionEntry(
        id: row['id'] as String? ?? '',
        entryDate:
            DateTime.tryParse(row['entry_date'] as String? ?? '') ?? DateTime.now(),
        machineId: row['machine_id'] as String? ?? '',
        machineName: row['machine_name'] as String? ?? '—',
        operatorId: row['operator_id'] as String? ?? '',
        operatorName: row['operator_name'] as String? ?? '—',
        shiftName: row['shift_name'] as String? ?? '—',
        pipeTypeId: row['pipe_type_id'] as String? ?? '',
        pipeTypeName: row['pipe_type_name'] as String? ?? '—',
        pipeSizeId: row['pipe_size_id'] as String? ?? '',
        pipeSizeName: row['pipe_size_name'] as String? ?? '—',
        bundleQuantity: _toInt(row['bundle_quantity']),
        wastageQuantity: _toDouble(row['wastage_quantity']),
        createdAt:
            DateTime.tryParse(row['created_at'] as String? ?? '') ?? DateTime.now(),
        remarks: row['remarks'] as String?,
        bagQuantity: _toInt(row['bag_quantity']),
        wastageUsed: row['wastage_used'] as bool? ?? false,
        wastageUsedKg: row['wastage_used_kg'] == null
            ? null
            : _toDouble(row['wastage_used_kg']),
        cancellation: Cancellation.from(row),
      );
}

/// What `record_production()` returns.
class ProductionResult {
  const ProductionResult({
    required this.id,
    required this.duplicate,
    required this.bundleQuantity,
    required this.resultingStock,
    this.bagQuantity = 0,
    this.resultingBags = 0,
  });

  final String id;

  /// True when this reference had already been used, so the entry was recorded
  /// by an earlier attempt and this one changed nothing (§47).
  final bool duplicate;
  final int bundleQuantity;
  final int resultingStock;
  final int bagQuantity;
  final int resultingBags;

  factory ProductionResult.from(Map<String, dynamic> row) => ProductionResult(
        id: row['id'] as String? ?? '',
        duplicate: row['duplicate'] as bool? ?? false,
        bundleQuantity: _toInt(row['bundle_quantity']),
        resultingStock: _toInt(row['resulting_stock']),
        bagQuantity: _toInt(row['bag_quantity']),
        resultingBags: _toInt(row['resulting_bags']),
      );
}

/// Filters for the admin production list (§50). Value equality matters: it is
/// the cache key for the query provider.
class ProductionFilter {
  const ProductionFilter({
    this.days,
    this.machineId,
    this.operatorId,
    this.pipeTypeId,
  });

  /// How many days, today included: 1 is today, 7 is today and the six before
  /// it, as in Reports. A number rather than a date, because these phones are
  /// left open and "last 7 days" chosen yesterday has to mean it today.
  final int? days;
  final String? machineId;
  final String? operatorId;
  final String? pipeTypeId;

  bool get isEmpty =>
      days == null &&
      machineId == null &&
      operatorId == null &&
      pipeTypeId == null;

  int get activeCount => [
        days,
        machineId,
        operatorId,
        pipeTypeId,
      ].where((v) => v != null).length;

  /// The first day it covers, or null for any time.
  DateTime? since(DateTime today) => days == null
      ? null
      : DateTime(today.year, today.month, today.day - (days! - 1));

  ProductionFilter copyWith({
    int? days,
    String? machineId,
    String? operatorId,
    String? pipeTypeId,
    bool clearDays = false,
    bool clearMachine = false,
    bool clearOperator = false,
    bool clearType = false,
  }) {
    return ProductionFilter(
      days: clearDays ? null : (days ?? this.days),
      machineId: clearMachine ? null : (machineId ?? this.machineId),
      operatorId: clearOperator ? null : (operatorId ?? this.operatorId),
      pipeTypeId: clearType ? null : (pipeTypeId ?? this.pipeTypeId),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProductionFilter &&
      other.days == days &&
      other.machineId == machineId &&
      other.operatorId == operatorId &&
      other.pipeTypeId == pipeTypeId;

  @override
  int get hashCode => Object.hash(days, machineId, operatorId, pipeTypeId);
}
