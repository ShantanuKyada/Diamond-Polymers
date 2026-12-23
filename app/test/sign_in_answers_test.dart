import 'dart:convert';
import 'dart:io';

import 'package:diamond_polymers/core/config/app_config.dart';
import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/features/auth/data/auth_repository.dart';
import 'package:diamond_polymers/features/auth/domain/app_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Each thing that can stop a sign-in has a different cure, so each says which
/// it is (A54).
///
/// The real repository and the real client; only the server is a stand-in. In
/// a file of its own because a screen test blocks the network.
void main() {
  late HttpServer server;
  late SupabaseClient client;
  late (int, String) tokenAnswer;
  late (int, String) profileAnswer;
  late (int, String) recoverAnswer;
  late (int, String) verifyAnswer;
  late (int, String) passwordAnswer;
  late List<(String, Object?)> asked;

  const user = '{"id":"u1","aud":"authenticated","role":"authenticated",'
      '"email":"a@b.c","app_metadata":{},"user_metadata":{},'
      '"created_at":"2026-12-01T00:00:00Z"}';
  final expires =
      DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
          1000;
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final token = '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${part({'sub': 'u1', 'exp': expires, 'role': 'authenticated'})}.c2ln';
  final accepted = (
    200,
    '{"access_token":"$token","token_type":"bearer","expires_in":3600,'
        '"refresh_token":"r","user":$user}',
  );
  Map<String, dynamic> profile({bool active = true}) => {
        'id': 'p1',
        'auth_user_id': 'u1',
        'name': 'Factory Admin',
        'employee_code': 'EMP-001',
        'role': 'ADMIN',
        'active': active,
        'phone': null,
      };

  setUp(() async {
    tokenAnswer = accepted;
    profileAnswer = (200, jsonEncode([profile()]));
    recoverAnswer = (200, '{}');
    verifyAnswer = accepted;
    passwordAnswer = (200, user);
    asked = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      final sent = await utf8.decoder.bind(request).join();
      asked.add((
        '${request.method} ${path.split('/').last}',
        sent.isEmpty ? null : jsonDecode(sent),
      ));
      final (status, body) = switch (path.split('/').last) {
        'token' => tokenAnswer,
        'profiles' => profileAnswer,
        'recover' => recoverAnswer,
        'verify' => verifyAnswer,
        'user' => passwordAnswer,
        _ => (200, '{}'),
      };
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(body);
      await request.response.close();
    });
    client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'key',
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );
  });

  tearDown(() async {
    await client.dispose();
    await server.close(force: true);
  });

  Future<AppUser> attempt() =>
      AuthRepository(client).signIn(email: 'a@b.c', password: 'secret');

  Future<void> refused(String text) => expectLater(
        attempt(),
        throwsA(isA<AppException>()
            .having((e) => e.message, 'message', contains(text))),
      );

  test('a linked, active person gets in', () async {
    expect((await attempt()).isAdmin, isTrue);
  });

  test('wrong password', () async {
    tokenAnswer = (
      400,
      '{"code":400,"error_code":"invalid_credentials",'
          '"msg":"Invalid login credentials"}'
    );
    await refused('Incorrect email or password.');
  });

  test('a login nobody linked to a staff profile, and it is signed out again',
      () async {
    profileAnswer = (200, '[]');
    await refused('not linked to a staff profile');
    expect(client.auth.currentSession, isNull);
  });

  test('somebody taken off the roll', () async {
    profileAnswer = (200, jsonEncode([profile(active: false)]));
    await refused('has been deactivated');
  });

  test('a profile that cannot be read is not called a failed save', () async {
    profileAnswer = (400, '{"code":"PGRST301","message":"no"}');
    await refused('Your staff profile could not be read');
  });

  test('an app built with the wrong key', () async {
    // Word for word what a live project answers.
    tokenAnswer = (
      401,
      '{"message":"Invalid API key","hint":"Double check your Supabase '
          '`anon` or `service_role` API key."}'
    );
    await refused('wrong Supabase key');
  });

  test('an app built with the wrong address', () async {
    for (final answer in [
      (404, '{"code":"PGRST125","message":"Invalid path"}'),
      (404, '<html>Not found</html>'),
      (405, ''),
      (200, '<html>Welcome</html>'),
    ]) {
      tokenAnswer = answer;
      await refused('wrong Supabase address');
    }
  });

  test('too many tries, and a server in trouble', () async {
    tokenAnswer = (
      429,
      '{"error_code":"over_request_rate_limit","msg":"Request rate limit '
          'reached"}'
    );
    await refused('Too many tries');
    tokenAnswer = (503, '{"message":"upstream"}');
    await refused('The server is not answering');
  });

  test('any other refusal carries its code, so it can be looked up', () async {
    tokenAnswer = (
      422,
      '{"error_code":"email_provider_disabled","msg":"Email logins are '
          'disabled"}'
    );
    await refused('(email_provider_disabled)');
  });

  test('no internet', () async {
    await server.close(force: true);
    await refused('No connection');
  });

  group('a forgotten password (A56)', () {
    Future<AppUser> reset({String password = 'new-secret'}) async {
      final auth = AuthRepository(client);
      await auth.sendResetCode(' a@b.c ');
      await auth.acceptResetCode(email: 'a@b.c', code: '123456');
      return auth.setNewPassword(password);
    }

    Future<void> refusedReset(String text) => expectLater(
          reset(),
          throwsA(isA<AppException>()
              .having((e) => e.message, 'message', contains(text))),
        );

    Map<String, dynamic> body(String call) =>
        asked.firstWhere((a) => a.$1 == call).$2! as Map<String, dynamic>;

    test('code, new password, and in', () async {
      expect((await reset()).name, 'Factory Admin');
      expect(body('POST recover')['email'], 'a@b.c');
      expect(body('POST verify'), containsPair('type', 'recovery'));
      expect(body('POST verify'), containsPair('token', '123456'));
      expect(body('PUT user'), containsPair('password', 'new-secret'));
      expect(client.auth.currentSession, isNotNull);
    });

    test('a wrong or old code', () async {
      verifyAnswer = (
        403,
        '{"error_code":"otp_expired","msg":"Token has expired or is invalid"}'
      );
      await refusedReset('That code is wrong or too old');
      expect(asked.map((a) => a.$1), isNot(contains('PUT user')));
    });

    test('a password the project finds too weak says which rule', () async {
      const rule = 'Password should be at least 8 characters.';
      passwordAnswer = (
        422,
        '{"error_code":"weak_password","msg":"$rule",'
            '"weak_password":{"reasons":["length"]}}'
      );
      await refusedReset(rule);
      // The code is spent, so the session it gave has to last for another try.
      expect(client.auth.currentSession, isNotNull);
      passwordAnswer = (200, user);
      final again = await AuthRepository(client).setNewPassword('longer-one');
      expect(again.isAdmin, isTrue);
    });

    test('the password they already had is not a mistake', () async {
      passwordAnswer = (
        422,
        '{"error_code":"same_password","msg":"New password should be '
            'different from the old password."}'
      );
      expect((await reset()).isAdmin, isTrue);
    });

    test('email that has not been set up in Supabase', () async {
      for (final answer in [
        (
          400,
          '{"error_code":"email_address_not_authorized",'
              '"msg":"Email address not authorized"}'
        ),
        (
          500,
          '{"error_code":"unexpected_failure",'
              '"msg":"Error sending recovery email"}'
        ),
      ]) {
        recoverAnswer = answer;
        await refusedReset('The app cannot send email yet');
      }
    });

    test('codes asked for too fast', () async {
      recoverAnswer = (
        429,
        '{"error_code":"over_email_send_rate_limit","msg":"For security '
            'purposes, you can only request this after 47 seconds."}'
      );
      await refusedReset('Too many tries');
    });

    test('a login with no staff profile is still turned away', () async {
      profileAnswer = (200, '[]');
      await refusedReset('not linked to a staff profile');
      expect(client.auth.currentSession, isNull);
    });
  });

  test('the project address is taken from whatever was pasted', () {
    const project = 'https://abc.supabase.co';
    for (final pasted in [
      project,
      '$project/',
      '$project/rest/v1/',
      ' $project\n',
      'abc.supabase.co',
    ]) {
      expect(AppConfig.projectAddress(pasted), project, reason: pasted);
    }
    expect(AppConfig.projectAddress('http://127.0.0.1:54321/'),
        'http://127.0.0.1:54321');
    expect(AppConfig.projectAddress(''), '');
  });
}
