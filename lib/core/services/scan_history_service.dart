import 'package:flutter/foundation.dart';

class ScanRecord {
  final int itemsExtracted;
  final bool success;
  final DateTime time;

  const ScanRecord({
    required this.itemsExtracted,
    required this.success,
    required this.time,
  });
}

/// MOCK scan history (in memory), matching the ocr_scans table.
/// With Firebase/Django later, only this file changes.
class ScanHistoryService extends ChangeNotifier {
  final List<ScanRecord> _records = [];

  List<ScanRecord> get records => List.unmodifiable(_records);

  void add(ScanRecord record) {
    _records.insert(0, record);
    notifyListeners();
  }
}
