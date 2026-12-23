import 'package:diamond_polymers/app.dart';
import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_repositories.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/theme/app_theme.dart';
import 'package:diamond_polymers/core/utils/attempt_key.dart';
import 'package:diamond_polymers/core/utils/clock.dart';
import 'package:diamond_polymers/core/utils/formatters.dart';
import 'package:diamond_polymers/features/dispatch/presentation/dispatch_screen.dart';
import 'package:diamond_polymers/features/inventory/presentation/inventory_screen.dart';
import 'package:diamond_polymers/features/masters/domain/masters.dart';
import 'package:diamond_polymers/features/masters/domain/setting_spec.dart';
import 'package:diamond_polymers/features/masters/presentation/products_screen.dart';
import 'package:diamond_polymers/features/mixture/data/mixture_repository.dart';
import 'package:diamond_polymers/features/mixture/presentation/mixture_entry_screen.dart';
import 'package:diamond_polymers/features/production/presentation/production_history_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a day on the floor does to the app (A51): a phone that is never
/// restarted, shared between two people, with material and production recorded
/// one after the other, and figures typed wrongly and corrected.
void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  void phone(WidgetTester tester, {double height = 2600}) {
    tester.view.physicalSize = Size(412, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> signIn(WidgetTester tester, String who) async {
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'), '$who@demo.local');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'), 'demo1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, DemoStore store, String who,
      {DateTime Function()? clock}) async {
    store.signedInProfileId = null;
    await tester.pumpWidget(demoScope(
        store: store, clock: clock, child: const DiamondPolymersApp()));
    await tester.pumpAndSettle();
    await signIn(tester, who);
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text(label)));
    await tester.pumpAndSettle();
  }

  Future<void> show(
    WidgetTester tester,
    DemoStore store,
    Widget screen,
  ) async {
    await tester.pumpWidget(demoScope(
      store: store,
      signedInProfileId: DemoStore.adminId,
      child: MaterialApp(theme: AppTheme.light(), home: screen),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> loadMaterial(WidgetTester tester, DemoStore store, double kg) {
    store.signedInProfileId = DemoStore.raviId;
    return tester.runAsync(() => DemoMixtureRepository(store).consume(
          machineId: DemoStore.machine1,
          shiftId: DemoStore.shiftMorning,
          lines: [MixtureLine(rawMaterialId: DemoStore.raizinId, quantity: kg)],
          clientRef: 'loaded-before',
        ));
  }

  DemoStore sample() => DemoStore(withSampleData: true);

  group('Numbers', () {
    test('are grouped the way they are read in India', () {
      expect(Fmt.count(99999), '99,999');
      expect(Fmt.count(1234567), '12,34,567');
      expect(Fmt.money(1250000, symbol: '₹'), contains('12,50,000'));
    });
  });

  group('A retry', () {
    test('keeps its reference only while the entry is the same (A48)', () {
      final key = AttemptKey();
      final first = key.forEntry(['m1', 5, null]);

      expect(key.forEntry(['m1', 5, null]), first);
      expect(key.forEntry(['m1', 6, null]), isNot(first));
    });

    test('and an identical entry after a saved one is a new entry', () {
      final key = AttemptKey();
      final first = key.forEntry(['m1', 5]);
      key.clear();
      expect(key.forEntry(['m1', 5]), isNot(first));
    });
  });

  group('A night shift', () {
    const night = Shift(
        id: 'n',
        name: 'Night',
        startTime: '18:00:00',
        endTime: '06:00:00',
        active: true);
    const morning = Shift(
        id: 'm',
        name: 'Morning',
        startTime: '06:00:00',
        endTime: '18:00:00',
        active: true);

    test('counts for the day it started, also when written down after', () {
      expect(night.workingDate(DateTime(2026, 3, 14, 20)), DateTime(2026, 3, 14));
      expect(night.workingDate(DateTime(2026, 3, 15, 2)), DateTime(2026, 3, 14));
      expect(night.workingDate(DateTime(2026, 3, 15, 6, 10)),
          DateTime(2026, 3, 14));
      expect(night.workingDate(DateTime(2026, 3, 15, 17, 50)),
          DateTime(2026, 3, 15));
      // Over the end of a month.
      expect(night.workingDate(DateTime(2026, 3, 1, 1)), DateTime(2026, 2, 28));
    });

    test('a day shift is never moved', () {
      expect(morning.workingDate(DateTime(2026, 3, 15, 5)), DateTime(2026, 3, 15));
      expect(
          morning.workingDate(DateTime(2026, 3, 15, 19)), DateTime(2026, 3, 15));
    });

    test('is the one chosen at 2 AM', () {
      expect(Shift.current(const [morning, night], DateTime(2026, 3, 15, 2)),
          same(night));
      expect(Shift.current(const [morning, night], DateTime(2026, 3, 15, 9)),
          same(morning));
    });

    testWidgets('material recorded at 2 AM is dated the evening before',
        (tester) async {
      phone(tester);
      final now = DateTime.now();
      final twoAm = DateTime(now.year, now.month, now.day, 2);
      final store = sample()..signedInProfileId = DemoStore.adminId;

      await tester.pumpWidget(demoScope(
        store: store,
        clock: () => twoAm,
        child: MaterialApp(
            theme: AppTheme.light(), home: const MixtureEntryScreen()),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('Yesterday'), findsWidgets);
    });
  });

  testWidgets('choosing Night at 2 AM dates the material the evening before',
      (tester) async {
    phone(tester);
    final now = DateTime.now();
    // Ravi is on Morning, so that is what the form starts with.
    await open(tester, sample(), 'ravi',
        clock: () => DateTime(now.year, now.month, now.day, 2));
    await tab(tester, 'Material');
    expect(find.text('Yesterday'), findsNothing);

    await tester.tap(find.textContaining('Morning · ').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Night · ').last);
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);
  });

  group('A phone left open', () {
    test('today moves when it is asked to, and not otherwise', () {
      var now = DateTime(2026, 3, 14, 23, 59);
      final container = ProviderContainer(
          overrides: [clockProvider.overrideWithValue(() => now)]);
      addTearDown(container.dispose);

      expect(container.read(todayProvider), DateTime(2026, 3, 14));
      now = DateTime(2026, 3, 15, 0, 1);
      container.read(todayProvider.notifier).refresh();
      expect(container.read(todayProvider), DateTime(2026, 3, 15));
    });

    testWidgets('shows new figures when it comes back to the front',
        (tester) async {
      phone(tester);
      var now = DateTime.now();
      final store = sample();
      await open(tester, store, 'admin', clock: () => now);
      await tab(tester, 'Inventory');

      final material = store.rawMaterials.first;
      final unit = material['unit'] as String;
      material['quantity'] = 4321.0;
      expect(find.text('4,321 $unit'), findsNothing);

      void go(AppLifecycleState state) =>
          tester.binding.handleAppLifecycleStateChanged(state);

      // Answering a call is not long enough to fetch everything again.
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.hidden);
      now = now.add(const Duration(seconds: 20));
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('4,321 $unit'), findsNothing);

      go(AppLifecycleState.inactive);
      go(AppLifecycleState.hidden);
      now = now.add(const Duration(minutes: 30));
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('4,321 $unit'), findsOneWidget);
    });

    testWidgets('and is on the new day the morning after', (tester) async {
      phone(tester);
      var now = DateTime(2026, 3, 14, 23, 59, 30);
      await open(tester, sample(), 'admin', clock: () => now);
      final container = ProviderScope.containerOf(
          tester.element(find.byType(DiamondPolymersApp)));
      expect(container.read(todayProvider), DateTime(2026, 3, 14));

      now = DateTime(2026, 3, 15, 0, 0, 5);
      await tester.pump(const Duration(seconds: 40));
      await tester.pumpAndSettle();
      expect(container.read(todayProvider), DateTime(2026, 3, 15));
    });
  });

  group('Production follows the material', () {
    testWidgets('it asks for the material before anything else',
        (tester) async {
      phone(tester);
      await open(tester, sample()..mixtures.clear(), 'ravi');
      await tab(tester, 'Production');

      expect(find.text('Record the material first.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Review'))
            .onPressed,
        isNull,
      );
    });

    testWidgets('a batch recorded in the next tab is there at once',
        (tester) async {
      phone(tester);
      final store = sample()..mixtures.clear();
      await open(tester, store, 'ravi');
      // Visited first, so it holds the answer from before the batch.
      await tab(tester, 'Production');
      expect(find.text('Record the material first.'), findsOneWidget);

      await tab(tester, 'Material');
      await tester.enterText(find.byType(TextField).first, '120');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Record batch'));
      await tester.pumpAndSettle();

      await tab(tester, 'Production');
      expect(find.text('Record the material first.'), findsNothing);
      expect(find.textContaining('120 kg'), findsWidgets);
    });

    testWidgets('more pipe than material is questioned before it is saved',
        (tester) async {
      phone(tester);
      final store = sample();
      await loadMaterial(tester, store, 100);
      final before = store.productionEntries.length;
      await open(tester, store, 'ravi');
      await tab(tester, 'Production');

      await tester.tap(find.widgetWithText(ChoiceChip, 'Type A'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Size 1'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bundles')), '99999');
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();

      expect(find.textContaining('the batch was only 100 kg'), findsOneWidget);
      expect(find.text('Save anyway'), findsOneWidget);

      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(store.productionEntries.length, before);

      // A believable figure is not questioned.
      await tester.enterText(find.byKey(const Key('bundles')), '3');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();
      expect(find.text('Save anyway'), findsNothing);
    });
  });

  group('A shared phone', () {
    testWidgets('the second person sees their own machine and figures',
        (tester) async {
      phone(tester);
      await open(tester, sample(), 'ravi');
      expect(find.text('Ravi Kumar'), findsWidgets);
      final ravisMachine = find.text('Machine 1');
      expect(ravisMachine, findsWidgets);

      await tab(tester, 'Profile');
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pumpAndSettle();

      await signIn(tester, 'suresh');
      expect(find.text('Suresh Patel'), findsWidgets);
      expect(find.text('Ravi Kumar'), findsNothing);
      expect(find.text('Machine 1'), findsNothing);
    });

    testWidgets('and an administrator can follow an operator, and back',
        (tester) async {
      phone(tester);
      await open(tester, sample(), 'ravi');
      for (final label in ['Material', 'Production', 'My entries', 'Profile']) {
        await tab(tester, label);
      }
      Future<void> signOut() async {
        await tester.tap(find.text('Sign out'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
        await tester.pumpAndSettle();
      }

      await signOut();
      await signIn(tester, 'admin');
      expect(find.text('Dashboard'), findsWidgets);
      for (final label in ['Inventory', 'Production', 'Dispatch', 'More']) {
        await tab(tester, label);
      }
      await signOut();
      await signIn(tester, 'suresh');
      expect(find.text('Suresh Patel'), findsWidgets);
      for (final label in ['Material', 'Production', 'My entries']) {
        await tab(tester, label);
        expect(find.textContaining('Ravi'), findsNothing);
      }
    });
  });

  group('Somebody who runs no machine', () {
    testWidgets('is not offered machine entries, nor called an operator',
        (tester) async {
      phone(tester);
      await open(tester, sample(), 'lakha');

      expect(find.text('Attendance'), findsOneWidget);
      expect(find.text('Material entry'), findsNothing);
      expect(find.text('Production entry'), findsNothing);
      expect(find.textContaining('No machine'), findsNothing);

      await tab(tester, 'Profile');
      expect(find.text('Labourer'), findsOneWidget);
      expect(find.text('Worker ID'), findsOneWidget);
    });
  });

  group('Stock can be corrected', () {
    testWidgets('finished goods too, without typing a minus sign',
        (tester) async {
      phone(tester);
      final store = sample();
      await show(tester, store, const InventoryScreen());
      await tester.tap(find.text('Finished goods'));
      await tester.pumpAndSettle();

      final product = store.productFor(
          DemoStore.typeA, '44444444-4444-4444-8444-000000000001')!;
      final before = product['quantity_bundles'] as int;

      await tester.tap(find.widgetWithText(TextButton, 'Adjust').first);
      await tester.pumpAndSettle();
      expect(find.text('In stock now: ${Fmt.count(before)} bundles'),
          findsOneWidget);

      // A reason is part of a correction.
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Quantity (bundles) *'), '2');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(product['quantity_bundles'], before);

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Reason *'), 'Counted again');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(product['quantity_bundles'], before - 2);
      expect(find.text('Stock adjusted'), findsOneWidget);
    });

    testWidgets('but not to less than nothing', (tester) async {
      phone(tester);
      await show(tester, sample(), const InventoryScreen());
      await tester.tap(find.widgetWithText(TextButton, 'Adjust').first);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Quantity (kg) *'), '9999999');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Reason *'), 'Typed wrongly');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Only '), findsOneWidget);
      expect(find.text('Stock adjusted'), findsNothing);
    });
  });

  group('The first tap', () {
    // The lists are slow here, as they are on a phone: each form used to read
    // them before they had arrived and say there was nothing to choose from.
    setUp(() => DemoStore.latency = const Duration(milliseconds: 300));

    Future<void> first(WidgetTester tester, Widget screen, Finder button) async {
      await tester.pumpWidget(demoScope(
        store: sample(),
        signedInProfileId: DemoStore.adminId,
        child: MaterialApp(theme: AppTheme.light(), home: screen),
      ));
      await tester.pump();
      await tester.tap(button);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }

    testWidgets('on Add product opens the form', (tester) async {
      phone(tester);
      await first(tester, const ProductsScreen(),
          find.byType(FloatingActionButton));
      expect(find.text('Add product'), findsOneWidget);
      expect(find.textContaining('first.'), findsNothing);
    });

    testWidgets('on the production filter lists the machines', (tester) async {
      phone(tester);
      await first(
          tester, const ProductionRecordsScreen(), find.byTooltip('Filter'));
      expect(find.widgetWithText(ChoiceChip, 'Machine 1'), findsOneWidget);
      expect(find.textContaining('Nothing configured'), findsNothing);
    });
  });

  group('Leaving a half-filled form', () {
    testWidgets('asks first, and an empty one just closes', (tester) async {
      phone(tester);
      await tester.pumpWidget(demoScope(
        store: sample(),
        signedInProfileId: DemoStore.adminId,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const NewDispatchScreen())),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('buyer')), 'Shree Traders');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Leave without saving?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Shree Traders'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    });
  });

  group('A low stock notification', () {
    testWidgets('opens the stock it is about', (tester) async {
      phone(tester);
      final store = sample();
      await open(tester, store, 'admin');
      final low = store.notifications.firstWhere((n) => n['type'] == 'STOCK_LOW');

      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(low['title'] as String).first);
      await tester.pumpAndSettle();

      expect(find.text('Inventory'), findsWidgets);
      expect(find.text('Raw material'), findsOneWidget);
      expect(low['is_read'], isTrue);
    });
  });

  test('no setting is shown as a raw code word', () {
    expect(SettingSpec.hidden, contains('reusable_wastage_mode'));
    expect(SettingSpec.forKey('entry_backdating_days').labelFor('30'),
        '30 days');
  });
}
