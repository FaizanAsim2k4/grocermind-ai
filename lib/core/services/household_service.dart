import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/foundation.dart';

import '../../models/app_notification.dart';
import '../../models/household.dart';
import 'auth_service.dart';

class HouseholdException implements Exception {
  final String message;
  const HouseholdException(this.message);
  @override
  String toString() => message;
}

/// Family sync. A user is either alone (data in users/{uid}) or in a household
/// (data in groups/{gid}). Every other service reads [spacePath] to know which
/// of the two to use, so switching is automatic.
///
///   users/{uid}.groupId            which household I belong to
///   groups/{gid}                   name, owner, current invite code
///   groups/{gid}/members/{uid}     who is in it
///   invites/{CODE}                 groupId + expiry, looked up when joining
class HouseholdService extends ChangeNotifier {
  // Looked up when first used, so a screen test can build the service without Firebase.
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _groupSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _memberSub;

  AppUser? _user;
  String? _groupId;
  Household? _household;
  List<HouseholdMember> _members = [];
  bool _resolving = false;

  bool get inHousehold => _groupId != null;
  Household? get household => _household;
  List<HouseholdMember> get members => List.unmodifiable(_members);
  bool get isOwner =>
      _household != null && _household!.ownerUid == _user?.uid;

  /// True until we know whether this user belongs to a household.
  bool get resolving => _resolving;

  /// Number of people eating, used to scale predictions for guests.
  int get householdSize => math.max(1, _members.length);

  String? get spacePath {
    final u = _user;
    if (u == null) return null;
    return _groupId != null ? 'groups/$_groupId' : 'users/${u.uid}';
  }

  /// Does not notify listeners: it runs while widgets are building.
  void attach(AppUser? user) {
    if (user?.uid == _user?.uid) return;
    _userSub?.cancel();
    _stopGroup();
    _user = user;
    _groupId = null;
    _household = null;
    _members = [];
    _resolving = user != null;
    if (user == null) return;

    _userSub = _db.collection('users').doc(user.uid).snapshots().listen((snap) {
      final gid = snap.data()?['groupId'] as String?;
      _resolving = false;
      if (gid != _groupId) {
        _stopGroup();
        _groupId = gid;
        _household = null;
        _members = [];
        if (gid != null) _watchGroup(gid);
      }
      notifyListeners();
    }, onError: (Object e) {
      _resolving = false;
      notifyListeners();
    });
  }

  void _stopGroup() {
    _groupSub?.cancel();
    _memberSub?.cancel();
    _groupSub = null;
    _memberSub = null;
  }

