import 'dart:math' as math;

import '../../models/consumption_event.dart';
import '../../models/grocery_item.dart';

class Prediction {
  final String name;
  final ItemCategory category;
  final String unit;

  /// Expected use over the next 7 days.
  final double weeklyForecast;
  final double currentQuantity;

  /// How much to buy this week (never negative).
  final double toBuy;

  /// 0.0 to 1.0, shown to the user as a percentage.
  final double confidence;

  /// Days until the current stock is used up at the forecast rate.
  final int? daysLeft;
  final int eventCount;

  /// One friendly sentence from the server (Claude). Null for the local model.
  final String? explanation;

  const Prediction({
    required this.name,
    required this.category,
    required this.unit,
    required this.weeklyForecast,
    required this.currentQuantity,
    required this.toBuy,
    required this.confidence,
    required this.daysLeft,
    required this.eventCount,
    this.explanation,
  });
}

class PredictionResult {
  final List<Prediction> predictions;
  final bool insufficientData;
  final String? reason;
  final int historyDays;
  final int eventCount;
  final DateTime generatedAt;
  final String modelVersion;

  const PredictionResult({
    required this.predictions,
    required this.insufficientData,
    required this.reason,
    required this.historyDays,
    required this.eventCount,
    required this.generatedAt,
    required this.modelVersion,
  });

  List<Prediction> get toBuy => predictions.where((p) => p.toBuy > 0).toList();
  List<Prediction> get stocked =>
      predictions.where((p) => p.toBuy <= 0).toList();
}

/// The app only talks to this interface. When the Django/scikit-learn model is
/// ready, a RemotePredictionEngine that calls POST /api/predictions/generate
/// replaces the local one and no screen changes.
abstract class PredictionEngine {
  String get modelVersion;

  PredictionResult predict({
    required List<ConsumptionEvent> events,
    required List<GroceryItem> inventory,
    DateTime? now,
    int guests = 0,
    int householdSize = 1,
  });
}

/// Shown under "Not enough data yet". The hard minimum is [MovingAveragePredictionEngine.minEvents]
/// records over [MovingAveragePredictionEngine.minHistoryDays] days; accuracy needs about four weeks.
const String insufficientDataHelp =
    'Predictions use only your own usage. They need at least ${MovingAveragePredictionEngine.minEvents} '
    'usage records spread over ${MovingAveragePredictionEngine.minHistoryDays} days, and become more '
    'accurate after about 4 weeks (28 days) of normal use. Keep updating your pantry and check again later.';

/// Extra demand from guests: 2 guests in a household of 4 means 1.5x.
double guestFactor(int guests, int householdSize) =>
    1 + math.max(0, guests) / math.max(1, householdSize);

/// Baseline model: weighted moving average of the last four weeks of use, with
/// the newest weeks counting more. Confidence rises with the amount of history
/// and falls when weekly use is erratic.
class MovingAveragePredictionEngine implements PredictionEngine {
  @override
  String get modelVersion => 'moving-average-v1';

  static const int minEvents = 3;
  static const int minHistoryDays = 7;

  @override
  PredictionResult predict({
    required List<ConsumptionEvent> events,
    required List<GroceryItem> inventory,
    DateTime? now,
    int guests = 0,
    int householdSize = 1,
  }) {
    final t = now ?? DateTime.now();
    final factor = guestFactor(guests, householdSize);

    if (events.length < minEvents) {
      return _insufficient(t, events.length, 0,
          'Fewer than $minEvents usage records so far.');
    }
    final earliest =
        events.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b);
    final historyDays = t.difference(earliest).inDays;
    if (historyDays < minHistoryDays) {
      return _insufficient(t, events.length, historyDays,
          'At least $minHistoryDays days of usage history are needed.');
    }

    final groups = <String, List<ConsumptionEvent>>{};
    for (final e in events) {
      groups.putIfAbsent(_key(e.name), () => []).add(e);
    }
    // All pantry rows of one item (the same name can be there twice, in different units).
    final stock = <String, List<GroceryItem>>{};
    for (final i in inventory) {
      stock.putIfAbsent(_key(i.name), () => []).add(i);
    }

    final out = <Prediction>[];
    for (final g in groups.values) {
      final p = _forecast(g, stock[_key(g.first.name)] ?? const [], t, factor);
      if (p != null) out.add(p);
    }
    if (out.isEmpty) {
      return _insufficient(t, events.length, historyDays,
          'No item has been used often enough to forecast yet.');
    }

    out.sort((a, b) {
      final da = a.daysLeft ?? 9999;
      final db = b.daysLeft ?? 9999;
      final byDays = da.compareTo(db);
      return byDays != 0 ? byDays : b.toBuy.compareTo(a.toBuy);
    });

