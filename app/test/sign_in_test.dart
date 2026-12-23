import 'package:diamond_polymers/app.dart';
import 'package:diamond_polymers/core/demo/demo_overrides.dart';
import 'package:diamond_polymers/core/demo/demo_repositories.dart';
import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/features/auth/domain/app_user.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A refused sign-in has to say why, in the app as it really runs (A54).
///
/// The router is what matters here. The first version announced "loading" while
/// it signed in, the router answered by swapping the form for the splash, and
/// the reason was handed to a screen that no longer existed: the person was
/// dropped back on an empty form with nothing said.
class _RefusingAuth extends DemoAuthRepository {
  _RefusingAuth(super.store, this.refusal);

  AppException? refusal;

  @override
  Future<AppUser?> restore() async => null;

  @override
  Future<AppUser> signIn({
    required String email,
    required String password,
  }) async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (refusal case final refusal?) throw refusal;
    return super.signIn(email: email, password: password);
  }
}

void main() {
  const reason = 'This login is not linked to a staff profile yet.';

  Future<_RefusingAuth> open(WidgetTester tester) async {
    late final _RefusingAuth auth;
    await tester.pumpWidget(demoScope(
      auth: (store) => auth = _RefusingAuth(
        store,
        const AppException(kind: AppErrorKind.authorization, message: reason),
      ),
      child: const DiamondPolymersApp(),
    ));
    await tester.pumpAndSettle();
    return auth;
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  Future<void> signIn(WidgetTester tester) async {
    await tester.enterText(field('Email'), 'admin@factory.test');
    await tester.enterText(field('Password'), 'secret123');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
  }

  testWidgets('a refused sign-in says why, and keeps what was typed',
      (tester) async {
    await open(tester);
    await signIn(tester);
    await tester.pumpAndSettle();

    expect(find.text(reason), findsOneWidget);
    expect(find.text('admin@factory.test'), findsOneWidget);
  });

  testWidgets('the form stays put while it is signing in', (tester) async {
    await open(tester);
    await signIn(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('admin@factory.test'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('trying again after a refusal gets in', (tester) async {
    final auth = await open(tester);
    await signIn(tester);
    await tester.pumpAndSettle();

    auth.refusal = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(field('Email'), findsNothing);
    expect(find.text('Dashboard'), findsWidgets);
  });
}
