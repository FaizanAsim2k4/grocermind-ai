import 'grocery_item.dart';

enum NotificationType {
  lowStock('low_stock'),
  predictionReady('prediction_ready'),
  syncUpdate('sync_update');

  final String key;
  const NotificationType(this.key);

  static NotificationType fromKey(String? k) => NotificationType.values
      .firstWhere((t) => t.key == k, orElse: () => NotificationType.syncUpdate);
}

/// One notification. In a household the same document is shared by everyone,
/// so "read" and "cleared" are tracked per person (readBy / hiddenBy).
class AppNotification {
  final String id;
  final NotificationType type;
  final String message;
  final int createdAt;
  final List<String> readBy;
  final List<String> hiddenBy;

  const AppNotification({
    required this.id,
    required this.type,
    required this.message,
    required this.createdAt,
    this.readBy = const [],
    this.hiddenBy = const [],
  });

  bool isVisibleFor(String uid) => !hiddenBy.contains(uid);
  bool isUnreadFor(String uid) => isVisibleFor(uid) && !readBy.contains(uid);

  AppNotification markedReadBy(String uid) => readBy.contains(uid)
      ? this
      : AppNotification(
          id: id,
          type: type,
          message: message,
          createdAt: createdAt,
          readBy: [...readBy, uid],
          hiddenBy: hiddenBy);

  AppNotification hiddenFrom(String uid) => hiddenBy.contains(uid)
      ? this
      : AppNotification(
          id: id,
          type: type,
          message: message,
          createdAt: createdAt,
          readBy: readBy,
          hiddenBy: [...hiddenBy, uid]);

  Map<String, dynamic> toMap() => {
        'type': type.key,
        'message': message,
        'createdAt': createdAt,
        'readBy': readBy,
        'hiddenBy': hiddenBy,
      };

  factory AppNotification.fromMap(String id, Map<String, dynamic> m) =>
      AppNotification(
        id: id,
        type: NotificationType.fromKey(m['type'] as String?),
        message: (m['message'] ?? '') as String,
        createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
        readBy: List<String>.from((m['readBy'] as List?) ?? const []),
        hiddenBy: List<String>.from((m['hiddenBy'] as List?) ?? const []),
      );
}

List<AppNotification> visibleFor(List<AppNotification> all, String uid) =>
    all.where((n) => n.isVisibleFor(uid)).toList();

int unreadCount(List<AppNotification> all, String uid) =>
    all.where((n) => n.isUnreadFor(uid)).length;

String timeAgo(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  return formatDate(then);
}
