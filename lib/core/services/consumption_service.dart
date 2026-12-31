import 'dart:async';
import 'dart:math' as math;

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

  /// Adds six weeks of realistic usage (milk, eggs, rice, tomatoes, bread), so the
  /// predictions and analytics screens can be demonstrated straight away. Used by
  /// the "Load demo history" links on those two screens.
  Future<void> addSampleHistory() async {
    final col = _col;
    if (col == null) return;
    final rnd = math.Random(7);
    final now = DateTime.now();

    // name, category, unit, use every N days, typical amount
    final plan = <(String, ItemCategory, String, int, double)>[
      ('Milk', ItemCategory.dairy, 'L', 1, 1.0),
      ('Eggs', ItemCategory.dairy, 'pcs', 2, 3.0),
      ('Basmati rice', ItemCategory.pantry, 'kg', 3, 0.5),
      ('Tomatoes', ItemCategory.produce, 'kg', 3, 0.5),
      ('Bread', ItemCategory.bakery, 'pack', 2, 1.0),
    ];

    final batch = _db.batch();
    for (var d = 42; d >= 1; d--) {
      for (final p in plan) {
        if (d % p.$4 != 0) continue;
        var q = p.$5 * (0.8 + 0.4 * rnd.nextDouble());
        q = (p.$3 == 'pcs' || p.$3 == 'pack')
            ? math.max(1, q.roundToDouble())
            : (q * 20).round() / 20;
        batch.set(col.doc(), {
          'name': p.$1,
          'category': p.$2.name,
          'quantity': q,
          'unit': p.$3,
          'at': now
              .subtract(Duration(days: d, hours: rnd.nextInt(12)))
              .millisecondsSinceEpoch,
        });
      }
    }
    try {
      await batch.commit();
    } catch (_) {
      _error = 'Could not add the demo history.';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
