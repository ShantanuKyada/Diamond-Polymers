import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/features/dispatch/data/dispatch_repository.dart';
import 'package:diamond_polymers/features/production/data/production_repository.dart';
import 'package:diamond_polymers/features/wastage/data/wastage_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Reports have to add up every entry of a period, and a Supabase project
/// answers with at most a thousand rows at a time without saying so (A53).
///
/// These go through the real client to a server that behaves the same way.
void main() {
  late HttpServer server;
  late SupabaseClient client;
  late List<Uri> asked;
  late int rows;
  late int cap;
  late Map<String, dynamic> Function(int i) row;

  setUp(() async {
    asked = [];
    cap = 1000;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final query = request.uri.queryParameters;
      asked.add(request.uri);
      final offset = int.parse(query['offset'] ?? '0');
      final limit = min(cap, int.parse(query['limit'] ?? '$cap'));
      final end = min(rows, offset + limit);

      final counts =
          (request.headers.value('prefer') ?? '').contains('count=exact');
      request.response
        ..statusCode = cap == 0 ? 500 : 200
        ..headers.contentType = ContentType.json
        ..headers.set('content-range',
            '${end > offset ? '$offset-${end - 1}' : '*'}/${counts ? rows : '*'}')
        ..write(cap == 0
            ? '{"message":"no","code":"XX000"}'
            : jsonEncode([for (var i = offset; i < end; i++) row(i)]));
      await request.response.close();
    });
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'key');
  });

  tearDown(() async {
    await client.dispose();
    await server.close(force: true);
  });

  Map<String, dynamic> production(int i) => {
        'id': 'p$i',
        'entry_date': '2026-12-01',
        'machine_id': 'm',
        'operator_id': 'o',
        'shift_id': 's',
        'pipe_type_id': 't',
        'pipe_size_id': 'z',
        'bundle_quantity': 2,
        'bag_quantity': 1,
        'wastage_quantity': 0.5,
        'created_at': '2026-12-01T08:00:00Z',
      };

  test('production: every page, from the day asked, new rows last', () async {
    rows = 2300;
    row = production;
    final entries =
        await ProductionRepository(client).since(DateTime(2026, 11, 24));

    expect(entries.map((e) => e.id).toSet(), hasLength(2300));
    expect(entries.fold<int>(0, (sum, e) => sum + e.bundleQuantity), 4600);
    expect(asked, hasLength(3));
    for (final uri in asked) {
      expect(uri.path, endsWith('/v_production_entries'));
      expect(uri.queryParameters['entry_date'], 'gte.2026-11-24');
      expect(uri.queryParameters['order'],
          matches(RegExp(r'^created_at\.asc.*,id\.asc')));
    }
  });

  test('a project that allows fewer rows still gives them all', () async {
    rows = 450;
    cap = 100;
    row = production;
    final entries =
        await ProductionRepository(client).since(DateTime(2026, 11, 24));
    expect(entries.map((e) => e.id).toSet(), hasLength(450));
  });

  test('nothing, and exactly one page, take one request', () async {
    row = production;
    for (rows in [0, 1000]) {
      asked.clear();
      final entries =
          await ProductionRepository(client).since(DateTime(2026, 11, 24));
      expect(entries, hasLength(rows));
      expect(asked, hasLength(1));
    }
  });

  test('a dispatch cut by the end of a page is put together again', () async {
    rows = 1500;
    // Lines in threes: 1,000 falls in the middle of one.
    row = (i) => {
          'dispatch_id': 'd${i ~/ 3}',
          'dispatch_date': '2026-12-01',
          'customer_name': 'ABC',
          'created_at': '2026-12-01T08:00:00Z',
          'line_id': 'l$i',
          'pipe_type_id': 't',
          'pipe_size_id': 'z',
          'bundle_quantity': 1,
          'bag_quantity': 0,
        };
    final dispatches =
        await DispatchRepository(client).since(DateTime(2026, 11, 24));

    expect(dispatches, hasLength(500));
    expect(dispatches.every((d) => d.lines.length == 3), isTrue);
    expect(asked.first.queryParameters['dispatch_date'], 'gte.2026-11-24');
    expect(asked.first.queryParameters['order'], contains('line_id.asc'));
  });

  test('wastage too', () async {
    rows = 1001;
    row = (i) => {
          'id': 'w$i',
          'entry_date': '2026-12-01',
          'raw_material_id': 'r',
          'raw_material_name': 'Raizin',
          'source': 'RAW_MATERIAL_LOSS',
          'quantity': 1,
          'unit': 'kg',
          'reusable': false,
          'created_at': '2026-12-01T08:00:00Z',
        };
    final entries =
        await WastageRepository(client).since(DateTime(2026, 11, 24));
    expect(entries, hasLength(1001));
    expect(asked.first.queryParameters['entry_date'], 'gte.2026-11-24');
  });

  test('a page that fails is an error, not a smaller total', () async {
    rows = 10;
    cap = 0;
    row = production;
    await expectLater(
      ProductionRepository(client).since(DateTime(2026, 11, 24)),
      throwsA(isA<AppException>()),
    );
  });
}
