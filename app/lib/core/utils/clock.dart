import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the app reads the time from, so a test can stand at 2 AM on a night
/// shift without waiting for one.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Today's date, with no time on it.
///
/// A phone in a factory is left open for days. Reading `DateTime.now()` once
/// into a provider froze every screen on the day the app was started, so this
/// is a value that moves: [TodayNotifier.refresh] is called at midnight and
/// whenever the app comes back to the front.
class TodayNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => _dateOnly(ref.watch(clockProvider)());

  void refresh() {
    final now = _dateOnly(ref.read(clockProvider)());
    if (now != state) state = now;
  }

  static DateTime _dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);
}

final todayProvider =
    NotifierProvider<TodayNotifier, DateTime>(TodayNotifier.new);
