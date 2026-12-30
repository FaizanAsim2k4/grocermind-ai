import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/meal_plan.dart';

/// Meal plans in Firestore: users/{uid}/mealPlans/{planId}. The newest plan is
/// the one shown. Old plans are kept as history.
class MealPlanService extends ChangeNotifier {
  // Looked up when first used, so a screen test can build the service without Firebase.
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;
  String? _path;
  bool _pending = false;
  MealPlan? _plan;
  bool _loading = false;
  String? _error;

  MealPlan? get plan => _plan;
  bool get loading => _loading;
  String? get error => _error;

  CollectionReference<Map<String, dynamic>>? get _col =>
      _path == null ? null : _db.doc(_path!).collection('mealPlans');

  /// Does not notify listeners: it runs while widgets are building.
  void attach(String? path, {bool pending = false}) {
    final target = pending ? null : path;
    if (target == _path && pending == _pending) return;
    _sub?.cancel();
    _sub = null;
    _path = target;
    _pending = pending;
    _plan = null;
    _error = null;
    _loading = pending || target != null;
    if (target == null) return;

    _sub = _col!
        .orderBy('createdAt', descending: true)
        .limit(1)
        .snapshots()
        .listen(
      (snap) {
        _plan = snap.docs.isEmpty
            ? null
            : MealPlan.fromMap(snap.docs.first.id, snap.docs.first.data());
        _loading = false;
        _error = null;
        notifyListeners();
      },
      onError: (Object e) {
        _loading = false;
        _error = 'Could not load your meal plan.';
        notifyListeners();
      },
    );
  }

  /// Shows the plan straight away and saves it in the background (it is queued
  /// while the phone is offline).
  void save(MealPlan plan) {
    final col = _col;
    if (col == null) return;
    final ref = col.doc();
    final now = DateTime.now().millisecondsSinceEpoch;
    _plan = plan.copyWith(id: ref.id, createdAt: now);
    notifyListeners();
    _write(ref.set({...plan.toMap(), 'createdAt': now}));
  }

  /// Replaces one meal in the current plan.
  void swapMeal(DateTime day, MealSlot slot, PlannedMeal meal) {
    final current = _plan;
    final col = _col;
    if (current == null || col == null) return;
    _plan = current.withMeal(day, slot, meal);
    notifyListeners();
    _write(col.doc(current.id).set({
      'planData': {
        dateKey(day): {slot.name: meal.toMap()},
      },
    }, SetOptions(merge: true)));
  }

  void _write(Future<void> op) {
    op.catchError((Object e) {
      _error = 'Could not save your meal plan. Check your connection.';
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
