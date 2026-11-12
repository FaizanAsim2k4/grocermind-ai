import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Address of the Django server.
///
/// The Android emulator reaches the PC at 10.0.2.2. For a real phone on the
/// same Wi-Fi, pass the PC's address when running the app:
///   flutter run --dart-define=API_URL=http://192.168.1.20:8000
const apiBaseUrl =
    String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:8000');

/// The server could not be used (offline, not signed in, rate limited, AI key
/// missing, server error). Callers fall back to the on-phone logic.
class BackendUnavailable implements Exception {
  final String message;
  const BackendUnavailable(this.message);

  @override
  String toString() => message;
}

/// The server answered, but refused the request (HTTP 400 or 422), for
/// example "Insufficient inventory" or "OCR Failed". The message is meant to
/// be shown to the user.
class BackendRejected implements Exception {
  final int status;
  final String message;
  final String? reason;
  const BackendRejected(this.status, this.message, {this.reason});

  @override
  String toString() => message;
}

typedef TokenProvider = Future<String?> Function();

Future<String?> _firebaseToken() async =>
    FirebaseAuth.instance.currentUser?.getIdToken();

/// Thin HTTP client: adds the Firebase ID token and turns every failure into
/// either [BackendUnavailable] or [BackendRejected].
class ApiClient {
  ApiClient({
    http.Client? client,
    TokenProvider? tokenProvider,
    String? baseUrl,
    this.timeout = const Duration(seconds: 90),
  })  : _client = client ?? http.Client(),
        _token = tokenProvider ?? _firebaseToken,
        baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final TokenProvider _token;
  final String baseUrl;
  final Duration timeout;

  Future<Map<String, dynamic>> postJson(
      String path, Map<String, dynamic> body) {
    return _send((headers) => _client.post(
          Uri.parse('$baseUrl$path'),
          headers: {...headers, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        ));
  }

  Future<Map<String, dynamic>> postFile(
    String path, {
    required String field,
    required String filePath,
  }) {
    return _send((headers) async {
      final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
        ..headers.addAll(headers)
        ..files.add(await http.MultipartFile.fromPath(field, filePath));
      return http.Response.fromStream(await _client.send(request));
    });
  }

  Future<Map<String, dynamic>> _send(
      Future<http.Response> Function(Map<String, String> headers) call) async {
    String? token;
    try {
      token = await _token();
    } catch (_) {
      throw const BackendUnavailable('Could not sign in to the server.');
    }
    if (token == null) throw const BackendUnavailable('You are not signed in.');

    final http.Response res;
    try {
      res = await call({
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      }).timeout(timeout);
    } on TimeoutException {
      throw const BackendUnavailable('The server took too long to answer.');
    } catch (_) {
      throw const BackendUnavailable('Could not reach the server.');
    }

    var body = <String, dynamic>{};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}

    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    final error = body['error'];
    final message =
        error is String ? error : 'Server error (${res.statusCode}).';
    if (res.statusCode == 400 || res.statusCode == 422) {
      final reason = body['reason'];
      throw BackendRejected(res.statusCode, message,
          reason: reason is String ? reason : null);
    }
    throw BackendUnavailable(message);
  }
}
