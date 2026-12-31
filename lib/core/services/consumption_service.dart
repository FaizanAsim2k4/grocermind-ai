import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/consumption_event.dart';
import '../../models/grocery_item.dart';

/// Usage history stored in Firestore: users/{uid}/consumption/{eventId}.
/// The inventory service reports every decrease in stock here, and the
/// prediction engine learns from these records.
class ConsumptionService extends ChangeNotifier {
  // Looked up when first used, so a screen test can build the service without Firebase.
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  String? _path;
  bool _pending = false;
  List<ConsumptionEvent> _events = [];
  bool _loading = false;
  String? _error;

  List<ConsumptionEvent> get events => List.unmodifiable(_events);
  bool get loading => _loading;
  String? get error => _error;

  CollectionReference<Map<String, dynamic>>? get _col =>
      _path == null ? null : _db.doc(_path!).collection('consumption');

  /// Does not notify listeners: it runs while widgets are building.
  void attach(String? path, {bool pending = false}) {
    final target = pending ? null : path;
    if (target == _path && pending == _pending) return;
    _sub?.cancel();
    _sub = null;
    _path = target;
    _pending = pending;
    _events = [];
    _error = null;
    _loading = pending || target != null;
    if (target == null) return;

    _sub = _col!
        .orderBy('at', descending: true)
        .limit(1000)
        .snapshots()
        .listen(
      (snap) {
        _events = snap.docs
            .map((d) => ConsumptionEvent.fromMap(d.id, d.data()))
            .toList();
        _loading = false;
        _error = null;
        notifyListeners();
      },
      onError: (Object e) {
        _loading = false;
        _error = 'Could not load your usage history.';
        notifyListeners();
      },
    );
  }

  /// Records that [amount] of [item] was used.
  void log(GroceryItem item, double amount) {
    // A use is never more than the item held, which for an old oversized item can be above 50.
    if (!amount.isFinite || amount <= 0 || amount > maxStoredQuantity) return;
    unawaited(_add({
      'name': item.name,
      'category': item.category.name,
      'quantity': amount,
      'unit': item.unit,
      'at': DateTime.now().millisecondsSinceEpoch,
    }));
  }

  Future<void> _add(Map<String, dynamic> data) async {
    try {
      await _col?.add(data);
    } catch (_) {
      _error = 'Could not save usage history.';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
