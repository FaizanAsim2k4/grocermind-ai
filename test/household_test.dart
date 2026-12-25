import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/models/household.dart';

void main() {
  errorAndRulesTests();
  group('invite codes', () {
    test('generated codes are 6 characters from the safe alphabet', () {
      final rnd = Random(1);
      for (var i = 0; i < 200; i++) {
        final c = generateInviteCode(rnd);
        expect(c.length, inviteCodeLength);
        expect(isValidInviteFormat(c), true);
        expect(c.contains(RegExp('[01OI]')), false);
      }
    });

    test('codes differ between calls', () {
      final rnd = Random(2);
      final codes = {for (var i = 0; i < 50; i++) generateInviteCode(rnd)};
      expect(codes.length, greaterThan(45));
    });

    test('normalize upper-cases and strips spaces and dashes', () {
      expect(normalizeInviteCode('  ab3 k-9x '), 'AB3K9X');
    });
  });

  group('TC-22: invalid invite code', () {
    test('rejects wrong length, symbols and look-alike letters', () {
      for (final bad in ['', 'ABC', 'ABCDEFG', 'AB!D23', 'ABCDE0', 'ABCDEI']) {
        expect(isValidInviteFormat(bad), false, reason: bad);
      }
    });

    test('shows the expected message', () {
      expect(invalidInviteMessage, 'Invalid invite code');
    });

    test('accepts a well formed code', () {
      expect(isValidInviteFormat('K7M2QX'), true);
    });
  });

  group('invite expiry', () {
    final now = DateTime(2026, 11, 11, 12);
    test('valid before expiry', () {
      final exp = now.add(const Duration(days: 3)).millisecondsSinceEpoch;
      expect(isInviteExpired(exp, now: now), false);
    });
    test('expired at and after expiry', () {
      final exp = now.millisecondsSinceEpoch;
      expect(isInviteExpired(exp, now: now), true);
      expect(isInviteExpired(exp - 1, now: now), true);
    });
  });

  group('household maps', () {
    test('Household.fromMap', () {
      final h = Household.fromMap('g1', {
        'name': 'Asim family',
        'ownerUid': 'u1',
        'inviteCode': 'K7M2QX',
        'inviteExpiresAt': 123,
      });
      expect(h.id, 'g1');
      expect(h.name, 'Asim family');
      expect(h.ownerUid, 'u1');
      expect(h.inviteCode, 'K7M2QX');
      expect(h.inviteExpiresAt, 123);
    });

    test('HouseholdMember role and defaults', () {
      final o = HouseholdMember.fromMap('u1', {'name': 'A', 'role': 'owner'});
      final m = HouseholdMember.fromMap('u2', {'name': 'B'});
      expect(o.isOwner, true);
      expect(m.isOwner, false);
      expect(m.email, '');
    });
  });
}

void errorAndRulesTests() {
  group('household error messages', () {
    test('permission denied is a friendly sentence, not the raw error', () {
      final m = householdErrorMessage('permission-denied',
          action: 'create the household');
      expect(m, startsWith('Could not create the household.'));
      expect(m, contains('nothing was changed'));
      expect(m, isNot(contains('cloud_firestore')));
      expect(m, isNot(contains('permission-denied')));
    });

    test('network problems say so', () {
      for (final c in ['unavailable', 'network-request-failed', 'deadline-exceeded']) {
        expect(householdErrorMessage(c), contains('No connection'), reason: c);
      }
    });

    test('anything else is generic', () {
      expect(householdErrorMessage('aborted'), 'Something went wrong. Please try again.');
      expect(householdErrorMessage(''), 'Something went wrong. Please try again.');
    });
  });

  group('firestore.rules covers what the app writes (source-level check)', () {
    // The rules cannot be run without the Firebase emulator (needs a newer Java),
    // so this only guards that the paths and the household create rules exist.
    final rules = File('firestore.rules').readAsStringSync();

    test('every top-level path the app uses has a rule', () {
      for (final p in ['match /users/{userId}/{document=**}', 'match /groups/{gid}', 'match /members/{uid}', 'match /invites/{code}']) {
        expect(rules, contains(p), reason: p);
      }
    });

    test('the live users block is kept exactly as it is in the console', () {
      expect(rules, contains(
          'match /users/{userId}/{document=**} {\n      allow read, write: if request.auth != null && request.auth.uid == userId;\n    }'.replaceAll('\n', rules.contains('\r\n') ? '\r\n' : '\n')));
    });

    test('creating a household: owner group, owner member, invite', () {
      expect(rules, contains('request.resource.data.ownerUid == request.auth.uid'));
      expect(rules, contains("request.resource.data.role == 'owner'"));
      expect(rules, contains('getAfter(')); // the member is written in the same batch as the group
      expect(rules, contains('request.resource.data.createdBy == request.auth.uid'));
    });

    test('joining needs a valid invite; members only for shared data', () {
      expect(rules, contains("request.resource.data.role == 'member'"));
      expect(rules, contains('expiresAt > request.time.toMillis()'));
      expect(rules, contains('allow read, write: if isMember(gid)'));
    });

    test('invite codes cannot be listed and nothing is open to everyone', () {
      expect(rules, contains('allow get: if request.auth != null;'));
      expect(rules, isNot(contains('allow read, write: if true')));
      expect(rules, isNot(contains('allow list')));
    });

    test('an invite can only be made by the owner of its household', () {
      final invites = rules.substring(rules.indexOf('match /invites/{code}'));
      expect(invites, contains('groups/\$(request.resource.data.groupId)).data.ownerUid == request.auth.uid'));
    });

    test('members rules are not overridden by a wildcard under groups', () {
      final groups = rules.substring(rules.indexOf('match /groups/{gid}'), rules.indexOf('match /invites/{code}'));
      expect(groups, isNot(contains('match /{collection}/{doc}')));
      for (final c in ['inventory', 'consumption', 'mealPlans', 'notifications']) {
        expect(groups, contains('match /$c/{doc}'), reason: c);
      }
    });

    test('firebase.json points at the rules file', () {
      final cfg = jsonDecode(File('firebase.json').readAsStringSync()) as Map;
      expect((cfg['firestore'] as Map)['rules'], 'firestore.rules');
    });
  });
}
