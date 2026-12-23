import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A list of past entries, made of whole days, and whether there are older
/// ones behind it (A55).
class History<T> {
  const History(this.rows, {this.hasOlder = false});

  final List<T> rows;
  final bool hasOlder;
}

/// How many rows a history list opens with.
const historyStep = 100;

/// How many rows a history list has been asked for: twice as many each time
/// somebody asks for older ones.
///
/// Kept apart from the list, so the list is as long after an entry is cancelled
/// or the screen refreshed as it was before.
class HistorySize extends Notifier<int> {
  HistorySize(this.list);

  /// Which list, or which filter of it.
  final Object list;

  @override
  int build() => historyStep;

  void older() => state *= 2;
}

final historySizeProvider =
    NotifierProvider.family<HistorySize, int, Object>(HistorySize.new);
