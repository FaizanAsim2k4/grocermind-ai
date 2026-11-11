import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/grocery_item.dart';

/// Inventory stored in Cloud Firestore, one collection per user:
///   users/{uid}/inventory/{itemId}
///
/// The public API is the same as the old in-memory version, so the screens,
/// the voice commands and the receipt scanner did not need to change.
/// Changes show up in the UI immediately (optimistic update) and are written to
/// Firestore, which also queues writes while the phone is offline.
class InventoryService extends ChangeNotifier {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  String? _path;
  bool _pending = false;
  List<GroceryItem> _items = [];
  bool _loading = false;
  String? _error;

  /// Called when an update lowers an item's quantity, so the usage history
  /// can learn from it. Wired up in main.dart.
  void Function(GroceryItem item, double amount)? onConsumed;

  /// Called when an item becomes low or drops further while low.
  void Function(GroceryItem item)? onLowStock;

  List<GroceryItem> get items => List.unmodifiable(_items);
  bool get loading => _loading;
  String? get error => _error;

  List<GroceryItem> get lowStockItems =>
      _items.where((i) => i.isLowStock).toList();

  List<GroceryItem> get attentionItems => _items
      .where((i) => i.isLowStock || i.isExpired || i.expiresSoon)
      .toList();

  CollectionReference<Map<String, dynamic>>? get _col =>
      _path == null ? null : _db.doc(_path!).collection('inventory');

  /// [path] is users/{uid} or groups/{gid}; [pending] means we do not know yet
  /// which one applies. Does not notify listeners, because it runs while
  /// widgets are building; the snapshot listener does.
  void attach(String? path, {bool pending = false}) {
    final target = pending ? null : path;
    if (target == _path && pending == _pending) return;
    _sub?.cancel();
    _sub = null;
    _path = target;
    _pending = pending;
    _items = [];
    _error = null;
    _loading = pending || target != null;
    if (target == null) return;

    _sub = _col!.orderBy('createdAt', descending: true).snapshots().listen(
      (snap) {
        _items =
            snap.docs.map((d) => GroceryItem.fromMap(d.id, d.data())).toList();
        _loading = false;
        _error = null;
        notifyListeners();
      },
      onError: (Object e) {
        _loading = false;
        _error = 'Could not load your pantry. Check your connection.';
        notifyListeners();
      },
    );
  }

  GroceryItem? byId(String id) {
    for (final i in _items) {
      if (i.id == id) return i;
    }
    return null;
  }

  /// Case-insensitive lookup that also matches simple plurals
  /// ("egg" finds "Eggs").
  GroceryItem? byName(String name) {
    final key = _nameKey(name);
    for (final i in _items) {
      if (_nameKey(i.name) == key) return i;
    }
    return null;
  }

  static String _nameKey(String s) {
    var k = s.trim().toLowerCase();
    if (k.endsWith('ies') && k.length > 4) {
      k = '${k.substring(0, k.length - 3)}y';
    } else if (k.endsWith('oes') && k.length > 4) {
      k = k.substring(0, k.length - 2);
    } else if (k.endsWith('s') && !k.endsWith('ss') && k.length > 2) {
      k = k.substring(0, k.length - 1);
    }
    return k;
  }

  String newId() =>
      _col?.doc().id ?? DateTime.now().microsecondsSinceEpoch.toString();

  GroceryItem _copy(GroceryItem i, {int? createdAt}) => GroceryItem(
        id: i.id,
        name: i.name,
        category: i.category,
        quantity: i.quantity,
        unit: i.unit,
        lowStockThreshold: i.lowStockThreshold,
        expiryDate: i.expiryDate,
        createdAt: createdAt ?? i.createdAt,
      );

  void _write(Future<void>? op) {
    op?.catchError((Object e) {
      _error = 'Could not save your changes. Check your connection.';
      notifyListeners();
    });
  }

  void add(GroceryItem item) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _items = [_copy(item, createdAt: now), ..._items];
    notifyListeners();
    _write(_col?.doc(item.id).set({...item.toMap(), 'createdAt': now}));
    if (item.isLowStock) onLowStock?.call(item);
  }

  void update(GroceryItem item) {
    final index = _items.indexWhere((i) => i.id == item.id);
    if (index == -1) return;
    final before = _items[index];
    final list = [..._items];
    list[index] = _copy(item, createdAt: _items[index].createdAt);
    _items = list;
    notifyListeners();
    final used = before.quantity - item.quantity;
    if (used > 0 && before.unit == item.unit) onConsumed?.call(before, used);
    if (item.isLowStock &&
        (!before.isLowStock || item.quantity < before.quantity)) {
      onLowStock?.call(item);
    }
    // merge keeps createdAt; the explicit null clears a removed expiry date.
    _write(_col?.doc(item.id).set(item.toMap(), SetOptions(merge: true)));
  }

  /// Returns the index the item had, so it can be restored (undo).
  int remove(String id) {
    final index = _items.indexWhere((i) => i.id == id);
    if (index == -1) return 0;
    final list = [..._items]..removeAt(index);
    _items = list;
    notifyListeners();
    _write(_col?.doc(id).delete());
    return index;
  }

  void restore(GroceryItem item, int index) {
    final created = item.createdAt ?? DateTime.now().millisecondsSinceEpoch;
    final list = [..._items];
    list.insert(index.clamp(0, list.length), _copy(item, createdAt: created));
    _items = list;
    notifyListeners();
    _write(_col?.doc(item.id).set({...item.toMap(), 'createdAt': created}));
  }

  /// Adds a few demo items (handy for presentations and testing).
  Future<void> addSampleItems() async {
    final col = _col;
    if (col == null) return;
    final now = DateTime.now();
    DateTime inDays(int d) => now.add(Duration(days: d));

    final samples = <GroceryItem>[
      GroceryItem(
          id: '', name: 'Milk', category: ItemCategory.dairy,
          quantity: 1, unit: 'L', lowStockThreshold: 2, expiryDate: inDays(2)),
      GroceryItem(
          id: '', name: 'Eggs', category: ItemCategory.dairy,
          quantity: 12, unit: 'pcs', lowStockThreshold: 6, expiryDate: inDays(10)),
      GroceryItem(
          id: '', name: 'Basmati rice', category: ItemCategory.pantry,
          quantity: 5, unit: 'kg', lowStockThreshold: 1),
      GroceryItem(
          id: '', name: 'Tomatoes', category: ItemCategory.produce,
          quantity: 0.5, unit: 'kg', lowStockThreshold: 1, expiryDate: inDays(1)),
      GroceryItem(
          id: '', name: 'Bread', category: ItemCategory.bakery,
          quantity: 1, unit: 'pack', lowStockThreshold: 1, expiryDate: inDays(-1)),
    ];

    final batch = _db.batch();
    var stamp = now.millisecondsSinceEpoch;
    for (final s in samples) {
      batch.set(col.doc(), {...s.toMap(), 'createdAt': stamp});
      stamp -= 1000;
    }
    try {
      await batch.commit();
    } catch (_) {
      _error = 'Could not add the sample items. Check your connection.';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
