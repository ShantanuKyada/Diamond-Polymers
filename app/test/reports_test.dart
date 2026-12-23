import 'dart:io';

import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/session/refresh_all.dart';
import 'package:diamond_polymers/core/theme/app_theme.dart';
import 'package:diamond_polymers/core/utils/formatters.dart';
import 'package:diamond_polymers/core/widgets/panels.dart';
import 'package:diamond_polymers/features/dispatch/presentation/dispatch_screen.dart';
import 'package:diamond_polymers/features/masters/domain/masters.dart';
import 'package:diamond_polymers/features/reports/presentation/reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reports count every entry of the period, bags as well as bundles (A53).
void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  DateTime daysAgo(int n) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day - n);
  }

  Future<void> show(WidgetTester tester, DemoStore store,
      {String? period, double width = 412, double textScale = 1}) async {
    tester.view.physicalSize = Size(width, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(demoScope(
      store: store,
      signedInProfileId: DemoStore.adminId,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const ReportsScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    if (period != null) {
      await tester.tap(find.text(period));
      await tester.pumpAndSettle();
    }
  }

  String tile(WidgetTester tester, String label) => tester
      .widget<StatTile>(find.byWidgetPredicate(
          (w) => w is StatTile && w.label == label))
      .value;

  /// What a breakdown says beside [name].
  String beside(WidgetTester tester, String name) => tester
      .widgetList<Text>(find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
        matching: find.byType(Text),
      ))
      .last
      .data!;

  /// [count] of each kind of entry, five a day back from today.
  DemoStore busy(int count) {
    final store = DemoStore(withSampleData: true);
    final entry = {...store.productionEntries.first};
    final line = {...store.dispatchRows.first};
    final waste = {...store.wastageRows.first};
    store.productionEntries.clear();
    store.dispatchRows.clear();
    store.wastageRows.clear();

    for (var i = 0; i < count; i++) {
      final day = Fmt.isoDate(daysAgo(i ~/ 5));
      store.productionEntries.add({
        ...entry,
        'id': 'p$i',
        'entry_date': day,
        'bundle_quantity': 10,
        'bag_quantity': 1,
      });
      store.dispatchRows.add({
        ...line,
        'dispatch_id': 'd$i',
        'line_id': 'l$i',
        'dispatch_date': day,
        'bundle_quantity': 2,
        'bag_quantity': 0,
      });
      store.wastageRows
          .add({...waste, 'id': 'w$i', 'entry_date': day, 'quantity': 1.0});
    }
    return store;
  }

  testWidgets('a busy month is added up whole', (tester) async {
    await show(tester, busy(250), period: '30 days');

    // 30 days of five a day, out of the fifty on record.
    expect(tile(tester, 'Bundles produced'), '1,500');
    expect(tile(tester, 'Bags produced'), '150');
    expect(tile(tester, 'Bundles dispatched'), '300');
    expect(tile(tester, 'Collected for reuse'), '150');
    expect(beside(tester, 'Machine 1'), '1,500 bundles · 150 bags');
  });

  testWidgets('and a week or a day is only that', (tester) async {
    await show(tester, busy(250));
    expect(tile(tester, 'Bundles produced'), '350');
    expect(tile(tester, 'Bundles dispatched'), '70');

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(tile(tester, 'Bundles produced'), '50');
    expect(tile(tester, 'Collected for reuse'), '5');
  });

  testWidgets('bags count wherever bundles do', (tester) async {
    await show(tester, DemoStore(withSampleData: true), period: '30 days');

    expect(beside(tester, 'Machine 3'), '12 bags');
    expect(beside(tester, 'Imran Shaikh'), '12 bags');
    expect(beside(tester, 'Patel Agro Supply'), '8 bags');
    expect(beside(tester, 'Machine 1'), '236 bundles · 28 bags');
    expect(find.text('0 bundles'), findsNothing);
  });

  testWidgets('raw material used, by material, for the period (A58)',
      (tester) async {
    final store = DemoStore(withSampleData: true)..mixtures.clear();
    void used(int ago, Map<String, double> materials, {bool cancelled = false}) =>
        store.mixtures.add({
          'mixture_entry_id': 'm${store.mixtures.length}',
          'entry_date': Fmt.isoDate(daysAgo(ago)),
          'created_at': daysAgo(ago).toIso8601String(),
          'materials': [
            for (final MapEntry(:key, :value) in materials.entries)
              {'name': key, 'quantity': value, 'unit': 'kg'},
          ],
          if (cancelled) 'cancelled_at': daysAgo(ago).toIso8601String(),
        });
    used(0, {'Chemical': 5, 'Raizin': 40});
    used(6, {'Raizin': 60.5});
    used(7, {'Color': 9});
    used(1, {'Raizin': 1000}, cancelled: true);

    String amount(String name) => tester
        .widget<DataRow2>(find
            .byWidgetPredicate((w) => w is DataRow2 && w.label == name)
            .first)
        .value;

    await show(tester, store);
    expect(find.text('Raw material used'), findsOneWidget);
    expect(amount('Raizin'), '100.5 kg');
    expect(amount('Chemical'), '5 kg');
    expect(find.text('9 kg'), findsNothing);

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(find.text('9 kg'), findsOneWidget);

    store.mixtures.clear();
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('No raw material used in this period.'), findsOneWidget);
  });

  testWidgets('a vehicle counts once, however many it carries for (A58)',
      (tester) async {
    final store = DemoStore(withSampleData: true);
    final line = {...store.dispatchRows.first};
    store.dispatchRows.clear();
    for (final (i, (buyer, vehicle, ago)) in const [
      ('ABC', 'GJ01AB1234', 0),
      ('Shree', 'gj 01-ab 1234', 0),
      ('Patel', 'MH12AB4471', 0),
      ('Krishna', 'GJ01AB1234', 3),
      ('Collected', null, 0),
    ].indexed) {
      store.dispatchRows.add({
        ...line,
        'dispatch_id': 'd$i',
        'line_id': 'l$i',
        'dispatch_date': Fmt.isoDate(daysAgo(ago)),
        'created_at': daysAgo(ago).toIso8601String(),
        'customer_name': buyer,
        'vehicle_number': vehicle,
      });
    }
    await show(tester, store);
    expect(tile(tester, 'Vehicles'), '2');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(demoScope(
      store: store,
      signedInProfileId: DemoStore.adminId,
      child: MaterialApp(theme: AppTheme.light(), home: const DispatchScreen()),
    ));
    await tester.pumpAndSettle();
    expect(tile(tester, 'Vehicles'), '2');
  });

  testWidgets('closing stock counts bags too', (tester) async {
    final store = DemoStore(withSampleData: true);
    for (final product in store.products) {
      product['quantity_bundles'] = 1;
      product['quantity_bags'] = 0;
    }
    store.products.first
      ..['quantity_bundles'] = 0
      ..['quantity_bags'] = 7;
    await show(tester, store);

    expect(tile(tester, 'Bundles in stock'), '${store.products.length - 1}');
    expect(tile(tester, 'Bags in stock'), '7');
    expect(find.text('7 bags'), findsOneWidget);
  });

  test('a bag ranks by its share of a bundle', () {
    PipeProduct product({int? perBag}) => PipeProduct.from({
          'pipe_product_id': 'p',
          'pipe_type_id': 't',
          'pipe_size_id': 's',
          'bundle_weight_kg': 20,
          'pipes_per_bundle': 100,
          'pipes_per_bag': perBag,
        });

    expect(product(perBag: 25).inBundles(bundles: 2, bags: 4), 3);
    expect(product().inBundles(bundles: 2, bags: 4), 2);
  });

  testWidgets('left open, it follows what is recorded', (tester) async {
    final store = DemoStore(withSampleData: true);
    late WidgetRef ref;
    tester.view.physicalSize = const Size(412, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(demoScope(
      store: store,
      signedInProfileId: DemoStore.adminId,
      child: Consumer(builder: (context, r, _) {
        ref = r;
        return MaterialApp(theme: AppTheme.light(), home: const ReportsScreen());
      }),
    ));
    await tester.pumpAndSettle();
    final before = tile(tester, 'Bundles produced');

    store.productionEntries.first['cancelled_at'] =
        DateTime.now().toIso8601String();
    refreshAfterCancel(ref);
    await tester.pumpAndSettle();
    expect(tile(tester, 'Bundles produced'), isNot(before));
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await tester.runAsync(() async {
      final fonts = '${Platform.environment['FLUTTER_ROOT']}'
          '/bin/cache/artifacts/material_fonts';
      final loader = FontLoader('Roboto');
      for (final weight in ['Regular', 'Medium', 'Bold']) {
        final bytes = File('$fonts/Roboto-$weight.ttf').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    });
    await show(tester, busy(250), period: '30 days', width: 320, textScale: 1.6);
    expect(tester.takeException(), isNull);
    expect(find.text('1,500 bundles · 150 bags'), findsWidgets);
  });
}
