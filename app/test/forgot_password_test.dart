import 'package:diamond_polymers/app.dart';
import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_repositories.dart';
import 'package:diamond_polymers/core/demo/demo_store.dart';
import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/features/auth/domain/app_user.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A forgotten password, in the app as it runs (A56).
class _Auth extends DemoAuthRepository {
  _Auth(super.store);

  final calls = <String>[];
  AppException? codeRefusal;
  AppException? passwordRefusal;

  @override
  Future<AppUser?> restore() async => null;

  @override
  Future<void> sendResetCode(String email) async => calls.add('send $email');

  @override
  Future<void> acceptResetCode({
    required String email,
    required String code,
  }) async {
    calls.add('code $code');
    if (codeRefusal case final refusal?) throw refusal;
    await super.acceptResetCode(email: email, code: code);
  }

  @override
  Future<AppUser> setNewPassword(String password) async {
    calls.add('password $password');
    if (passwordRefusal case final refusal?) throw refusal;
    return super.setNewPassword(password);
  }

  @override
  Future<void> signOut() async => calls.add('sign out');
}

void main() {
  setUp(() => DemoStore.latency = Duration.zero);
  tearDown(() => DemoStore.latency = const Duration(milliseconds: 320));

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  Future<_Auth> open(WidgetTester tester, {String email = ''}) async {
    late final _Auth auth;
    await tester.pumpWidget(demoScope(
      auth: (store) => auth = _Auth(store),
      child: const DiamondPolymersApp(),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(field('Email'), email);
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    return auth;
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String code, String password) async {
    await tester.enterText(field('Code from the email'), code);
    await tester.enterText(field('New password'), password);
    await press(tester, 'Save and sign in');
  }

  testWidgets('email, code, new password, and in', (tester) async {
    final auth = await open(tester, email: 'admin@factory.test');
    expect(find.text('admin@factory.test'), findsOneWidget,
        reason: 'typed once is enough');

    await press(tester, 'Send code');
    expect(find.textContaining('admin@factory.test'), findsOneWidget);

    await fill(tester, '123456', 'new-secret');
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Forgot password'), findsNothing);
    expect(auth.calls,
        ['send admin@factory.test', 'code 123456', 'password new-secret']);
  });

  testWidgets('nothing is sent without an email, or saved without both',
      (tester) async {
    final auth = await open(tester);
    await press(tester, 'Send code');
    expect(find.text('Enter the email you sign in with'), findsOneWidget);
    expect(auth.calls, isEmpty);

    await tester.enterText(field('Email'), 'admin@factory.test');
    await press(tester, 'Send code');
    await fill(tester, '123', 'abc');
    expect(find.text('Enter the code from the email'), findsOneWidget);
    expect(find.text('Use at least 6 characters'), findsOneWidget);
    expect(auth.calls, hasLength(1));
  });

  testWidgets('a wrong code can be corrected', (tester) async {
    final auth = await open(tester, email: 'admin@factory.test');
    await press(tester, 'Send code');
    auth.codeRefusal = const AppException(
        kind: AppErrorKind.validation, message: 'That code is wrong.');
    await fill(tester, '111111', 'new-secret');
    expect(find.text('That code is wrong.'), findsOneWidget);

    auth.codeRefusal = null;
    await fill(tester, '123456', 'new-secret');
    expect(find.text('Dashboard'), findsWidgets);
  });

  testWidgets('a refused password does not use the code a second time',
      (tester) async {
    final auth = await open(tester, email: 'admin@factory.test');
    await press(tester, 'Send code');
    auth.passwordRefusal = const AppException(
        kind: AppErrorKind.validation, message: 'Too short.');
    await fill(tester, '123456', 'secret');
    expect(find.text('Too short.'), findsOneWidget);

    auth.passwordRefusal = null;
    await fill(tester, '123456', 'longer-secret');
    expect(find.text('Dashboard'), findsWidgets);
    expect(auth.calls.where((c) => c.startsWith('code')), hasLength(1));
    expect(auth.calls, isNot(contains('sign out')));
  });

  testWidgets('leaving after the code signs that session out again',
      (tester) async {
    final auth = await open(tester, email: 'admin@factory.test');
    await press(tester, 'Send code');
    auth.passwordRefusal = const AppException(
        kind: AppErrorKind.validation, message: 'Too short.');
    await fill(tester, '123456', 'secret');
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(auth.calls.last, 'sign out');
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
  });

  testWidgets('a new code can be asked for after a minute', (tester) async {
    final auth = await open(tester, email: 'admin@factory.test');
    await press(tester, 'Send code');
    expect(find.text('Send a new code'), findsNothing);
    for (var i = 0; i < 61; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await press(tester, 'Send a new code');
    expect(auth.calls, hasLength(2));
  });
}
