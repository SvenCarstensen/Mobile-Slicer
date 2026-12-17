import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/features/device/cloud_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'official ticket and token login shapes are parsed without URL callbacks',
    () {
      expect(
        CloudController.parseLogin(
          '{"command":"user_ticket_login","data":{"ticket":"abc123"}}',
        ),
        {'ticket': 'abc123'},
      );
      expect(
        CloudController.parseLogin(
          '{"command":"user_login","data":{"token":"a","refresh_token":"r","expires_in":"3600"}}',
        )['expiresIn'],
        3600,
      );
      expect(
        () => CloudController.parseLogin(
          '{"command":"unknown","data":{"token":"a"}}',
        ),
        throwsFormatException,
      );
      expect(
        () => CloudController.parseLogin(
          '{"command":"user_login","data":{"url":"http://attacker"}}',
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'restores from keychain and clears local session when remote logout fails',
    () async {
      String? saved = jsonEncode({
        'accessToken': 'fixture-token',
        'refreshToken': 'fixture-refresh',
        'profile': {'uid': 'test', 'name': 'Test'},
        'region': 'GLOBAL',
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, (call) async {
            if (call.method == 'secureRead') return saved;
            if (call.method == 'secureDelete') {
              saved = null;
              return null;
            }
            throw PlatformException(code: 'unexpected');
          });
      final cloud = CloudController(
        request: (request) async {
          if (request['operation'] == 'logout') throw StateError('offline');
          return {};
        },
      );
      await cloud.restore();
      expect(cloud.loggedIn, true);
      expect(cloud.name, 'Test');
      await cloud.logout();
      expect(cloud.loggedIn, false);
      expect(saved, isNull);
      expect(cloud.error, contains('Signed out locally'));
      cloud.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, null);
    },
  );
  test(
    'pending local sign-out prevents restore after restart and retries offline',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? saved = jsonEncode({
        'accessToken': 'fixture-token',
        'refreshToken': 'fixture-refresh',
        'profile': {'uid': 'fixture', 'name': 'Fixture'},
      });
      var pending = false;
      var failDeletion = true;
      final remote = <String>[];
      messenger.setMockMethodCallHandler(CloudController.mobile, (call) async {
        switch (call.method) {
          case 'secureRead':
            if (pending) throw PlatformException(code: 'logoutPending');
            return saved;
          case 'secureDelete':
            pending = true;
            if (failDeletion) throw PlatformException(code: 'logoutPending');
            saved = null;
            pending = false;
            return null;
          default:
            throw PlatformException(code: 'unexpected');
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(CloudController.mobile, null),
      );

      Future<Map<String, dynamic>> offline(Map<String, Object?> request) async {
        remote.add(request['operation'] as String);
        throw StateError('offline');
      }

      final original = CloudController(request: offline);
      await original.restore();
      expect(original.loggedIn, isTrue);
      await original.logout();
      expect(original.logoutPending, isTrue);
      expect(original.loggedIn, isFalse);
      expect(original.error, contains('Could not finish signing out'));
      expect(pending, isTrue);
      expect(saved, isNotNull);
      original.dispose();

      final restarted = CloudController(request: offline);
      addTearDown(restarted.dispose);
      await restarted.restore();
      expect(restarted.loggedIn, isFalse);
      expect(restarted.logoutPending, isTrue);

      failDeletion = false;
      await restarted.logout();
      expect(restarted.loggedIn, isFalse);
      expect(restarted.logoutPending, isFalse);
      expect(restarted.error, isNull);
      expect(saved, isNull);
      expect(pending, isFalse);
      expect(remote, ['logout']);
    },
  );

  test('failure to begin sign-out leaves an honest retry state', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(CloudController.mobile, (call) async {
      if (call.method == 'secureRead') {
        return jsonEncode({
          'accessToken': 'fixture-token',
          'profile': {'uid': 'fixture'},
        });
      }
      throw PlatformException(code: 'keystore');
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(CloudController.mobile, null),
    );

    final cloud = CloudController(request: (r) async => {});
    addTearDown(cloud.dispose);
    await cloud.restore();
    await cloud.logout();
    expect(cloud.loggedIn, isTrue);
    expect(cloud.logoutPending, isFalse);
    expect(cloud.error, 'Could not sign out on this device. Try again.');
  });

  test(
    'official ticket callback requires the random local route and saves only the verified session',
    () async {
      final answer = Completer<String?>();
      final requests = <Map<String, Object?>>[];
      String? saved;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, (call) async {
            switch (call.method) {
              case 'cloudLogin':
                final arguments = call.arguments as Map;
                expect(arguments['language'], 'fr');
                final base = arguments['callbackBase'];
                final client = HttpClient();
                try {
                  var request = await client.getUrl(
                    Uri.parse('$base-wrong/api/user/login?ticket=fixture'),
                  );
                  var response = await request.close();
                  expect(response.statusCode, 400);
                  await response.drain<void>();
                  request = await client.getUrl(
                    Uri.parse('$base/api/user/login?ticket=fixture'),
                  );
                  response = await request.close();
                  expect(response.statusCode, 200);
                  expect(
                    await response.transform(utf8.decoder).join(),
                    '<p>Fenêtre déjà fermée &amp; connexion reçue.</p>',
                  );
                } finally {
                  client.close(force: true);
                }
                return answer.future;
              case 'cloudFinish':
                if (call.arguments is String && !answer.isCompleted) {
                  answer.complete(call.arguments as String);
                }
                return null;
              case 'secureWrite':
                saved = call.arguments as String;
                return null;
              default:
                throw PlatformException(code: 'unexpected');
            }
          });
      final cloud = CloudController(
        request: (r) async {
          requests.add(r);
          switch (r['operation']) {
            case 'ticket':
              return {
                'accessToken': 'fixture-access',
                'refreshToken': 'fixture-refresh',
                'expiresIn': 3600,
              };
            case 'profile':
              return {'uid': 'fixture-user', 'name': 'Test'};
            case 'devices':
              throw StateError('offline test');
            default:
              return {};
          }
        },
      );
      await HttpOverrides.runWithHttpOverrides(
        () => cloud.login(
          language: 'fr',
          receivedPage: 'Fenêtre déjà fermée & connexion reçue.',
        ),
        _LoopbackHttp(),
      );
      expect(cloud.loggedIn, true);
      expect(requests[0]['ticket'], 'fixture');
      expect(requests[1]['accessToken'], 'fixture-access');
      expect(jsonDecode(saved!)['profile']['uid'], 'fixture-user');
      cloud.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, null);
    },
  );
  test(
    'refresh preserves the previous refresh token when the service omits rotation',
    () async {
      String? saved = jsonEncode({
        'accessToken': 'expired',
        'refreshToken': 'keep-refresh',
        'expiresAt': 0,
        'profile': {'uid': 'test', 'name': 'Test'},
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, (call) async {
            if (call.method == 'secureRead') return saved;
            if (call.method == 'secureWrite') {
              saved = call.arguments as String;
              return null;
            }
            throw PlatformException(code: 'unexpected');
          });
      final cloud = CloudController(
        request: (r) async {
          if (r['operation'] == 'refresh') {
            return {
              'accessToken': 'new-access',
              'refreshToken': '',
              'expiresIn': 3600,
            };
          }
          if (r['operation'] == 'devices') throw StateError('offline fixture');
          return {};
        },
      );
      await cloud.restore();
      await cloud.refreshDevices();
      expect(jsonDecode(saved!)['accessToken'], 'new-access');
      expect(jsonDecode(saved!)['refreshToken'], 'keep-refresh');
      cloud.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, null);
    },
  );
}

// Only the explicit 127.0.0.1 callback fixture uses real sockets.
class _LoopbackHttp extends HttpOverrides {}
