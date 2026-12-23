import 'dart:convert';
import 'dart:io';

import 'package:diamond_polymers/core/error/app_exception.dart';
import 'package:diamond_polymers/features/masters/data/masters_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Creating a login (A57), through the real client to a local server. What the
/// function itself does is tested in supabase/tests/create_login.test.mjs.
void main() {
  late HttpServer server;
  late SupabaseClient client;
  late (int, String) answer;
  late Map<String, Object?> asked;

  final token = [
    {'alg': 'HS256', 'typ': 'JWT'},
    {'sub': 'u1', 'exp': 4102444800, 'role': 'authenticated'},
    'signature',
  ].map((p) => base64Url.encode(utf8.encode(jsonEncode(p)))).join('.')
      .replaceAll('=', '');

  setUp(() async {
    answer = (200, '{"name":"Suresh","email":"s@x.local"}');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final sent = await utf8.decoder.bind(request).join();
      final signingIn = request.uri.path.endsWith('/token');
      if (!signingIn) {
        asked = {
          'call': '${request.method} ${request.uri.path}',
          'as': request.headers.value('authorization'),
          'body': jsonDecode(sent),
        };
      }
      final (status, body) = signingIn
          ? (
              200,
              jsonEncode({
                'access_token': token,
                'token_type': 'bearer',
                'expires_in': 3600,
                'refresh_token': 'r',
                'user': {
                  'id': 'u1',
                  'aud': 'authenticated',
                  'app_metadata': <String, Object?>{},
                  'user_metadata': <String, Object?>{},
                  'created_at': '2026-12-01T00:00:00Z',
                },
              })
            )
          : answer;
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(body);
      await request.response.close();
    });
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'public-key',
        authOptions: const AuthClientOptions(
            autoRefreshToken: false, authFlowType: AuthFlowType.implicit));
    await client.auth.signInWithPassword(email: 'admin@x.local', password: 'p');
  });

  tearDown(() async {
    await client.dispose();
    await server.close(force: true);
  });

  Future<void> create() => MastersRepository(client).createLogin(
      employeeCode: 'EMP-103', email: ' s@x.local ', password: 'suresh-1');

  Future<AppException> refusal() async {
    try {
      await create();
    } on AppException catch (error) {
      return error;
    }
    fail('it was allowed');
  }

  test('is asked for in the name of whoever is signed in', () async {
    await create();
    expect(asked, {
      'call': 'POST /functions/v1/create-login',
      'as': 'Bearer $token',
      'body': {
        'employee_code': 'EMP-103',
        'email': 's@x.local',
        'password': 'suresh-1',
      },
    });
  });

  test('says what the function said', () async {
    answer = (409, '{"error":"Suresh already has a login."}');
    final error = await refusal();
    expect(error.message, 'Suresh already has a login.');
    expect(error.kind, AppErrorKind.validation);
  });

  test('says so where Supabase has no such function, or keeps it to itself',
      () async {
    for (final reply in [
      (404, '{"code":"NOT_FOUND","message":"Requested function was not found"}'),
      (401, '{"code":401,"message":"Invalid JWT"}'),
      (500, 'Internal Server Error'),
    ]) {
      answer = reply;
      final error = await refusal();
      expect(error.message, 'This has not been set up in Supabase yet.');
      expect(error.kind, AppErrorKind.notConfigured);
    }
  });

  test('says there is no connection when there is none', () async {
    await server.close(force: true);
    expect((await refusal()).kind, AppErrorKind.network);
  });
}
