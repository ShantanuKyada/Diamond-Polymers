import 'package:uuid/uuid.dart';

/// The reference one submission carries, so a retry is recognised as a retry.
///
/// The database refuses to record the same reference twice. That is what makes
/// it safe to press the button again after a connection drops: if the first
/// attempt did arrive and only the reply was lost, nothing is counted twice.
///
/// It only holds while the entry is the same entry. Somebody who gets an error,
/// corrects a figure and sends it again means something different by it, and
/// reusing the reference there would have the database answer "already
/// recorded" and drop the correction. So the reference belongs to the contents
/// (A48): the same contents keep it, changed contents get a new one.
class AttemptKey {
  String? _reference;
  String? _signature;

  /// The reference for an entry made of [parts] — every value that is sent.
  String forEntry(List<Object?> parts) {
    final signature = parts.join('|');
    if (_reference == null || _signature != signature) {
      _reference = const Uuid().v4();
      _signature = signature;
    }
    return _reference!;
  }

  /// Call once an entry is saved, so an identical one afterwards is a new one.
  void clear() {
    _reference = null;
    _signature = null;
  }
}
