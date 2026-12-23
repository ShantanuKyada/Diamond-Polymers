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
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      final (status, body) = path.endsWith('/token')
          ? tokenAnswer
          : path.contains('/profiles')
              ? profileAnswer
              : (200, '{}');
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
