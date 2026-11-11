import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/models/household.dart';

void main() {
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
