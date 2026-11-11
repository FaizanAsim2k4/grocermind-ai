import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/models/app_notification.dart';

AppNotification n(String id,
        {List<String> read = const [],
        List<String> hidden = const [],
        NotificationType type = NotificationType.lowStock}) =>
    AppNotification(
        id: id,
        type: type,
        message: 'msg $id',
        createdAt: 0,
        readBy: read,
        hiddenBy: hidden);

void main() {
  group('TC-18: low stock alerts', () {
    test('a new notification is unread for everyone', () {
      final x = n('a');
      expect(x.isUnreadFor('u1'), true);
      expect(x.isUnreadFor('u2'), true);
    });

    test('round trip through a map keeps the type and lists', () {
      final x = n('a', read: ['u1'], hidden: ['u2']);
      final y = AppNotification.fromMap('a', x.toMap());
      expect(y.type, NotificationType.lowStock);
      expect(y.message, 'msg a');
      expect(y.readBy, ['u1']);
      expect(y.hiddenBy, ['u2']);
    });

    test('unknown type falls back to a sync update', () {
      final y = AppNotification.fromMap('a', {'type': 'zzz', 'message': 'm'});
      expect(y.type, NotificationType.syncUpdate);
    });
  });

  group('TC-19: read and clear', () {
    test('reading is per person', () {
      final x = n('a').markedReadBy('u1');
      expect(x.isUnreadFor('u1'), false);
      expect(x.isUnreadFor('u2'), true);
    });

    test('marking read twice does not duplicate', () {
      final x = n('a').markedReadBy('u1').markedReadBy('u1');
      expect(x.readBy, ['u1']);
    });

    test('clearing hides only for that person', () {
      final x = n('a').hiddenFrom('u1');
      expect(x.isVisibleFor('u1'), false);
      expect(x.isVisibleFor('u2'), true);
      expect(x.isUnreadFor('u1'), false);
    });

    test('visibleFor and unreadCount', () {
      final all = [
        n('a'),
        n('b', read: ['u1']),
        n('c', hidden: ['u1']),
      ];
      expect(visibleFor(all, 'u1').map((e) => e.id), ['a', 'b']);
      expect(unreadCount(all, 'u1'), 1);
      expect(unreadCount(all, 'u2'), 3);
    });

    test('clear all leaves an empty list', () {
      final all = [n('a'), n('b')].map((e) => e.hiddenFrom('u1')).toList();
      expect(visibleFor(all, 'u1'), isEmpty);
      expect(unreadCount(all, 'u1'), 0);
    });
  });

  group('timeAgo', () {
    final now = DateTime(2026, 11, 11, 12);
    test('short ranges', () {
      expect(timeAgo(now.subtract(const Duration(seconds: 20)), now), 'Just now');
      expect(timeAgo(now.subtract(const Duration(minutes: 5)), now), '5 min ago');
      expect(timeAgo(now.subtract(const Duration(hours: 3)), now), '3 h ago');
      expect(timeAgo(now.subtract(const Duration(days: 2)), now), '2 d ago');
    });
    test('old dates show the date', () {
      expect(timeAgo(DateTime(2026, 10, 1), now), '01/10/2026');
    });
  });
}
