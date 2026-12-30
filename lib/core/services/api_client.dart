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
  /// A sentence that is safe to show to the person.
  final String message;

  /// The HTTP status, or null when no answer arrived (offline, timeout, not signed in).
  final int? status;

  /// True when the phone gave up waiting.
  final bool timedOut;

  const BackendUnavailable(this.message, {this.status, this.timedOut = false});

  /// Worth telling the person that the on-phone version was used instead: the server was
  /// reached or waited for, but is busy, limiting requests or failing. Being offline or signed
  /// out is not worth a message, the phone simply works on its own.
  bool get worthMentioning => timedOut || (status != null && status != 401);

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
    this.timeout = const Duration(seconds: 20),
    this.uploadTimeout = const Duration(seconds: 90),
    this.tokenTimeout = const Duration(seconds: 10),
  })  : _client = client ?? http.Client(),
        _token = tokenProvider ?? _firebaseToken,
        baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final TokenProvider _token;
  final String baseUrl;

  /// How long a normal call may take. Receipt photos (upload plus a slow AI read) get
  /// [uploadTimeout]. Asking Firebase for the sign-in token gets [tokenTimeout].
  final Duration timeout;
  final Duration uploadTimeout;
  final Duration tokenTimeout;

  /// [timeout] overrides the default for one call (the meal planner waits for a long answer).
  Future<Map<String, dynamic>> postJson(
      String path, Map<String, dynamic> body,
      {Duration? timeout}) {
    return _send(
      (headers) => _client.post(
        Uri.parse('$baseUrl$path'),
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
      timeout ?? this.timeout,
    );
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
    }, uploadTimeout);
  }

  Future<Map<String, dynamic>> _send(
      Future<http.Response> Function(Map<String, String> headers) call,
      Duration limit) async {
    String? token;
    try {
      token = await _token().timeout(tokenTimeout);
    } catch (_) {
      throw const BackendUnavailable('Could not sign in to the server.');
    }
    if (token == null) throw const BackendUnavailable('You are not signed in.');

    final http.Response res;
    try {
      res = await call({
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      }).timeout(limit);
    } on TimeoutException {
      throw const BackendUnavailable(
          'The server is taking too long, so your phone did it instead.',
          timedOut: true);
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
    throw BackendUnavailable(friendlyServerMessage(res.statusCode, message),
        status: res.statusCode);
  }
}

/// What to tell the person for a failed call. 429, 502, 503 and 504 are the usual ones: the
/// phone has already switched to its own version, so the message says that.
String friendlyServerMessage(int status, String serverMessage) {
  switch (status) {
    case 429:
      return 'The smart helper is at its limit right now, so your phone did it instead. '
          'Try the smart version again in a while.';
    case 502:
    case 503:
    case 504:
      return 'The smart server is busy or not available right now, so your phone did it instead.';
    case 413:
      return 'That file is too large for the server.';
    default:
      return status >= 500
          ? 'The server had a problem, so your phone did it instead.'
          : 'The server could not do that, so your phone did it instead.';
  }
}
