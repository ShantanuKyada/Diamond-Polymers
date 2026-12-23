import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/theme/app_theme.dart';
import 'package:diamond_polymers/core/utils/formatters.dart';
import 'package:diamond_polymers/features/dispatch/presentation/dispatch_screen.dart';
import 'package:diamond_polymers/features/production/presentation/production_history_screens.dart';
import 'package:diamond_polymers/features/wastage/presentation/wastage_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Older entries can be reached on every history screen (A55).
void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  final now = DateTime(2026, 12, 23, 15);
  String day(int ago) => Fmt.isoDate(DateTime(now.year, now.month, now.day - ago));

  /// 40 days of 6 entries in one of the store's lists, and nothing else in it.
  DemoStore filled(List<Map<String, dynamic>> Function(DemoStore) list) {
    final store = DemoStore(withSampleData: true)
      ..signedInProfileId = DemoStore.adminId;
    final rows = list(store);
    final example = rows.first;
    rows
      ..clear()
      ..addAll([
        for (var d = 0; d < 40; d++)
          for (var i = 0; i < 6; i++)
            {
              ...example,
              for (final key in ['id', 'dispatch_id', 'line_id'])
                if (example.containsKey(key)) key: '$key-$d-$i',
              for (final key in ['entry_date', 'dispatch_date'])
                if (example.containsKey(key)) key: day(d),
              for (final (key, value) in [
                ('bundle_quantity', 10),
                ('bag_quantity', 0),
                ('customer_name', 'Buyer $d-$i'),
                ('raw_material_name', 'Material $d-$i'),
              ])
                if (example.containsKey(key)) key: value,
              'created_at': '${day(d)}T0$i:00:00',
            },
      ]);
    return store;
  }

  Future<void> open(WidgetTester tester, Widget screen, DemoStore store) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(demoScope(
      store: store,
      clock: () => now,
      child: MaterialApp(theme: AppTheme.light(), home: screen),
    ));
    await tester.pumpAndSettle();
  }

  final list = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down);

  Future<void> bottom(WidgetTester tester) async {
    for (var i = 0; i < 60; i++) {
      final position = tester.state<ScrollableState>(list.first).position;
      if (position.pixels >= position.maxScrollExtent) return;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
  }

  Future<void> showOlder(WidgetTester tester) async {
    await bottom(tester);
    await tester.tap(find.text('Show older'));
    await tester.pumpAndSettle();
    await bottom(tester);
  }

  /// Opens at whole days, reaches the first one, and then has no button.
  Future<void> reachesTheFirst(WidgetTester tester, Finder oldest) async {
    await bottom(tester);
    expect(oldest, findsNothing);
    await showOlder(tester);
    expect(oldest, findsNothing);
    await showOlder(tester);
    expect(oldest, findsWidgets);
    expect(find.text('Show older'), findsNothing);
  }

  testWidgets('production: whole days, back to the first', (tester) async {
    await open(tester, const ProductionRecordsScreen(),
        filled((store) => store.productionEntries));
    await bottom(tester);
    // 100 entries end in the middle of the 17th day.
    final last = DateTime(now.year, now.month, now.day - 16);
    expect(find.textContaining(Fmt.relativeDay(last)), findsOneWidget);
    expect(find.text('60 bundles'), findsWidgets);
    expect(find.text('40 bundles'), findsNothing);

    await reachesTheFirst(
        tester,
        find.textContaining(
            Fmt.relativeDay(DateTime(now.year, now.month, now.day - 39))));
  });

  testWidgets('dispatch', (tester) async {
    await open(tester, const DispatchScreen(),
        filled((store) => store.dispatchRows));
    await reachesTheFirst(tester, find.text('Buyer 39-0'));
  });

  testWidgets('wastage', (tester) async {
    await open(
        tester, const WastageScreen(), filled((store) => store.wastageRows));
    await reachesTheFirst(tester, find.text('Material 39-0'));
  });

  testWidgets('asking for older keeps the place, and cancelling keeps the list',
      (tester) async {
    await open(tester, const DispatchScreen(),
        filled((store) => store.dispatchRows));
    await bottom(tester);
    final position = tester.state<ScrollableState>(list.first).position;
    final before = position.pixels;
    await tester.tap(find.text('Show older'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: 'the list does not go blank');
    await tester.pumpAndSettle();
    expect(position.pixels, before);

    // One that only the longer list has.
    final card = find.text('Buyer 20-3');
    await tester.scrollUntilVisible(card, 400, scrollable: list.first);
    final more = find.descendant(
      of: find.ancestor(of: card, matching: find.byType(Card)).first,
      matching: find.byTooltip('More'),
    );
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel dispatch').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Entered twice');
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel dispatch'));
    await tester.pumpAndSettle();
    expect(find.text('Buyer 20-3'), findsOneWidget);
    expect(find.textContaining('Entered twice'), findsOneWidget);
  });

  testWidgets('the filter: seven days are seven days, and stay chosen',
      (tester) async {
    await open(tester, const ProductionRecordsScreen(),
        filled((store) => store.productionEntries));
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last 7 days'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    await bottom(tester);

    String heading(int ago) =>
        Fmt.relativeDay(DateTime(now.year, now.month, now.day - ago));
    expect(find.textContaining(heading(6)), findsOneWidget);
    expect(find.textContaining(heading(7)), findsNothing);
    expect(find.text('Show older'), findsNothing);

    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    final chip = tester.widget<ChoiceChip>(find.ancestor(
        of: find.text('Last 7 days'), matching: find.byType(ChoiceChip)));
    expect(chip.selected, isTrue);
  });
}
