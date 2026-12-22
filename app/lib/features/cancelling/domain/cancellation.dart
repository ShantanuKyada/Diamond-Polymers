/// A saved entry that an administrator has cancelled (A52).
///
/// The entry is kept and marked rather than removed: its stock has been put
/// back and no total counts it, but the list still says what was recorded, who
/// cancelled it and why.
class Cancellation {
  const Cancellation({required this.at, required this.reason, this.by});

  final DateTime at;
  final String reason;

  /// Empty for an operator, who may not read an administrator's profile.
  final String? by;

  /// Null for a live entry, and for a database that has not had the update.
  static Cancellation? from(Map<String, dynamic> row) {
    final at = DateTime.tryParse(row['cancelled_at'] as String? ?? '');
    if (at == null) return null;
    return Cancellation(
      at: at,
      reason: row['cancel_reason'] as String? ?? '',
      by: row['cancelled_by_name'] as String?,
    );
  }
}

/// The four things the floor records, as `cancel_entry()` names them.
enum EntryKind {
  material('MATERIAL'),
  production('PRODUCTION'),
  dispatch('DISPATCH'),
  wastage('WASTAGE');

  const EntryKind(this.wire);

  final String wire;
}

abstract interface class Cancellable {
  Cancellation? get cancellation;
}

extension CancellableEntry on Cancellable {
  bool get isCancelled => cancellation != null;
}

/// What a total may add up.
extension LiveEntries<T extends Cancellable> on Iterable<T> {
  Iterable<T> get live => where((entry) => !entry.isCancelled);
}
