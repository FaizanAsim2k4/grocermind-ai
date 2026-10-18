import 'package:flutter/foundation.dart';

class AppUser {
  final String name;
  final String email;
  const AppUser({required this.name, required this.email});
}

class AuthException implements Exception {
  final String message;
  const AuthException(this.message);
  @override
  String toString() => message;
}

class _Account {
  final String name;
  final String password;
  _Account(this.name, this.password);
}

/// MOCK auth service (in-memory). Accounts disappear when the app restarts.
///
/// The public methods below are the same ones the screens use, so when you
/// connect Firebase you only replace the bodies of register / signIn /
/// sendPasswordReset / signOut with FirebaseAuth calls. No screen changes.
class AuthService extends ChangeNotifier {
  AuthService() {
    _bootstrap();
  }

  final Map<String, _Account> _accounts = {};
  AppUser? _user;
  bool _initialized = false;

  AppUser? get user => _user;
  bool get isLoggedIn => _user != null;
  bool get initialized => _initialized;

  Future<void> _bootstrap() async {
    // Splash delay. With Firebase: wait for authStateChanges().first instead.
    await Future.delayed(const Duration(milliseconds: 1800));
    _initialized = true;
    notifyListeners();
  }

  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    await Future.delayed(const Duration(milliseconds: 700));
    final key = email.trim().toLowerCase();
    if (_accounts.containsKey(key)) {
      throw const AuthException('An account with this email already exists.');
    }
    _accounts[key] = _Account(name.trim(), password);
    _user = AppUser(name: name.trim(), email: key);
    notifyListeners();
  }

  Future<void> signIn({required String email, required String password}) async {
    await Future.delayed(const Duration(milliseconds: 700));
    final key = email.trim().toLowerCase();
    final acc = _accounts[key];
    if (acc == null || acc.password != password) {
      throw const AuthException('Email or password is incorrect.');
    }
    _user = AppUser(name: acc.name, email: key);
    notifyListeners();
  }

  Future<void> sendPasswordReset(String email) async {
    await Future.delayed(const Duration(milliseconds: 700));
    // Real Firebase sends the email whether or not the account exists.
  }

  Future<void> signOut() async {
    _user = null;
    notifyListeners();
  }
}
