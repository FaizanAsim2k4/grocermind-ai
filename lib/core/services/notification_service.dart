import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/app_notification.dart';
import '../../models/grocery_item.dart';

/// In-app notifications: {space}/notifications/{id}, where the space is the
/// user's own (users/{uid}) or the household's (groups/{gid}).
class NotificationService extends ChangeNotifier {
  // Looked up when first used, so a screen test can build the service without Firebase.
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  String? _path;
  String? _uid;
  List<AppNotification> _all = [];

  List<AppNotification> get items =>
      _uid == null ? const [] : visibleFor(_all, _uid!);
  int get unread => _uid == null ? 0 : unreadCount(_all, _uid!);

  CollectionReference<Map<String, dynamic>>? get _col =>
      _path == null ? null : _db.doc(_path!).collection('notifications');

  /// Does not notify listeners: it runs while widgets are building.
  void attach(String? path, String? uid, {bool pending = false}) {
    final target = (pending || uid == null) ? null : path;
    if (target == _path && uid == _uid) return;
    _sub?.cancel();
    _sub = null;
    _path = target;
    _uid = uid;
    _all = [];
    if (target == null) return;

    _sub = _col!
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .listen((snap) {
      _all = snap.docs
          .map((d) => AppNotification.fromMap(d.id, d.data()))
          .toList();
      notifyListeners();
    }, onError: (Object e) {
      notifyListeners();
    });
  }

  Future<void> markRead(String id) async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await _col?.doc(id).update({
        'readBy': FieldValue.arrayUnion([uid]),
      });
    } catch (_) {}
  }

  Future<void> markAllRead() async {
    final uid = _uid;
    final col = _col;
    if (uid == null || col == null) return;
    final batch = _db.batch();
    var n = 0;
    for (final x in _all.where((x) => x.isUnreadFor(uid))) {
      batch.update(col.doc(x.id), {
        'readBy': FieldValue.arrayUnion([uid]),
      });
      n++;
    }
    if (n == 0) return;
    try {
      await batch.commit();
    } catch (_) {}
  }

  /// Hides every notification for this person only; others keep theirs.
  Future<void> clearAll() async {
    final uid = _uid;
    final col = _col;
    if (uid == null || col == null) return;
    final batch = _db.batch();
    var n = 0;
    for (final x in _all.where((x) => x.isVisibleFor(uid))) {
      batch.update(col.doc(x.id), {
        'hiddenBy': FieldValue.arrayUnion([uid]),
      });
      n++;
    }
    if (n == 0) return;
    try {
      await batch.commit();
    } catch (_) {}
  }

  /// Creates a notification. With an [id], it is created only once.
  Future<void> notify(NotificationType type, String message,
      {String? id}) async {
    final col = _col;
    if (col == null) return;
    try {
      final ref = id == null ? col.doc() : col.doc(id);
      if (id != null && (await ref.get()).exists) return;
      await ref.set({
        'type': type.key,
        'message': message,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'readBy': <String>[],
        'hiddenBy': <String>[],
      });
    } catch (_) {}
  }

  /// At most one low-stock alert per item per day.
  void lowStock(GroceryItem item) {
    final d = DateTime.now();
    final day =
        '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    unawaited(notify(
      NotificationType.lowStock,
      '${item.name} is running low (${formatQty(item.quantity)} ${item.unit} left)',
      id: 'low_${item.id}_$day',
    ));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
