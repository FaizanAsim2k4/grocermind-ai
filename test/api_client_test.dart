import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/api_client.dart';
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
              .having((e) => e.message, 'message', 'nope $code')),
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
            .having((e) => e.message, 'message', 'Server error (502).')),
      );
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
