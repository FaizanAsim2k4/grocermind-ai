import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/consumption_service.dart';
import '../../core/services/household_service.dart';
import '../../core/services/inventory_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/api_client.dart';
import '../../core/services/remote_ai.dart';
import '../../core/theme/app_theme.dart';
import '../../models/app_notification.dart';
import '../../models/grocery_item.dart';
import '../voice/voice_applier.dart';
import '../voice/voice_parser.dart';
import 'prediction_engine.dart';

class PredictionsScreen extends StatefulWidget {
  const PredictionsScreen({super.key});

  @override
  State<PredictionsScreen> createState() => _PredictionsScreenState();
}

class _PredictionsScreenState extends State<PredictionsScreen> {
  /// On-phone model, used whenever the server cannot be reached.
  final PredictionEngine _engine = MovingAveragePredictionEngine();
  final RemoteAi _remote = RemoteAi();
  PredictionResult? _result;
  bool _busy = false;

  int _guests = 0;

  Future<void> _generate({bool announce = false}) async {
    if (_busy) return;
    final events = context.read<ConsumptionService>().events;
    final items = context.read<InventoryService>().items;
    final notes = context.read<NotificationService>();
    final size = context.read<HouseholdService>().householdSize;
    setState(() => _busy = true);

    PredictionResult result;
    try {
      result = await _remote.predict(
        events: events,
        inventory: items,
        guests: _guests,
        householdSize: size,
      );
    } catch (e) {
      // Server offline, not configured or rate limited: use the phone model.
      if (e is BackendUnavailable && e.worthMentioning && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      result = _engine.predict(
        events: events,
        inventory: items,
        guests: _guests,
        householdSize: size,
      );
    }
    if (!mounted) return;
    setState(() {
      _result = result;
      _busy = false;
    });
    if (announce && !result.insufficientData) {
      notes.notify(
        NotificationType.predictionReady,
        result.toBuy.isEmpty
            ? 'Your weekly forecast is ready. You are well stocked.'
            : 'Your weekly forecast is ready: ${result.toBuy.length} '
                'item${result.toBuy.length == 1 ? '' : 's'} to buy.',
      );
    }
  }

  void _setGuests(int g) {
    final v = g.clamp(0, 20);
    if (v == _guests) return;
    setState(() => _guests = v);
    final r = _result;
    if (r != null && !r.insufficientData) _generate();
  }

  Widget _guestCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          const Icon(Icons.people_outline, color: AppColors.basil),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Guests this week',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          IconButton(
            tooltip: 'Fewer guests',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: _guests == 0 ? null : () => _setGuests(_guests - 1),
          ),
          SizedBox(
            width: 28,
            child: Text('$_guests',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          IconButton(
            tooltip: 'More guests',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _setGuests(_guests + 1),
          ),
        ],
      ),
    );
  }

  void _bought(Prediction p) {
    final inv = context.read<InventoryService>();
    final messenger = ScaffoldMessenger.of(context);
    final result = VoiceApplier.apply(
      inv,
      ParsedCommand(
        action: VoiceAction.add,
        name: p.name,
        quantity: p.toBuy,
        unit: p.unit,
        unitGiven: true,
        category: p.category,
      ),
    );
    messenger.showSnackBar(SnackBar(
      content: Text(result.pantryFull
          ? pantryFullMessage
          : result.capped
              ? '${p.name} is now at the most one item can hold.'
              : 'Added ${formatQty(p.toBuy)} ${p.unit} of ${p.name}'),
    ));
    _generate(); // the item is now stocked, so the list updates
  }

  Future<void> _loadDemo() async {
    final messenger = ScaffoldMessenger.of(context);
    await context.read<ConsumptionService>().addSampleHistory();
    messenger.showSnackBar(
      const SnackBar(content: Text('Demo usage history added.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usage = context.watch<ConsumptionService>();

    return Scaffold(
      appBar: AppBar(title: const Text('Predictions')),
      body: SafeArea(
        child: usage.loading
            ? const Center(child: CircularProgressIndicator())
            : _body(usage),
      ),
    );
  }

  Widget _body(ConsumptionService usage) {
    final result = _result;
    if (result == null) return _intro(usage);
    if (result.insufficientData) return _insufficient(result);
    return _list(result);
  }

  Widget _intro(ConsumptionService usage) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 8),
        Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: AppColors.mint,
              borderRadius: BorderRadius.circular(26),
            ),
            child: const Icon(Icons.trending_up,
                size: 44, color: AppColors.basil),
          ),
        ),
        const SizedBox(height: 20),
        Text("Predict next week's groceries",
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'We look at how much of each item you used in recent weeks and '
          'suggest what to buy.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Text(
          usage.events.isEmpty
              ? 'No usage recorded yet.'
              : '${usage.events.length} usage records so far.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        _guestCard(),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : () => _generate(announce: true),
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_graph),
          label: Text(_busy ? 'Working it out...' : 'Generate predictions'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _loadDemo,
          child: const Text('Load demo usage history'),
        ),
      ],
    );
  }

  Widget _insufficient(PredictionResult r) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 24),
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: const Color(0xFFFCE9E4),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(Icons.hourglass_empty,
                size: 36, color: AppColors.tomato),
          ),
        ),
        const SizedBox(height: 20),
        Text('Not enough data to generate predictions',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (r.reason != null)
          Text(r.reason!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 6),
        Text(
          'Keep updating your pantry for about a week, or load demo history '
          'to see how predictions look.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _loadDemo, child: const Text('Load demo history')),
        TextButton(onPressed: _generate, child: const Text('Check again')),
      ],
    );
  }

  Widget _list(PredictionResult r) {
    final toBuy = r.toBuy;
    final stocked = r.stocked;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text("Next week's shopping list",
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: () => _generate(announce: true),
            ),
          ],
        ),
        Text(
          'Based on ${r.eventCount} usage records over ${r.historyDays} days  ·  '
          'model ${r.modelVersion}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        _guestCard(),
        const SizedBox(height: 16),
        if (toBuy.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.mint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text('You have enough of everything for next week.',
                style: Theme.of(context).textTheme.titleMedium),
          )
        else
          for (final p in toBuy) ...[
            _tile(p),
            const SizedBox(height: 10),
          ],
        if (stocked.isNotEmpty) ...[
          const SizedBox(height: 8),
          ExpansionTile(
            title: Text('Well stocked (${stocked.length})'),
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            children: [
              for (final p in stocked) ...[
                _tile(p, showBuy: false),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _tile(Prediction p, {bool showBuy = true}) {
    final pct = (p.confidence * 100).round();
    final confColor = p.confidence >= 0.7
        ? AppColors.basil
        : (p.confidence >= 0.45 ? const Color(0xFFB26A00) : AppColors.tomato);
    final runOut = p.daysLeft == null
        ? null
        : (p.daysLeft! <= 0
            ? 'Runs out today'
            : 'Lasts about ${p.daysLeft} ${p.daysLeft == 1 ? 'day' : 'days'}');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.mint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(p.category.icon, color: AppColors.basil),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      'Uses about ${formatQty(double.parse(p.weeklyForecast.toStringAsFixed(1)))} ${p.unit} a week  ·  you have ${formatQty(p.currentQuantity)}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (p.explanation != null) ...[
                      const SizedBox(height: 4),
                      Text(p.explanation!,
                          style: Theme.of(context).textTheme.bodyMedium),
                    ],
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: confColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('$pct%',
                    style: TextStyle(
                        fontWeight: FontWeight.w800, color: confColor)),
              ),
            ],
          ),
          if (showBuy || runOut != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    showBuy
                        ? 'Buy ${formatQty(p.toBuy)} ${p.unit}'
                            '${runOut == null ? '' : '  ·  $runOut'}'
                        : runOut ?? '',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: showBuy ? AppColors.ink : AppColors.muted,
                    ),
                  ),
                ),
                if (showBuy)
                  OutlinedButton(
                    onPressed: () => _bought(p),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.basil,
                      side: const BorderSide(color: AppColors.line),
                    ),
                    child: const Text('Bought'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
