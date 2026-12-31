import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/services/inventory_service.dart';
import '../../core/services/voice_history_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/grocery_item.dart';
import 'voice_applier.dart';
import 'voice_parser.dart';

enum _Phase { idle, listening, typing, review, error }

class _Line {
  final ParsedCommand command;
  final String? problem;
  const _Line(this.command, this.problem);
}

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key});

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  final SpeechToText _speech = SpeechToText();
  final TextEditingController _typed = TextEditingController();

  bool _ready = false;
  bool _handled = false;
  double _level = 0;
  _Phase _phase = _Phase.idle;
  String _transcript = '';
  String _error = '';
  List<_Line> _lines = [];
  List<String> _skipped = [];

  @override
  void dispose() {
    _speech.cancel();
    _typed.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- speech

  Future<bool> _ensureReady() async {
    if (_ready) return true;
    try {
      _ready = await _speech.initialize(onError: _onError, onStatus: _onStatus);
    } catch (_) {
      _ready = false;
    }
    return _ready;
  }

  Future<void> _start() async {
    _handled = false;
    setState(() {
      _transcript = '';
      _level = 0;
    });
    if (!await _ensureReady()) {
      _fail('Speech recognition is not available. Allow microphone access '
          'in Settings, or type your command instead.');
      return;
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.listening);
    await _speech.listen(
      onResult: _onResult,
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 3),
      onSoundLevelChange: (l) {
        if (mounted) setState(() => _level = l);
      },
    );
  }

  Future<void> _stop() async {
    await _speech.stop();
    await Future.delayed(const Duration(milliseconds: 300));
    if (mounted && _phase == _Phase.listening) _finishListening();
  }

  void _onResult(SpeechRecognitionResult r) {
    if (!mounted) return;
    setState(() => _transcript = r.recognizedWords);
    if (r.finalResult) _process(_transcript);
  }

  void _onStatus(String status) {
    if (status == 'done' || status == 'notListening') {
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted && _phase == _Phase.listening) _finishListening();
      });
    }
  }

  void _onError(SpeechRecognitionError e) {
    if (!mounted || _phase != _Phase.listening) return;
    if (_transcript.trim().isNotEmpty) {
      _process(_transcript);
      return;
    }
    if (e.errorMsg == 'error_no_match' || e.errorMsg == 'error_speech_timeout') {
      _fail('I did not catch that. Tap the mic and speak clearly.');
    } else if (e.errorMsg == 'error_permission') {
      _fail('Microphone permission is needed. Allow it in Settings.');
    } else {
      _fail('Speech recognition problem (${e.errorMsg}). '
          'You can type your command instead.');
    }
  }

  void _finishListening() {
    if (_handled) return;
    if (_transcript.trim().isEmpty) {
      _fail('I did not hear anything. Tap the mic and try again.');
    } else {
      _process(_transcript);
    }
  }

  // ------------------------------------------------------------ processing

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _error = message;
    });
  }

  void _process(String text) {
    if (_handled || text.trim().isEmpty) return;
    _handled = true;
    _speech.stop();

    final inv = context.read<InventoryService>();
    final result = VoiceCommandParser.parse(text);
    // Each line is checked in order, so a sentence that adds more new items than there are free
    // pantry slots marks the extra ones with the reason.
    final problems = VoiceApplier.problemsFor(inv, result.commands);
    final lines = [
      for (var i = 0; i < result.commands.length; i++)
        _Line(result.commands[i], problems[i]),
    ];

    if (lines.isEmpty) {
      // TC-11: unrecognised speech changes nothing and shows an error.
      context.read<VoiceHistoryService>().add(VoiceRecord(
            text: text,
            summaries: const [],
            success: false,
            time: DateTime.now(),
          ));
      setState(() {
        _transcript = text;
        _phase = _Phase.error;
        _error = 'Unable to parse command';
      });
      return;
    }

    setState(() {
      _transcript = text;
      _lines = lines;
      _skipped = result.skipped;
      _phase = _Phase.review;
    });
  }

  void _confirm() {
    final inv = context.read<InventoryService>();
    final history = context.read<VoiceHistoryService>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = _lines.where((l) => l.problem == null).toList();

    var full = 0, capped = 0;
    for (final l in ok) {
      final r = VoiceApplier.apply(inv, l.command);
      if (r.pantryFull) full++;
      if (r.capped) capped++;
    }
    final applied = ok.length - full;
    history.add(VoiceRecord(
      text: _transcript,
      summaries: ok.map((l) => l.command.summary).toList(),
      success: applied > 0,
      time: DateTime.now(),
    ));
    messenger.showSnackBar(SnackBar(
      content: Text([
        applied == 1 ? '1 change applied' : '$applied changes applied',
        if (full > 0) pantryFullMessage,
        if (capped > 0) 'Some quantities were limited to the most one item can hold.',
      ].join(' ')),
    ));
    context.pop();
  }

  void _reset() {
    _speech.cancel();
    setState(() {
      _phase = _Phase.idle;
      _transcript = '';
      _lines = [];
      _skipped = [];
      _handled = false;
    });
  }

  void _showHistory() {
    final records = context.read<VoiceHistoryService>().records;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        if (records.isEmpty) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 40),
            child: Text('No voice commands yet.'),
          );
        }
        return ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          itemCount: records.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final r = records[i];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                r.success ? Icons.check_circle_outline : Icons.error_outline,
                color: r.success ? AppColors.basil : AppColors.tomato,
              ),
              title: Text('"${r.text}"'),
              subtitle: Text(r.success ? r.summaries.join(', ') : 'Not understood'),
              trailing: Text(TimeOfDay.fromDateTime(r.time).format(sheetContext)),
            );
          },
        );
      },
    );
  }

  // -------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice input'),
        actions: [
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history),
            onPressed: _showHistory,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_phase) {
      case _Phase.idle:
      case _Phase.listening:
        return _buildListen();
      case _Phase.typing:
        return _buildTyping();
      case _Phase.review:
        return _buildReview();
      case _Phase.error:
        return _buildError();
    }
  }

  Widget _transcriptCard(String text, {Widget? trailing}) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 72),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildListen() {
    final listening = _phase == _Phase.listening;
    final lvl = _level < 0 ? 0.0 : (_level > 10 ? 10.0 : _level);
    final ring = 96.0 + lvl * 6;

    return Column(
      children: [
        const SizedBox(height: 8),
        Text(listening ? 'Listening...' : 'Tap the mic and speak',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          listening
              ? 'Say your command naturally.'
              : 'Add, remove or update items by voice.',
          style: Theme.of(context).textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const Spacer(),
        SizedBox(
          width: 200,
          height: 200,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: ring + 40,
                height: ring + 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.mint.withValues(alpha: listening ? 0.9 : 0.0),
                ),
              ),
              Material(
                color: listening ? AppColors.tomato : AppColors.basil,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: listening ? _stop : _start,
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: Icon(listening ? Icons.stop_rounded : Icons.mic,
                        color: Colors.white, size: 44),
                  ),
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        if (listening)
          _transcriptCard(_transcript.isEmpty ? '...' : _transcript)
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.mint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Try saying', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final ex in const [
                  '"Add 2 kg of sugar"',
                  '"Add 1 litre milk and 12 eggs"',
                  '"Update rice to 3 kg"',
                  '"Remove bread"',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(ex, style: Theme.of(context).textTheme.bodyMedium),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () {
            _speech.cancel();
            setState(() => _phase = _Phase.typing);
          },
          child: const Text('Type a command instead'),
        ),
      ],
    );
  }

  Widget _buildTyping() {
    return ListView(
      children: [
        Text('Type your command', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        TextField(
          controller: _typed,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. Add 2 kg of sugar'),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            _handled = false;
            _process(_typed.text.trim());
          },
          child: const Text('Check command'),
        ),
        TextButton(
          onPressed: _reset,
          child: const Text('Use the microphone'),
        ),
      ],
    );
  }

  Widget _buildReview() {
    final canConfirm = _lines.any((l) => l.problem == null);
    final applicable = _lines.where((l) => l.problem == null).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _transcriptCard(
          '"$_transcript"',
          trailing: IconButton(
            tooltip: 'Edit text',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () {
              _typed.text = _transcript;
              setState(() => _phase = _Phase.typing);
            },
          ),
        ),
        const SizedBox(height: 20),
        Text('Here is what I understood',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            children: [
              for (final l in _lines) ...[
                _lineTile(l),
                const SizedBox(height: 10),
              ],
              if (_skipped.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Could not understand: ${_skipped.join(', ')}',
                    style: const TextStyle(color: AppColors.tomato),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: canConfirm ? _confirm : null,
          child: Text(applicable == 1 ? 'Confirm 1 change' : 'Confirm $applicable changes'),
        ),
        TextButton(
          onPressed: _reset,
          child: const Text('Cancel and try again'),
        ),
      ],
    );
  }

  Widget _lineTile(_Line l) {
    final c = l.command;
    final icon = switch (c.action) {
      VoiceAction.add => Icons.add_circle_outline,
      VoiceAction.remove => Icons.remove_circle_outline,
      VoiceAction.update => Icons.edit_outlined,
    };
    final color = l.problem != null
        ? AppColors.muted
        : (c.action == VoiceAction.remove ? AppColors.tomato : AppColors.basil);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.summary, style: Theme.of(context).textTheme.titleMedium),
                if (c.action == VoiceAction.add)
                  Text(c.category.label,
                      style: Theme.of(context).textTheme.bodyMedium),
                if (l.problem != null)
                  Text(l.problem!,
                      style: const TextStyle(color: AppColors.tomato)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: const Color(0xFFFCE9E4),
            borderRadius: BorderRadius.circular(22),
          ),
          child: const Icon(Icons.mic_off_outlined,
              size: 36, color: AppColors.tomato),
        ),
        const SizedBox(height: 20),
        Text(_error,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        if (_transcript.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('I heard: "$_transcript"',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium),
        ],
        const SizedBox(height: 8),
        Text('Try something like "Add 2 kg of sugar".',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 28),
        FilledButton(onPressed: _reset, child: const Text('Try again')),
        TextButton(
          onPressed: () {
            _typed.text = _transcript;
            setState(() => _phase = _Phase.typing);
          },
          child: const Text('Type a command instead'),
        ),
      ],
    );
  }
}
