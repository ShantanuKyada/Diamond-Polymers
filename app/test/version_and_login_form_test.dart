import 'package:diamond_polymers/app.dart';
import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/theme/app_theme.dart';
import 'package:diamond_polymers/features/masters/presentation/employees_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  group('The version (A59)', () {
    // Not a GitHub build, so it says "dev".
    final mark = find.text('dev');

    testWidgets('is on every screen, whatever is open over it', (tester) async {
      await tester.pumpWidget(demoScope(child: const DiamondPolymersApp()));
      await tester.pumpAndSettle();
      expect(mark, findsOneWidget, reason: 'sign-in');

      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      expect(mark, findsOneWidget, reason: 'a screen on top');
      await tester.pageBack();
      await tester.pumpAndSettle();

      final form = find.byType(TextFormField);
      await tester.enterText(form.first, 'admin@factory.test');
      await tester.enterText(form.last, 'secret');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      for (final tab in ['Dashboard', 'Inventory', 'Production', 'Dispatch', 'More']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(mark, findsOneWidget, reason: tab);
      }
    });

    testWidgets('is small, clear of the status bar, and never in the way',
        (tester) async {
      var taps = 0;
      tester.view.padding = FakeViewPadding(top: 40 * tester.view.devicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => VersionMark(child: child!),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Title'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.refresh),
                  onPressed: () => taps++,
                ),
              ],
            ),
          ),
      ));
      await tester.pumpAndSettle();

      final box = tester.getRect(mark);
      expect(box.top, greaterThanOrEqualTo(40));
      expect(box.height, lessThan(12), reason: 'whatever the text size');
      expect(box.overlaps(tester.getRect(find.byIcon(Icons.refresh))), isFalse);
      expect(box.overlaps(tester.getRect(find.text('Title'))), isFalse);

      await tester.tapAt(box.center);
      expect(taps, 1, reason: 'what is under it still gets the touch');
    });
  });

  group('Creating a login (A57)', () {
    Future<DemoStore> open(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(412, 4000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = DemoStore(withSampleData: true);
      await tester.pumpWidget(demoScope(
        store: store,
        signedInProfileId: DemoStore.adminId,
        child:
            MaterialApp(theme: AppTheme.light(), home: const EmployeesScreen()),
      ));
      await tester.pumpAndSettle();
      return store;
    }

    Future<void> menuOf(WidgetTester tester, String name) async {
      await tester.tap(find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(ListTile)),
        matching: find.byType(PopupMenuButton<String>),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('asks for an email and a password, and then they can sign in',
        (tester) async {
      final store = await open(tester);
      final person = store.staff.firstWhere(
          (p) => p['auth_user_id'] == null && p['active'] == true);
      final before = find.text('No login').evaluate().length;

      await menuOf(tester, person['name'] as String);
      await tester.tap(find.text('Create a login'));
      await tester.pumpAndSettle();

      final save = find.widgetWithText(FilledButton, 'Create login');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Enter the email they will sign in with'), findsOneWidget);
      expect(find.text('Use at least 6 characters'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, 'a@factory.local');
      await tester.enterText(find.byType(TextFormField).last, 'secret1');
      expect(find.text('secret1'), findsOneWidget, reason: 'in plain sight');
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('${person['name']} can sign in now'), findsOneWidget);
      expect(find.text('No login').evaluate(), hasLength(before - 1));
    });

    testWidgets('is not offered to somebody who has one, or is off the roll',
        (tester) async {
      final store = await open(tester);
      final someone = store.staff.firstWhere(
          (p) => p['auth_user_id'] != null && p['role'] == 'OPERATOR');
      await menuOf(tester, someone['name'] as String);
      expect(find.text('Create a login'), findsNothing);
      expect(find.text('Attach an existing login'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      final other = store.staff.firstWhere((p) => p['auth_user_id'] == null);
      other['active'] = false;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(demoScope(
        store: store,
        signedInProfileId: DemoStore.adminId,
        child:
            MaterialApp(theme: AppTheme.light(), home: const EmployeesScreen()),
      ));
      await tester.pumpAndSettle();
      await menuOf(tester, other['name'] as String);
      expect(find.text('Create a login'), findsNothing);
    });
  });
}
