import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/api_client.dart';
import 'package:grocermind_ai/core/services/remote_ai.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient clientFor(MockClient mock, {TokenProvider? token}) => ApiClient(
      client: mock,
      tokenProvider: token ?? () async => 'tok',
      baseUrl: 'http://test',
      timeout: const Duration(milliseconds: 200),
    );

http.Response reply(int code, Object body) => http.Response(
      jsonEncode(body),
      code,
      headers: {'content-type': 'application/json'},
    );

void main() {
  group('ApiClient', () {
    test('sends the Firebase token and JSON body to the right address',
        () async {
      late http.Request seen;
      final api = clientFor(MockClient((req) async {
        seen = req;
        return reply(200, {'ok': true});
      }));

      final out = await api.postJson('/api/x', {'a': 1});

      expect(out, {'ok': true});
      expect(seen.url.toString(), 'http://test/api/x');
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), {'a': 1});
    });

    test('not signed in means unavailable and no request is made', () async {
      var called = false;
      final api = clientFor(
        MockClient((req) async {
          called = true;
          return reply(200, {});
        }),
        token: () async => null,
      );
      await expectLater(
          api.postJson('/x', {}), throwsA(isA<BackendUnavailable>()));
      expect(called, isFalse);
    });

    test('a failing token provider means unavailable', () async {
      final api = clientFor(
        MockClient((req) async => reply(200, {})),
        token: () async => throw Exception('no firebase'),
      );
      await expectLater(
          api.postJson('/x', {}), throwsA(isA<BackendUnavailable>()));
    });

    test('auth, rate limit, AI-not-configured and server errors fall back',
        () async {
      for (final code in [401, 403, 404, 429, 500, 502, 503]) {
        final api = clientFor(
            MockClient((req) async => reply(code, {'error': 'nope $code'})));
        await expectLater(
          api.postJson('/x', {}),
          throwsA(isA<BackendUnavailable>()
              .having((e) => e.status, 'status', code)
              .having((e) => e.message, 'message', isNotEmpty)),
          reason: 'status $code',
        );
      }
    });

    test('422 is a real answer, with the reason', () async {
      final api = clientFor(MockClient((req) async => reply(422, {
            'error': 'Not enough data to generate predictions',
            'reason': 'Fewer than 3 usage records so far.',
          })));
      await expectLater(
        api.postJson('/x', {}),
        throwsA(isA<BackendRejected>()
            .having((e) => e.status, 'status', 422)
            .having((e) => e.message, 'message',
                'Not enough data to generate predictions')
            .having((e) => e.reason, 'reason',
                'Fewer than 3 usage records so far.')),
      );
    });

    test('400 is a real answer too', () async {
      final api = clientFor(MockClient((req) async =>
          reply(400, {'error': 'Insufficient inventory for meal planning'})));
      await expectLater(
        api.postJson('/x', {}),
        throwsA(isA<BackendRejected>().having((e) => e.status, 'status', 400)),
      );
    });

    test('a network error is unavailable', () async {
      final api = clientFor(
          MockClient((req) async => throw http.ClientException('down')));
      await expectLater(
          api.postJson('/x', {}), throwsA(isA<BackendUnavailable>()));
    });

    test('a slow server times out as unavailable', () async {
      final api = clientFor(MockClient((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return reply(200, {});
      }));
      await expectLater(
          api.postJson('/x', {}), throwsA(isA<BackendUnavailable>()));
    });

    test('an error page that is not JSON still gives a clean failure',
        () async {
      final api =
          clientFor(MockClient((req) async => http.Response('<html>', 502)));
      await expectLater(
        api.postJson('/x', {}),
        throwsA(isA<BackendUnavailable>()
            .having((e) => e.status, 'status', 502)
            .having((e) => e.message, 'message', contains('busy or not available'))),
      );
    });

    test('other client errors get a plain sentence, not the raw server text', () async {
      for (final code in [403, 404, 405]) {
        final api = clientFor(
            MockClient((req) async => reply(code, {'error': 'Internal detail $code'})));
        await expectLater(
          api.postJson('/x', {}),
          throwsA(isA<BackendUnavailable>()
              .having((e) => e.message, 'message', contains('your phone did it instead'))
              .having((e) => e.message, 'message', isNot(contains('Internal detail')))),
          reason: '$code',
        );
      }
    });

    group('timeouts and friendly messages', () {
      test('defaults: 20 s for normal calls, 90 s for receipts, 45 s for the meal plan',
          () {
        final api = ApiClient(tokenProvider: () async => 't');
        expect(api.timeout, const Duration(seconds: 20));
        expect(api.uploadTimeout, const Duration(seconds: 90));
        expect(api.tokenTimeout, const Duration(seconds: 10));
        expect(RemoteAi.mealPlanTimeout, const Duration(seconds: 45));
      });

      test('a slow normal call times out and says the phone did it instead', () async {
        final api = ApiClient(
          client: MockClient((req) async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return reply(200, {});
          }),
          tokenProvider: () async => 't',
          baseUrl: 'http://test',
          timeout: const Duration(milliseconds: 100),
          uploadTimeout: const Duration(seconds: 5),
        );
        await expectLater(
          api.postJson('/x', {}),
          throwsA(isA<BackendUnavailable>()
              .having((e) => e.timedOut, 'timedOut', true)
              .having((e) => e.worthMentioning, 'worthMentioning', true)
              .having((e) => e.message, 'message', contains('your phone did it instead'))),
        );
      });

      test('one call can ask for a longer wait', () async {
        final api = ApiClient(
          client: MockClient((req) async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return reply(200, {'ok': true});
          }),
          tokenProvider: () async => 't',
          baseUrl: 'http://test',
          timeout: const Duration(milliseconds: 100),
        );
        expect(await api.postJson('/x', {}, timeout: const Duration(seconds: 5)),
            {'ok': true});
      });

      test('a receipt upload uses the longer upload limit', () async {
        final file = File('${Directory.systemTemp.path}/gm_slow_receipt.png')
          ..writeAsBytesSync([1, 2, 3]);
        addTearDown(() {
          if (file.existsSync()) file.deleteSync();
        });
        final api = ApiClient(
          client: MockClient((req) async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return reply(200, {'items': []});
          }),
          tokenProvider: () async => 't',
          baseUrl: 'http://test',
          timeout: const Duration(milliseconds: 100),
          uploadTimeout: const Duration(seconds: 5),
        );
        final out = await api.postFile('/r', field: 'image_file', filePath: file.path);
        expect(out, {'items': []});
      });

      test('a sign-in token that never arrives does not hang the call', () async {
        final api = ApiClient(
          client: MockClient((req) async => reply(200, {})),
          tokenProvider: () => Completer<String?>().future,
          baseUrl: 'http://test',
          tokenTimeout: const Duration(milliseconds: 100),
        );
        await expectLater(api.postJson('/x', {}), throwsA(isA<BackendUnavailable>()));
      });

      test('429, 502, 503 and 504 give a friendly sentence and are worth mentioning',
          () async {
        for (final code in [429, 502, 503, 504, 500]) {
          final api = clientFor(MockClient((req) async => reply(code, {'error': 'raw $code'})));
          await expectLater(
            api.postJson('/x', {}),
            throwsA(isA<BackendUnavailable>()
                .having((e) => e.message, 'message', isNot(contains('raw')))
                .having((e) => e.message, 'message', anyOf(contains('your phone did it instead'), contains('Your phone did it instead')))
                .having((e) => e.worthMentioning, 'worthMentioning', true)),
            reason: '$code',
          );
        }
      });

      test('offline and signed out are not worth a message', () {
        expect(const BackendUnavailable('Could not reach the server.').worthMentioning, false);
        expect(const BackendUnavailable('x', status: 401).worthMentioning, false);
        expect(const BackendUnavailable('x', status: 503).worthMentioning, true);
      });
    });

    test('uploads a file as multipart', () async {
      final file = File('${Directory.systemTemp.path}/gm_receipt_test.png')
        ..writeAsBytesSync([1, 2, 3, 4]);
      addTearDown(() {
        if (file.existsSync()) file.deleteSync();
      });

      late http.Request seen;
      final api = clientFor(MockClient((req) async {
        seen = req;
        return reply(200, {'items': []});
      }));

      await api.postFile('/api/ai/receipt',
          field: 'image_file', filePath: file.path);

      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(seen.body, contains('name="image_file"'));
    });
  });
}
