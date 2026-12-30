import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class AppUser {
  final String uid;
  final String name;
  final String email;
  const AppUser({required this.uid, required this.name, required this.email});
}

class AuthException implements Exception {
  final String message;
  const AuthException(this.message);
  @override
  String toString() => message;
}

/// Authentication backed by Firebase Auth (email/password and Google).
///
/// The screens only use the public API below, which is the same one the old
/// in-memory version had, so no screen needed to change when Firebase arrived.
class AuthService extends ChangeNotifier {
  AuthService() {
    _listen();
  }

  /// For widget tests: signed in as [user] (or signed out), without Firebase.
  @visibleForTesting
  AuthService.forTest(AppUser? user)
      : _user = user,
        _gotFirstEvent = true,
        _splashDone = true;

  FirebaseAuth get _auth => FirebaseAuth.instance;
  StreamSubscription<User?>? _sub;

  AppUser? _user;
  bool _gotFirstEvent = false;
  bool _splashDone = false;
  bool _suppress = false;

  AppUser? get user => _user;
  bool get isLoggedIn => _user != null;

  /// True once Firebase has told us whether someone is signed in, and the
  /// splash screen has been visible for a moment.
  bool get initialized => _gotFirstEvent && _splashDone;

  void _listen() {
    Future.delayed(const Duration(milliseconds: 1500), () {
      _splashDone = true;
      notifyListeners();
    });
    _sub = _auth.authStateChanges().listen((fbUser) {
      _gotFirstEvent = true;
      if (!_suppress) _user = _map(fbUser);
      notifyListeners();
    });
  }

  AppUser? _map(User? u) {
    if (u == null) return null;
    final email = u.email ?? '';
    final named = (u.displayName ?? '').trim();
    final name = named.isNotEmpty
        ? named
        : (email.isNotEmpty ? email.split('@').first : 'there');
    return AppUser(uid: u.uid, name: name, email: email);
  }

  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    // Hold back the sign-in event until the display name is saved, so Home
    // never flashes the wrong name.
    _suppress = true;
    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      try {
        await cred.user?.updateDisplayName(name.trim());
        await cred.user?.reload();
      } catch (_) {
        // The account exists; a missing display name is not worth failing for.
      }
      _user = _map(_auth.currentUser);
    } on FirebaseAuthException catch (e) {
      throw AuthException(_message(e));
    } catch (_) {
      throw const AuthException('Something went wrong. Please try again.');
    } finally {
      _suppress = false;
      notifyListeners();
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    try {
      await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      // authStateChanges updates _user and the router redirects to /home.
    } on FirebaseAuthException catch (e) {
      throw AuthException(_message(e));
    } catch (_) {
      throw const AuthException('Something went wrong. Please try again.');
    }
  }

  /// Google sign-in through Firebase's own provider flow. It opens a browser
  /// tab, so no extra package or client-ID setup is needed.
  Future<void> signInWithGoogle() async {
    try {
      final provider = GoogleAuthProvider()
        ..addScope('email')
        ..setCustomParameters({'prompt': 'select_account'});
      await _auth.signInWithProvider(provider);
    } on FirebaseAuthException catch (e) {
      const cancelled = {
        'canceled',
        'cancelled',
        'web-context-canceled',
        'web-context-cancelled',
        'popup-closed-by-user',
        'cancelled-popup-request',
      };
      if (cancelled.contains(e.code)) return; // the user backed out
      throw AuthException(_message(e));
    } catch (_) {
      throw const AuthException('Google sign-in failed. Please try again.');
    }
  }

  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      // Do not reveal whether an account exists for this address.
      if (e.code == 'user-not-found') return;
      throw AuthException(_message(e));
    } catch (_) {
      throw const AuthException('Something went wrong. Please try again.');
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
  }

  String _message(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'Enter a valid email address.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-login-credentials':
        return 'Email or password is incorrect.';
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'weak-password':
        return 'Choose a stronger password (at least 8 characters).';
      case 'network-request-failed':
        return 'No internet connection. Check your network and try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment and try again.';
      case 'operation-not-allowed':
        return 'This sign-in method is not enabled in Firebase.';
      default:
        return 'Sign-in failed (${e.code}).';
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
