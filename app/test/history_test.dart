import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:diamond_polymers/features/cancelling/domain/cancellation.dart';
import 'package:diamond_polymers/features/dispatch/data/dispatch_repository.dart';
import 'package:diamond_polymers/features/mixture/data/mixture_repository.dart';
import 'package:diamond_polymers/features/production/data/production_repository.dart';
import 'package:diamond_polymers/features/production/domain/production.dart';
import 'package:diamond_polymers/features/reports/data/report_data.dart';
import 'package:diamond_polymers/features/wastage/data/wastage_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A history list is made of whole days, and can go back to the first (A55).
///
/// Through the real client to a server that filters, orders, cuts and counts
/// the way Supabase does.
void main() {
  late HttpServer server;
  late SupabaseClient client;
  late List<Map<String, dynamic>> table;
  late int cap;
  late int requests;

  bool matches(Map<String, dynamic> row, String column, String test) {
    final dot = test.indexOf('.');
    if (dot < 0 || !row.containsKey(column)) return true;
    final value = '${row[column]}', wanted = test.substring(dot + 1);
    return switch (test.substring(0, dot)) {
      'eq' => value == wanted,
      'gte' => value.compareTo(wanted) >= 0,
      _ => true,
    };
  }

  setUp(() async {
    cap = 1000;
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final query = request.uri.queryParameters;
      final found = [
        for (final row in table)
          if (query.entries.every((q) => matches(row, q.key, q.value))) row,
      ];
      final order = [
        for (final part in query['order']!.split(',')) part.split('.'),
      ];
      found.sort((a, b) {
        for (final [column, direction, ...] in order) {
          final c = '${a[column]}'.compareTo('${b[column]}');
          if (c != 0) return direction == 'desc' ? -c : c;
        }
        return 0;
      });

      final offset = int.parse(query['offset'] ?? '0');
      final limit = min(cap, int.parse(query['limit'] ?? '$cap'));
      final end = min(found.length, offset + limit);
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..headers.set('content-range',
            '${end > offset ? '$offset-${end - 1}' : '*'}/${found.length}')
        ..write(jsonEncode(found.sublist(min(offset, end), end)));
      await request.response.close();
    });
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'key');
  });

  tearDown(() async {
    await client.dispose();
    await server.close(force: true);
  });

  String day(int ago) => DateTime.utc(2026, 12, 23 - ago)
      .toIso8601String()
      .substring(0, 10);

  /// [perDay] rows on each of [days] days, counting back from the 23rd.
  List<Map<String, dynamic>> entries(int days, int perDay) => [
        for (var d = 0; d < days; d++)
          for (var i = 0; i < perDay; i++)
            {
              'id': '${d * perDay + i}'.padLeft(5, '0'),
              'entry_date': day(d),
              'created_at': '${day(d)}T${'$i'.padLeft(2, '0')}:00:00+00:00',
              'machine_id': i.isEven ? 'm1' : 'm2',
              'bundle_quantity': 10,
              'quantity': 1,
              'total_quantity': 5,
            },
      ];

  Map<String, int> perDay(Iterable<DateTime> dates) {
    final counts = <String, int>{};
    for (final date in dates) {
      counts.update(date.toIso8601String().substring(0, 10), (n) => n + 1,
          ifAbsent: () => 1);
    }
    return counts;
  }

  test('a hundred rows in the middle of a day become the whole day', () async {
    table = entries(20, 13);
    final history = await ProductionRepository(client).history();

    // 100 is the 9th of 13 rows on the 8th day.
    expect(history.rows, hasLength(104));
    expect(perDay(history.rows.map((e) => e.entryDate)).values.toSet(), {13});
    expect(history.hasOlder, isTrue);
  });

  test('newest day first, and newest first within it', () async {
    table = entries(20, 13)..shuffle(Random(1));
    final rows = (await WastageRepository(client).history()).rows;
    for (var i = 1; i < rows.length; i++) {
      expect(rows[i - 1].createdAt.isAfter(rows[i].createdAt), isTrue);
    }
  });

  test('a list that fits says there is nothing older, in one request',
      () async {
    for (final days in [0, 5, 10]) {
      table = entries(days, 10);
      requests = 0;
      final history = await MixtureRepository(client).history();
      expect(history.rows, hasLength(days * 10));
      expect(history.hasOlder, isFalse);
      expect(requests, 1);
    }
  });

  test('asking for older reaches the first entry there is', () async {
    table = entries(200, 13);
    final repository = ProductionRepository(client);
    var atLeast = 100;
    var history = await repository.history();
    while (history.hasOlder) {
      final before = history.rows.length;
      history = await repository.history(atLeast: atLeast *= 2);
      expect(history.rows.length, greaterThan(before));
      expect(perDay(history.rows.map((e) => e.entryDate)).values.toSet(), {13});
    }
    expect(history.rows.map((e) => e.id).toSet(), hasLength(2600));
  });

  test('so it does where Supabase answers with fewer rows than were asked',
      () async {
    cap = 50;
    table = entries(20, 13);
    final repository = ProductionRepository(client);
    final some = await repository.history();
    expect(some.rows, hasLength(104));
    expect(some.hasOlder, isTrue);

    final all = await repository.history(atLeast: 400);
    expect(all.rows.map((e) => e.id).toSet(), hasLength(260));
    expect(all.hasOlder, isFalse);
  });

  test('a dispatch never loses a product', () async {
    // Threes: line 100 is the first of the 34th dispatch.
    table = [
      for (var i = 0; i < 300; i++)
        {
          'line_id': '$i'.padLeft(4, '0'),
          'dispatch_id': 'd${i ~/ 3}',
          'dispatch_date': day(i ~/ 12),
          'customer_name': 'ABC',
          'created_at':
              '${day(i ~/ 12)}T${'${23 - (i % 12) ~/ 3}'.padLeft(2, '0')}:00:00+00:00',
          'pipe_type_id': 't',
          'pipe_size_id': 'z',
          'bundle_quantity': 10,
          'bag_quantity': 0,
        },
    ];
    final history = await DispatchRepository(client).history();
    expect(history.rows, hasLength(36));
    expect(history.rows.map((d) => d.totalBundles).toSet(), {30});
    expect(history.hasOlder, isTrue);
  });

  test('a period covers the days it says, like Reports', () async {
    table = entries(40, 3);
    final today = DateTime(2026, 12, 23, 15, 30);
    for (final days in [1, 7, 30]) {
      final history = await ProductionRepository(client)
          .history(filter: ProductionFilter(days: days), today: today);
      final shown = perDay(history.rows.map((e) => e.entryDate));
      expect(shown, hasLength(days));
      expect(shown.keys.last, day(days - 1));
    }
  });

  test('a filter counts only what it matches', () async {
    table = entries(30, 10);
    final history = await ProductionRepository(client)
        .history(filter: const ProductionFilter(machineId: 'm1'));
    expect(history.rows.map((e) => e.machineId).toSet(), {'m1'});
    expect(history.rows, hasLength(100));
    expect(history.hasOlder, isTrue);
  });

  test('raw material used adds up every entry of the period', () async {
    cap = 50;
    table = [
      for (final row in entries(10, 30))
        {
          ...row,
          'materials': [
            {'name': 'Raizin', 'quantity': 40.5, 'unit': 'kg'},
            // Postgres sends some numerics as text.
            {'name': 'Ink', 'quantity': '0.5', 'unit': 'litre'},
          ],
          if (row['id'] == '00000') 'cancelled_at': '2026-12-23T10:00:00Z',
        },
    ];
    final week =
        await MixtureRepository(client).since(DateTime(2026, 12, 17));
    expect(week, hasLength(210));

    final report = ReportData(
      production: const [],
      material: week.live.toList(),
      dispatches: const [],
      wastage: const [],
    );
    expect(report.materialUsed, [
      (name: 'Raizin', quantity: 209 * 40.5, unit: 'kg'),
      (name: 'Ink', quantity: 209 * 0.5, unit: 'litre'),
    ]);
  });

  test('an operator\'s week is all of it', () async {
    table = [
      for (final row in entries(7, 40)) {...row, 'operator_id': 'me'},
      for (final row in entries(7, 40))
        {...row, 'id': 'x${row['id']}', 'operator_id': 'other'},
    ];
    final mine = await ProductionRepository(client)
        .since(DateTime(2026, 12, 17), operatorId: 'me');
    expect(mine, hasLength(280));
  });
}
