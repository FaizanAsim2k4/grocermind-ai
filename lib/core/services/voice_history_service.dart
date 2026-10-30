import 'package:flutter/foundation.dart';

class VoiceRecord {
  final String text;
  final List<String> summaries;
  final bool success;
  final DateTime time;

  const VoiceRecord({
    required this.text,
    required this.summaries,
    required this.success,
    required this.time,
  });
}

/// MOCK voice command history (in memory), matching the voice_commands table.
/// With Firebase/Django later, only this file changes.
class VoiceHistoryService extends ChangeNotifier {
  final List<VoiceRecord> _records = [];

  List<VoiceRecord> get records => List.unmodifiable(_records);

  void add(VoiceRecord record) {
    _records.insert(0, record);
    notifyListeners();
  }
}
