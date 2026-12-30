import 'dart:math';

/// Shown when a code is wrong, unknown or badly formatted (TC-22).
const invalidInviteMessage = 'Invalid invite code';

/// No 0/O or 1/I/L, so codes are easy to read out and type.
const inviteAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const inviteCodeLength = 6;
const inviteValidDays = 7;

String generateInviteCode([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    inviteCodeLength,
    (_) => inviteAlphabet[r.nextInt(inviteAlphabet.length)],
  ).join();
}

/// Upper-cases and strips spaces and dashes, so "ab3 k-9x" works.
String normalizeInviteCode(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');

bool isValidInviteFormat(String code) {
  if (code.length != inviteCodeLength) return false;
  return code.split('').every(inviteAlphabet.contains);
}

/// A code is expired from the moment it reaches its expiry time.
bool isInviteExpired(int expiresAtMs, {DateTime? now}) =>
    (now ?? DateTime.now()).millisecondsSinceEpoch >= expiresAtMs;

class Household {
  final String id;
  final String name;
  final String ownerUid;
  final String inviteCode;
  final int inviteExpiresAt;

  const Household({
    required this.id,
    required this.name,
    required this.ownerUid,
    required this.inviteCode,
    required this.inviteExpiresAt,
  });

  factory Household.fromMap(String id, Map<String, dynamic> m) => Household(
        id: id,
        name: (m['name'] ?? '') as String,
        ownerUid: (m['ownerUid'] ?? '') as String,
        inviteCode: (m['inviteCode'] ?? '') as String,
        inviteExpiresAt: (m['inviteExpiresAt'] as num?)?.toInt() ?? 0,
      );
}

class HouseholdMember {
  final String uid;
  final String name;
  final String email;
  final String role;

  const HouseholdMember({
    required this.uid,
    required this.name,
    required this.email,
    required this.role,
  });

  bool get isOwner => role == 'owner';

  factory HouseholdMember.fromMap(String uid, Map<String, dynamic> m) =>
      HouseholdMember(
        uid: uid,
        name: (m['name'] ?? '') as String,
        email: (m['email'] ?? '') as String,
        role: (m['role'] ?? 'member') as String,
      );
}

/// Friendly text for a failed Firestore call, from its error [code]. The raw
/// text ("[cloud_firestore/permission-denied] Missing or insufficient
/// permissions...") is never shown to the user.
String householdErrorMessage(String code, {String action = 'do that'}) {
  switch (code) {
    case 'unavailable':
    case 'network-request-failed':
    case 'deadline-exceeded':
      return 'No connection. Check your internet and try again.';
    case 'permission-denied':
    case 'unauthenticated':
      return 'Could not $action. The database did not allow it, so nothing '
          'was changed. Please try again later or contact the app owner.';
    default:
      return 'Something went wrong. Please try again.';
  }
}
