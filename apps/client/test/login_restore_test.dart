import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueKey;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pillxai_api_client/api.dart' as api;
import 'package:pillxai_client/data/backend_connection.dart';
import 'package:pillxai_client/data/session_store.dart';
import 'package:pillxai_client/main.dart';

class _Store implements SessionStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String server) async => values[server];
  @override
  Future<void> write(String server, String token) async {
    values[server] = token;
  }

  @override
  Future<void> delete(String server) async {
    values.remove(server);
  }
}

void main() {
  const server = 'https://example.invalid';
  final account = api.AccountView(
    id: '1',
    username: 'tester',
    displayName: 'Tester',
    role: api.Role.staff,
    canMaintain: false,
    active: true,
    revision: 1,
  );
  final settings = api.AppSettings(
    timezone: 'Asia/Shanghai',
    bedtimeEnabled: false,
    preparationDays: 1,
    splitMeals: false,
    startTomorrow: false,
    revision: 1,
  );
  late _Store store;
  late List<String> paths;
  setUp(() {
    store = _Store();
    paths = [];
  });

  BackendConnection start({int status = 200}) {
    final client = api.ApiClient(basePath: server);
    client.client = MockClient((request) async {
      final path = request.url.path;
      paths.add(path);
      if (path == '/auth/login') {
        return http.Response(
          jsonEncode({
            'access_token': 'fixture',
            'expires_at': '2030-01-01T00:00:00Z',
            'account': account,
          }),
          200,
        );
      }
      expect(request.headers['Authorization'], 'Bearer fixture');
      if (status != 200) return http.Response('Unavailable', status);
      return http.Response(
        jsonEncode(path == '/auth/me' ? account : settings),
        200,
      );
    });
    final connection = BackendConnection(client: client, sessionStore: store);
    addTearDown(connection.dispose);
    return connection;
  }

  test('A fresh install needs login; reopening restores without posting credentials', () async {
    final first = start();
    expect(await first.restoreLogin(), isFalse);
    expect(paths, isEmpty);
    await first.login('tester', 'fixture');
    paths.clear();
    final reopened = start();
    expect(await reopened.restoreLogin(), isTrue);
    expect(reopened.account?.username, 'tester');
    expect(reopened.settings, settings);
    expect(paths, ['/auth/me', '/settings']);
  });

  testWidgets('Startup retries validation once without submitting a password', (
    tester,
  ) async {
    await store.write(server, 'fixture');
    await tester.pumpWidget(PillxaiApp(backend: start(status: 503)));
    await tester.pump();
    expect(paths, ['/auth/me']);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(paths, ['/auth/me', '/auth/me']);
    expect(find.text('重试'), findsOneWidget);
  });

  if (const bool.fromEnvironment('PILLXA_HIDE_ACCOUNT_UI')) {
    testWidgets('Test never displays credentials without a valid session', (tester) async {
      await tester.pumpWidget(PillxaiApp(backend: start()));
      await tester.pumpAndSettle();
      expect(find.textContaining('重新授权'), findsOneWidget);
      expect(find.text('使用账号密码登录'), findsNothing);
      expect(paths, isEmpty);
      await store.write(server, 'fixture');
      await tester.pumpWidget(PillxaiApp(key: const ValueKey('expired'), backend: start(status: 401)));
      await tester.pumpAndSettle();
      expect(find.textContaining('重新授权'), findsOneWidget);
      expect(paths, ['/auth/me']);
    });
  }

  test('Expired sessions are discarded', () async {
    await store.write(server, 'fixture');
    expect(await start(status: 401).restoreLogin(), isFalse);
    expect(store.values, isEmpty);
  });

  test('Temporary outage preserves the session for recovery', () async {
    await store.write(server, 'fixture');
    final offline = start(status: 503);
    await expectLater(offline.restoreLogin(), throwsException);
    expect(offline.account, isNull);
    expect(await start().restoreLogin(), isTrue);
  });
}