    return PredictionResult(
      predictions: out,
      insufficientData: false,
      reason: null,
      historyDays: historyDays,
      eventCount: events.length,
      generatedAt: t,
      modelVersion: modelVersion,
    );
  }

  PredictionResult _insufficient(
      DateTime t, int events, int historyDays, String reason) {
    return PredictionResult(
      predictions: const [],
      insufficientData: true,
      reason: reason,
      historyDays: historyDays,
      eventCount: events,
      generatedAt: t,
      modelVersion: modelVersion,
    );
  }

  Prediction? _forecast(
      List<ConsumptionEvent> group, List<GroceryItem> items, DateTime now,
      [double factor = 1.0]) {
    if (group.length < 2) return null;

    // Use the unit most recently used for this item. Records in a compatible unit (g for kg,
    // ml for L, pcs for dozen) are converted, not dropped; unrelated units are ignored.
    final latest = group.reduce((a, b) => a.at.isAfter(b.at) ? a : b);
    final unit = latest.unit;
    final ev = <ConsumptionEvent>[];
    for (final e in group) {
      final q = convertQuantity(e.quantity, e.unit, unit);
      if (q == null) continue;
      ev.add(ConsumptionEvent(
          id: e.id, name: e.name, category: e.category, quantity: q, unit: unit, at: e.at));
    }
    if (ev.length < 2) return null;

    final earliest =
        ev.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b);
    final spanDays = now.difference(earliest).inMinutes / 1440.0;
    final weeks = (spanDays / 7).ceil().clamp(1, 4).toInt();

    // Total use per week; index 0 is the most recent 7 days.
    final totals = List<double>.filled(weeks, 0);
    for (final e in ev) {
      final age = now.difference(e.at).inMinutes / 1440.0;
      if (age < 0) continue;
      final idx = math.max(0, (age / 7).ceil() - 1);
      if (idx >= weeks) continue;
      totals[idx] += e.quantity;
    }

    // The oldest week may only be partly covered by history; scale it up.
    if (spanDays < weeks * 7) {
      final covered = spanDays - 7 * (weeks - 1);
      if (covered > 0.5 && covered < 7) {
        totals[weeks - 1] *= math.min(7 / covered, 3.0);
      }
    }

    var weighted = 0.0;
    var weightSum = 0.0;
    for (var i = 0; i < weeks; i++) {
      final w = (weeks - i).toDouble();
      weighted += w * totals[i];
      weightSum += w;
    }
    final forecast = math.max(0.0, weighted / weightSum) * factor;
    if (forecast <= 0) return null;

    final mean = totals.reduce((a, b) => a + b) / weeks;
    var consistency = 0.5;
    if (weeks >= 2 && mean > 0) {
      final variance =
          totals.map((x) => math.pow(x - mean, 2)).reduce((a, b) => a + b) /
              weeks;
      final cv = math.sqrt(variance) / mean;
      consistency = 1 - math.min(cv, 1.0);
    }
    final volume = math.min(ev.length / 8, 1.0);
    final confidence = (0.2 + 0.4 * volume + 0.4 * consistency).clamp(0.2, 0.95);

    // What is in the pantry, in the forecast's unit (500 g counts as 0.5 kg).
    var current = 0.0;
    for (final i in items) {
      final q = convertQuantity(i.quantity, i.unit, unit);
      if (q != null) current += q;
    }
    current = math.max(0.0, current);
    final toBuy = math.max(0.0, _roundUp(unit, forecast - current));
    final dailyRate = forecast / 7;

    return Prediction(
      name: latest.name,
      category: latest.category,
      unit: unit,
      weeklyForecast: forecast,
      currentQuantity: current,
      toBuy: toBuy,
      confidence: confidence.toDouble(),
      daysLeft: (current / dailyRate).floor(),
      eventCount: ev.length,
    );
  }

  /// Round a purchase quantity up to something sensible for its unit.
  static double _roundUp(String unit, double v) {
    if (v <= 0) return 0;
    switch (unit) {
      case 'pcs':
      case 'pack':
      case 'dozen':
        return v.ceilToDouble();
      case 'g':
      case 'ml':
        return (v / 50).ceilToDouble() * 50;
      default:
        return (v * 2).ceilToDouble() / 2;
    }
  }

  static String _key(String name) {
    var k = name.trim().toLowerCase();
    if (k.endsWith('ies') && k.length > 4) {
      k = '${k.substring(0, k.length - 3)}y';
    } else if (k.endsWith('oes') && k.length > 4) {
      k = k.substring(0, k.length - 2);
    } else if (k.endsWith('s') && !k.endsWith('ss') && k.length > 2) {
      k = k.substring(0, k.length - 1);
    }
    return k;
  }
}
