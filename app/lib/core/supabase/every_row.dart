import 'package:supabase_flutter/supabase_flutter.dart';

/// Every row [query] matches, however many there are.
///
/// Supabase answers with at most a thousand rows a request (a setting of the
/// project) and does not say that it left the rest out. That is fine for a list
/// and wrong for a sum, so this asks how many there are and goes on until it
/// has them all.
///
/// Give [query] an order that no two rows share and that puts new rows last,
/// or a row recorded meanwhile could be counted twice.
Future<List<Map<String, dynamic>>> everyRow(
  PostgrestTransformBuilder<PostgrestList> query, {
  int pageSize = 1000,
}) async {
  final rows = <Map<String, dynamic>>[];
  while (true) {
    final page = await query
        .range(rows.length, rows.length + pageSize - 1)
        .count(CountOption.exact);
    rows.addAll(page.data);
    if (page.data.isEmpty || rows.length >= page.count) return rows;
  }
}
