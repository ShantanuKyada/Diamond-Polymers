import 'package:supabase_flutter/supabase_flutter.dart';

import 'every_row.dart';

/// The newest rows [query] matches, newest day first and never part of a day
/// (A55), and whether there are older ones.
///
/// Stopping at a number of rows cuts through whatever happens to be there: a
/// day whose total was then too low, or a dispatch that lost products. This
/// takes at least [atLeast] rows and goes on to the end of the day it is in.
///
/// [day] is the date column and [id] one that no two rows share.
Future<(List<Map<String, dynamic>>, bool hasOlder)> latestDays(
  PostgrestFilterBuilder<PostgrestList> query, {
  required String day,
  required int atLeast,
  String id = 'id',
}) async {
  final newestFirst = query
      .order(day, ascending: false)
      .order('created_at', ascending: false)
      .order(id, ascending: false);

  final first = await newestFirst.limit(atLeast).count(CountOption.exact);
  if (first.data.length >= first.count) return (first.data, false);

  // The day the last row asked for falls on. Supabase may have answered with
  // fewer rows than were asked for, so that row is not always in hand.
  final Object? from;
  if (atLeast >= first.count) {
    from = null;
  } else if (first.data.length >= atLeast) {
    from = first.data.last[day];
  } else {
    from = (await newestFirst.range(atLeast - 1, atLeast - 1)).first[day];
  }

  final rows = [
    ...await everyRow((from == null ? query : query.gte(day, from))
        .order('created_at', ascending: true)
        .order(id, ascending: true)),
  ]..sort((a, b) {
      final byDay = (b[day] as String).compareTo(a[day] as String);
      return byDay != 0
          ? byDay
          : (b['created_at'] as String).compareTo(a['created_at'] as String);
    });
  return (rows, from != null && rows.length < first.count);
}
