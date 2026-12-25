import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Profile screen needs Firebase-backed services, so it cannot be built in a
/// plain unit test. These are source-level guards: they fail if the demo-data
/// buttons come back, and they check that the demo history is still reachable
/// from the screens that need it for TC-14 (predictions) and TC-20 (analytics).
String read(String path) => File(path).readAsStringSync();

Iterable<File> dartFilesIn(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

void main() {
  final profile = read('lib/features/profile/profile_screen.dart');

  group('Profile screen has no demo-data buttons', () {
    test('the "Add sample pantry items" button is gone', () {
      expect(profile, isNot(contains('Add sample pantry items')));
      expect(profile, isNot(contains('Sample items added')));
      expect(profile, isNot(contains('addSampleItems')));
    });

    test('the "Add demo usage history" button is gone', () {
      expect(profile, isNot(contains('Add demo usage history')));
      expect(profile, isNot(contains('Demo usage history added')));
      expect(profile, isNot(contains('addSampleHistory')));
    });

    test('the household tile and sign out are still there', () {
      expect(profile, contains("Text('Household'")); // the tile title, not the name fallback
      expect(profile, contains("'Sign out'"));
      expect(profile, contains('signOut()'));
    });

    test('it no longer imports the inventory or consumption services', () {
      expect(profile, isNot(contains('inventory_service.dart')));
      expect(profile, isNot(contains('consumption_service.dart')));
    });
  });

  group('removed code stays removed, shared code stays', () {
    test('nothing in lib calls the removed addSampleItems', () {
      final callers = dartFilesIn('lib')
          .where((f) => f.readAsStringSync().contains('addSampleItems'))
          .map((f) => f.path)
          .toList();
      expect(callers, isEmpty);
    });

    test('demo usage history is still offered on Predictions and Analytics', () {
      final predictions = read('lib/features/predictions/predictions_screen.dart');
      final analytics = read('lib/features/analytics/analytics_screen.dart');
      expect(predictions, contains('addSampleHistory'));
      expect(analytics, contains('addSampleHistory'));
      expect(read('lib/core/services/consumption_service.dart'),
          contains('Future<void> addSampleHistory()'));
    });
  });
}