  void _watchGroup(String gid) {
    final ref = _db.collection('groups').doc(gid);
    _groupSub = ref.snapshots().listen((s) {
      _household = s.exists ? Household.fromMap(s.id, s.data()!) : null;
      notifyListeners();
    }, onError: (Object e) {});
    _memberSub = ref.collection('members').snapshots().listen((s) {
      _members = s.docs
          .map((d) => HouseholdMember.fromMap(d.id, d.data()))
          .toList()
        ..sort((a, b) {
          if (a.isOwner != b.isOwner) return a.isOwner ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      notifyListeners();
    }, onError: (Object e) {});
  }

  String _firebaseMessage(FirebaseException e, {String action = 'do that'}) =>
      householdErrorMessage(e.code, action: action);

  Future<String> _freeCode() async {
    for (var i = 0; i < 8; i++) {
      final code = generateInviteCode();
      final snap = await _db.collection('invites').doc(code).get();
      if (!snap.exists) return code;
    }
    throw const HouseholdException('Could not make an invite code. Try again.');
  }

  int _newExpiry() => DateTime.now()
      .add(const Duration(days: inviteValidDays))
      .millisecondsSinceEpoch;

  /// Creates a household and moves the current pantry and usage history into
  /// it, so nothing is lost.
  Future<void> create(String name) async {
    final user = _user;
    if (user == null) throw const HouseholdException('Please sign in first.');
    final n = name.trim();
    if (n.isEmpty) throw const HouseholdException('Enter a household name.');
    if (inHousehold) {
      throw const HouseholdException('You are already in a household.');
    }
    // Which step failed, for the debug log (the user only sees a friendly text).
    var step = 'looking for a free invite code';
    var linking = false; // true while writing users/{uid}.groupId, the last step
    DocumentReference<Map<String, dynamic>>? gref;
    String? code;
    try {
      code = await _freeCode();
      final ref = gref = _db.collection('groups').doc();
      final now = DateTime.now().millisecondsSinceEpoch;
      final expires = _newExpiry();

      step = 'writing the household, its owner and the invite code';
      final batch = _db.batch();
      batch.set(ref, {
        'name': n,
        'ownerUid': user.uid,
        'inviteCode': code,
        'inviteExpiresAt': expires,
        'createdAt': now,
      });
      batch.set(ref.collection('members').doc(user.uid), {
        'name': user.name,
        'email': user.email,
        'role': 'owner',
        'joinedAt': now,
      });
      batch.set(_db.collection('invites').doc(code), {
        'groupId': ref.id,
        'expiresAt': expires,
        'createdBy': user.uid,
      });
      await batch.commit();

      try {
        await _copyPersonalData(user.uid, ref.id);
      } catch (_) {
        // The household still works; the pantry can be re-added.
      }
      step = 'linking your account to the household';
      linking = true;
      await _db
          .collection('users')
          .doc(user.uid)
          .set({'groupId': ref.id}, SetOptions(merge: true));
    } on FirebaseException catch (e) {
      if (kDebugMode) {
        debugPrint('Create household failed while $step: ${e.code}');
      }
      // Do not leave a household nobody is linked to when the database refused the
      // last step. Only then: after a network error that write may still arrive, and
      // the household must not be deleted under it. (Pantry rows already copied
      // into the group are left behind, unreachable; they cannot be listed once
      // the member document is gone.)
      if (linking && e.code == 'permission-denied' && gref != null && code != null) {
        await _undoCreate(gref, code, user.uid);
      }
      throw HouseholdException(
          _firebaseMessage(e, action: 'create the household'));
    }
  }

  /// Best effort: removes what [create] wrote when it could not finish.
  Future<void> _undoCreate(
      DocumentReference<Map<String, dynamic>> gref, String code, String uid) async {
    try {
      final batch = _db.batch();
      batch.delete(gref.collection('members').doc(uid));
      batch.delete(_db.collection('invites').doc(code));
      batch.delete(gref);
      await batch.commit();
    } catch (_) {}
  }

  Future<void> _copyPersonalData(String uid, String gid) async {
    for (final name in ['inventory', 'consumption']) {
      final from = await _db.collection('users').doc(uid).collection(name).get();
      final to = _db.collection('groups').doc(gid).collection(name);
      for (var i = 0; i < from.docs.length; i += 400) {
        final batch = _db.batch();
        for (final d in from.docs.skip(i).take(400)) {
          batch.set(to.doc(d.id), d.data());
        }
        await batch.commit();
      }
    }
  }

  Future<void> join(String rawCode) async {
    final user = _user;
    if (user == null) throw const HouseholdException('Please sign in first.');
    if (inHousehold) {
      throw const HouseholdException('You are already in a household.');
    }
    final code = normalizeInviteCode(rawCode);
    if (!isValidInviteFormat(code)) {
      throw const HouseholdException(invalidInviteMessage);
    }
    try {
      final inv = await _db.collection('invites').doc(code).get();
      final data = inv.data();
      final gid = data?['groupId'] as String?;
      if (!inv.exists || gid == null) {
        throw const HouseholdException(invalidInviteMessage);
      }
      final expires = (data!['expiresAt'] as num?)?.toInt() ?? 0;
      if (isInviteExpired(expires)) {
        throw const HouseholdException(
            'This invite code has expired. Ask for a new one.');
      }

      await _db
          .collection('groups')
          .doc(gid)
          .collection('members')
          .doc(user.uid)
          .set({
        'name': user.name,
        'email': user.email,
        'role': 'member',
        'joinedAt': DateTime.now().millisecondsSinceEpoch,
        'inviteCode': code,
      });
      await _db
          .collection('users')
          .doc(user.uid)
          .set({'groupId': gid}, SetOptions(merge: true));
      await _announce(gid, '${user.name} joined the household');
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const HouseholdException(invalidInviteMessage);
      }
      throw HouseholdException(_firebaseMessage(e, action: 'join the household'));
    }
  }

  Future<void> leave() async {
    final user = _user;
    final gid = _groupId;
    if (user == null || gid == null) return;
    final owner = isOwner;
    if (owner && _members.length > 1) {
      throw const HouseholdException(
          'Other members must leave before the owner can.');
    }
    final oldCode = _household?.inviteCode;
    try {
      final batch = _db.batch();
      batch.delete(
          _db.collection('groups').doc(gid).collection('members').doc(user.uid));
      if (owner) {
        if (oldCode != null && oldCode.isNotEmpty) {
          batch.delete(_db.collection('invites').doc(oldCode));
        }
        batch.delete(_db.collection('groups').doc(gid));
      }
      await batch.commit();
      await _db
          .collection('users')
          .doc(user.uid)
          .update({'groupId': FieldValue.delete()});
    } on FirebaseException catch (e) {
      throw HouseholdException(_firebaseMessage(e, action: 'leave the household'));
    }
  }

  /// Owner only: replaces the invite code with a fresh one (valid 7 days).
  Future<void> regenerateInvite() async {
    final user = _user;
    final h = _household;
    if (user == null || h == null || !isOwner) return;
    final oldCode = h.inviteCode;
    try {
      final code = await _freeCode();
      final expires = _newExpiry();
      final batch = _db.batch();
      if (oldCode.isNotEmpty) {
        batch.delete(_db.collection('invites').doc(oldCode));
      }
      batch.set(_db.collection('invites').doc(code), {
        'groupId': h.id,
        'expiresAt': expires,
        'createdBy': user.uid,
      });
      batch.update(_db.collection('groups').doc(h.id), {
        'inviteCode': code,
        'inviteExpiresAt': expires,
      });
      await batch.commit();
    } on FirebaseException catch (e) {
      throw HouseholdException(_firebaseMessage(e, action: 'create a new invite code'));
    }
  }

  Future<void> _announce(String gid, String message) async {
    final uid = _user?.uid;
    if (uid == null) return;
    try {
      await _db.collection('groups').doc(gid).collection('notifications').add({
        'type': NotificationType.syncUpdate.key,
        'message': message,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'readBy': [uid],
        'hiddenBy': <String>[],
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _stopGroup();
    super.dispose();
  }
}
