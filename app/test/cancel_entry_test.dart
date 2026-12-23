import 'dart:io';

import 'package:diamond_polymers/app.dart';
import 'package:diamond_polymers/core/demo/demo_operations.dart';
import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_repositories.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/core/theme/app_theme.dart';
import 'package:diamond_polymers/core/utils/formatters.dart';
import 'package:diamond_polymers/features/cancelling/domain/cancellation.dart';
import 'package:diamond_polymers/features/dispatch/presentation/dispatch_screen.dart';
import 'package:diamond_polymers/features/mixture/data/mixture_repository.dart';
import 'package:diamond_polymers/features/production/presentation/production_history_screens.dart';
import 'package:diamond_polymers/features/reports/presentation/reports_screen.dart';
import 'package:diamond_polymers/features/wastage/data/wastage_repository.dart';
import 'package:diamond_polymers/features/wastage/presentation/wastage_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cancelling a saved entry (A52): it stays in the list, marked, its stock goes
/// back, and no total counts it any more.
void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  DemoStore sample({String who = DemoStore.adminId}) =>
      DemoStore(withSampleData: true)..signedInProfileId = who;

  Map<String, dynamic> product(DemoStore store, Map<String, dynamic> row) =>
      store.productFor(
          row['pipe_type_id'] as String, row['pipe_size_id'] as String)!;

  num kg(DemoStore store, String id) =>
      store.materialById(id)!['quantity'] as num;

  Future<AppException> refusal(Future<void> Function() body) async {
    try {
      await body();
    } on AppException catch (error) {
      return error;
    }
    fail('it was allowed');
  }

  /// A batch on machine 1, and one run of [bundles] from it.
  Future<(String, String)> batchAndRun(DemoStore store,
      {int bundles = 5, bool run = true}) async {
    final batch = await DemoMixtureRepository(store).consume(
      machineId: DemoStore.machine1,
      shiftId: DemoStore.shiftMorning,
      lines: const [
        MixtureLine(rawMaterialId: DemoStore.raizinId, quantity: 40),
        MixtureLine(rawMaterialId: DemoStore.chemicalId, quantity: 5),
      ],
      clientRef: 'batch-$bundles',
    );
    if (!run) return (batch.id, '');
    final first = store.productionEntries.first;
    final made = await DemoProductionRepository(store).record(
      machineId: DemoStore.machine1,
      shiftId: DemoStore.shiftMorning,
      pipeTypeId: first['pipe_type_id'] as String,
      pipeSizeId: first['pipe_size_id'] as String,
      bundleQuantity: bundles,
      clientRef: 'run-$bundles',
      mixtureEntryId: batch.id,
    );
    return (batch.id, made.id);
  }

  group('The rules', () {
    test('only an administrator, and only with a reason', () async {
      final store = sample();
      final id = store.productionEntries.first['id'] as String;
      final cancels = DemoCancelRepository(store);

      expect((await refusal(
              () => cancels.cancel(EntryKind.production, id, '  '))).message,
          'Give a reason for cancelling.');

      store.signedInProfileId = DemoStore.raviId;
      expect((await refusal(
              () => cancels.cancel(EntryKind.production, id, 'Mine'))).kind,
          AppErrorKind.authorization);
      expect(store.productionEntries.first['cancelled_at'], isNull);
    });

    test('material waits for the production made from it', () async {
      final store = sample();
      final cancels = DemoCancelRepository(store);
      final before = (kg(store, DemoStore.raizinId), kg(store, DemoStore.chemicalId));
      final (batch, run) = await batchAndRun(store);

      final error = await refusal(
          () => cancels.cancel(EntryKind.material, batch, 'Wrong machine'));
      expect(error.kind, AppErrorKind.conflict);
      expect(error.message, contains('Cancel that production entry first'));

      await cancels.cancel(EntryKind.production, run, 'Wrong machine');
      await cancels.cancel(EntryKind.material, batch, 'Wrong machine');
      expect((kg(store, DemoStore.raizinId), kg(store, DemoStore.chemicalId)),
          before);

      // And it is no longer offered to production.
      final offered = await DemoMixtureRepository(store)
          .recentBatches(machineId: DemoStore.machine1);
      expect(offered.map((b) => b.id), isNot(contains(batch)));
    });

    test('production from a cancelled batch is refused', () async {
      final store = sample();
      final (batch, _) = await batchAndRun(store, run: false);
      await DemoCancelRepository(store)
          .cancel(EntryKind.material, batch, 'Recorded twice');

      final first = store.productionEntries.first;
      final error = await refusal(() => DemoProductionRepository(store).record(
            machineId: DemoStore.machine1,
            shiftId: DemoStore.shiftMorning,
            pipeTypeId: first['pipe_type_id'] as String,
            pipeSizeId: first['pipe_size_id'] as String,
            bundleQuantity: 1,
            clientRef: 'late',
            mixtureEntryId: batch,
          ));
      expect(error.message, contains('was cancelled'));
    });

    test('production whose goods have left is refused, whole', () async {
      final store = sample();
      final entry = store.productionEntries.first;
      final goods = product(store, entry);
      goods['quantity_bundles'] = (entry['bundle_quantity'] as int) - 1;

      final error = await refusal(() => DemoCancelRepository(store)
          .cancel(EntryKind.production, entry['id'] as String, 'Typo'));
      expect(error.message, contains('still in stock'));
      expect(entry['cancelled_at'], isNull);
      expect(goods['quantity_bundles'], (entry['bundle_quantity'] as int) - 1);
    });

    test('a dispatch goes back line by line, and only once', () async {
      final store = sample();
      final rows = store.dispatchRows
          .where((r) => r['customer_name'] == 'Shree Traders')
          .toList();
      final before = [
        for (final r in rows) product(store, r)['quantity_bundles'] as int,
      ];
      final id = rows.first['dispatch_id'] as String;
      final cancels = DemoCancelRepository(store);
      await cancels.cancel(EntryKind.dispatch, id, 'Lorry came back');
      await cancels.cancel(EntryKind.dispatch, id, 'Lorry came back');

      expect(rows, hasLength(2));
      for (final (i, r) in rows.indexed) {
        expect(product(store, r)['quantity_bundles'],
            before[i] + (r['bundle_quantity'] as int));
      }
    });

    test('wastage gives back what it took and takes back what it gave',
        () async {
      final store = sample();
      final cancels = DemoCancelRepository(store);
      final wastage = DemoWastageRepository(store);

      Future<void> roundTrip(WastageSource source, bool reusable) async {
        final before =
            (kg(store, DemoStore.raizinId), kg(store, DemoStore.regrindId));
        await wastage.record(
          rawMaterialId: DemoStore.raizinId,
          source: source,
          quantity: 7,
          reusable: reusable,
          clientRef: '$source$reusable',
        );
        expect((kg(store, DemoStore.raizinId), kg(store, DemoStore.regrindId)),
            isNot(before));
        await cancels.cancel(EntryKind.wastage,
            store.wastageRows.first['id'] as String, 'Recorded twice');
        expect((kg(store, DemoStore.raizinId), kg(store, DemoStore.regrindId)),
            before);
      }

      await roundTrip(WastageSource.rawMaterialLoss, false);
      await roundTrip(WastageSource.productionScrap, true);
    });

    test('the dashboards forget it', () async {
      final store = sample();
      final dashboards = DemoDashboardRepository(store);
      final today = DateTime.now();
      final before = await dashboards.loadAdmin(today);

      final entry = store.productionEntries.first;
      await DemoCancelRepository(store)
          .cancel(EntryKind.production, entry['id'] as String, 'Typo');
      final after = await dashboards.loadAdmin(today);
      expect(after.bundlesToday,
          before.bundlesToday - (entry['bundle_quantity'] as int));

      await DemoCancelRepository(store).cancel(EntryKind.dispatch,
          store.dispatchRows.first['dispatch_id'] as String, 'Typo');
      expect((await dashboards.loadAdmin(today)).dispatchBundlesToday, 0);

      expect(before.reusableCollectedToday, 12.5);
      await DemoCancelRepository(store).cancel(EntryKind.wastage,
          store.wastageRows.first['id'] as String, 'Typo');
      expect((await dashboards.loadAdmin(today)).reusableCollectedToday, 0);
    });
  });

  test('a database without the update says so', () {
    const missing = {'cancelled_at': null};
    expect(Cancellation.from(missing), isNull);
    expect(Cancellation.from(const {}), isNull);
  });

  group('On screen', () {
    void phone(WidgetTester tester, {double width = 412, double height = 4000}) {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    Future<void> show(WidgetTester tester, DemoStore store, Widget screen,
        {double textScale = 1}) async {
      await tester.pumpWidget(demoScope(
        store: store,
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: screen,
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> openMenu(WidgetTester tester,
        {String item = 'Cancel entry'}) async {
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    Future<void> confirm(WidgetTester tester, String reason,
        {String button = 'Cancel entry'}) async {
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Reason *'), reason);
      await tester.tap(find.widgetWithText(FilledButton, button));
      await tester.pumpAndSettle();
    }

    testWidgets('production: asked, explained, done, and out of the total',
        (tester) async {
      phone(tester);
      final store = sample();
      await show(tester, store, const ProductionRecordsScreen());

      // Newest first: 12 bags on machine 3, tonight.
      final entry = store.productionEntries
          .firstWhere((e) => e['bag_quantity'] == 12);
      final goods = product(store, entry);
      goods['quantity_bags'] = 30;

      await openMenu(tester);
      expect(find.text('Cancel this entry?'), findsOneWidget);
      expect(find.textContaining('12 bags will come out of stock.'),
          findsOneWidget);

      // Backing out leaves it alone.
      await tester.tap(find.text('Keep entry'));
      await tester.pumpAndSettle();
      expect(entry['cancelled_at'], isNull);

      // A reason is not optional.
      await openMenu(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel entry'));
      await tester.pumpAndSettle();
      expect(entry['cancelled_at'], isNull);

      await confirm(tester, 'Typed for the wrong machine');
      expect(find.text('Entry cancelled'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Typed for the wrong machine'), findsOneWidget);
      expect(goods['quantity_bags'], 18);
      expect(entry['cancelled_at'], isNotNull);
    });

    testWidgets('a refusal stays on the sheet, with the reason typed',
        (tester) async {
      phone(tester);
      final store = sample();
      final entry = store.productionEntries
          .firstWhere((e) => e['bag_quantity'] == 12);
      product(store, entry)['quantity_bags'] = 3;
      await show(tester, store, const ProductionRecordsScreen());

      await openMenu(tester);
      await confirm(tester, 'Typo');
      expect(find.textContaining('Only 3 of these 12 bags are still in stock'),
          findsOneWidget);
      expect(find.text('Typo'), findsOneWidget);
      expect(find.text('Cancelled'), findsNothing);
    });

    testWidgets('material has a list of its own', (tester) async {
      phone(tester);
      final store = sample()..mixtures.clear();
      await tester.runAsync(() => batchAndRun(store));
      await tester.runAsync(() => batchAndRun(store, bundles: 6, run: false));
      await show(tester, store, const ProductionRecordsScreen());
      await tester.tap(find.text('Material'));
      await tester.pumpAndSettle();

      expect(find.text('Raizin 40 kg · Chemical 5 kg'), findsNWidgets(2));
      expect(find.text('90 kg'), findsOneWidget);

      // The older one has production from it, so there is nothing to fill in.
      await tester.tap(find.byTooltip('More').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel entry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cancel that production'), findsOneWidget);
      expect(find.text('Cancel this entry?'), findsNothing);

      await openMenu(tester);
      expect(find.text('45 kg goes back into stock.'), findsOneWidget);
      await confirm(tester, 'Recorded twice');
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('90 kg'), findsNothing);
    });

    testWidgets('a cancelled dispatch has no challan and leaves the day',
        (tester) async {
      phone(tester);
      final store = sample();
      await show(tester, store, const DispatchScreen());
      final challans = find.text('Challan').evaluate().length;

      await openMenu(tester, item: 'Cancel dispatch');
      expect(find.text('Cancel this dispatch?'), findsOneWidget);
      expect(find.textContaining('will go back into stock.'), findsOneWidget);
      await confirm(tester, 'Lorry came back', button: 'Cancel dispatch');

      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Challan'), findsNWidgets(challans - 1));
    });

    testWidgets('wastage says what will move', (tester) async {
      phone(tester);
      final store = sample();
      await show(tester, store, const WastageScreen());

      await openMenu(tester);
      expect(find.textContaining('comes off what was collected for reuse'),
          findsOneWidget);
      await confirm(tester, 'Weighed again');
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Weighed again'), findsOneWidget);
    });

    testWidgets('an operator reads it and cannot do it', (tester) async {
      phone(tester);
      final store = sample();
      final mine = store.productionEntries.first;
      await tester.runAsync(() => DemoCancelRepository(store).cancel(
          EntryKind.production, mine['id'] as String, 'Counted twice'));

      store.signedInProfileId = null;
      await tester.pumpWidget(
          demoScope(store: store, child: const DiamondPolymersApp()));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'), 'ravi@demo.local');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'), 'demo1234');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(NavigationBar), matching: find.text('My entries')));
      await tester.pumpAndSettle();

      expect(find.byType(MyEntriesScreen), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Counted twice'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);

      // The week's figure on top leaves it out.
      final week = store.productionEntries.where((e) =>
          e['operator_id'] == DemoStore.raviId &&
          e['cancelled_at'] == null &&
          DateTime.parse(e['entry_date'] as String).isAfter(
              DateTime.now().subtract(const Duration(days: 7))));
      final total =
          week.fold<int>(0, (sum, e) => sum + (e['bundle_quantity'] as int));
      expect(find.text(Fmt.count(total)), findsOneWidget);
    });

    testWidgets('reports leave it out', (tester) async {
      phone(tester, height: 9000);
      final store = sample();
      await tester.runAsync(() async {
        final cancels = DemoCancelRepository(store);
        for (final row in [...store.dispatchRows]) {
          await cancels.cancel(
              EntryKind.dispatch, row['dispatch_id'] as String, 'Test');
        }
        for (final row in store.productionEntries) {
          product(store, row)
            ..['quantity_bundles'] = 9999
            ..['quantity_bags'] = 9999;
          await cancels.cancel(
              EntryKind.production, row['id'] as String, 'Test');
        }
      });
      await show(tester, store, const ReportsScreen());
      expect(find.textContaining('ABC Industries'), findsNothing);
      expect(find.textContaining('Shree Traders'), findsNothing);
      expect(find.text('Machine 1'), findsNothing);
    });

    // With the real font: the test font draws every letter as a full square,
    // which no phone does.
    Future<void> realFont() async {
      final fonts = '${Platform.environment['FLUTTER_ROOT']}'
          '/bin/cache/artifacts/material_fonts';
      final loader = FontLoader('Roboto');
      for (final weight in ['Regular', 'Medium', 'Bold']) {
        final bytes = File('$fonts/Roboto-$weight.ttf').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }

    for (final (name, screen) in <(String, Widget)>[
      ('production', const ProductionRecordsScreen()),
      ('dispatch', const DispatchScreen()),
      ('wastage', const WastageScreen()),
    ]) {
      testWidgets('$name fits a small phone with large text', (tester) async {
        phone(tester, width: 320, height: 6000);
        await tester.runAsync(realFont);
        final store = sample();
        const long = 'Entered against the wrong machine during the shift '
            'change and noticed the next morning';
        await tester.runAsync(() async {
          final cancels = DemoCancelRepository(store);
          await cancels.cancel(EntryKind.production,
              store.productionEntries[1]['id'] as String, long);
          await cancels.cancel(EntryKind.dispatch,
              store.dispatchRows[1]['dispatch_id'] as String, long);
          await cancels.cancel(
              EntryKind.wastage, store.wastageRows[1]['id'] as String, long);
        });
        await show(tester, store, screen, textScale: 1.6);
        expect(tester.takeException(), isNull);
        expect(find.text(long), findsOneWidget);

        await openMenu(tester,
            item: name == 'dispatch' ? 'Cancel dispatch' : 'Cancel entry');
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Keep '), findsOneWidget);
      });
    }
  });
}
