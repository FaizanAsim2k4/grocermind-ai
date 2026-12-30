import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/services/household_service.dart';
import '../../core/services/inventory_service.dart';
import '../../core/services/meal_plan_service.dart';
import '../../core/services/api_client.dart';
import '../../core/services/remote_ai.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/skeleton.dart';
import '../../models/meal_plan.dart';
import 'meal_plan_engine.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

IconData _slotIcon(MealSlot s) {
  switch (s) {
    case MealSlot.breakfast:
      return Icons.free_breakfast_outlined;
    case MealSlot.lunch:
      return Icons.lunch_dining_outlined;
    case MealSlot.dinner:
      return Icons.dinner_dining_outlined;
  }
}

class MealPlannerScreen extends StatefulWidget {
  const MealPlannerScreen({super.key});

  @override
  State<MealPlannerScreen> createState() => _MealPlannerScreenState();
}

class _MealPlannerScreenState extends State<MealPlannerScreen> {
  /// On-phone planner, used whenever the server cannot be reached.
  final MealPlanEngine _engine = MealPlanEngine();
  final RemoteAi _remote = RemoteAi();
  bool _busy = false;
  String _notes = '';
  DateTime? _selected;
  Diet _diet = Diet.everything;
  bool _expiringFirst = true;
  String? _error;

  // ------------------------------------------------------------- actions

  Future<void> _generate() async {
    if (_busy) return;
    final items = context.read<InventoryService>().items;
    final service = context.read<MealPlanService>();
    final size = context.read<HouseholdService>().householdSize;
    final messenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    setState(() => _busy = true);

    MealPlanResult result;
    try {
      result = await _remote.mealPlan(
        inventory: items,
        start: start,
        diet: _diet,
        preferExpiring: _expiringFirst,
        notes: _notes,
        householdSize: size,
      );
    } catch (e) {
      // Server offline, not configured or rate limited: use the phone planner.
      if (e is BackendUnavailable && e.worthMentioning && mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
      result = _engine.generate(
        inventory: items,
        start: start,
        diet: _diet,
        preferExpiring: _expiringFirst,
        seed: now.millisecondsSinceEpoch,
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);

    if (result.plan == null) {
      // TC-17: nothing to cook with.
      setState(() => _error = result.error);
      if (service.plan != null) {
        messenger.showSnackBar(SnackBar(content: Text(result.error!)));
      }
      return;
    }
    service.save(result.plan!);
    setState(() {
      _error = null;
      _selected = result.plan!.start;
    });
  }

  Future<void> _preferences() async {
    var diet = _diet;
    var expiring = _expiringFirst;
    final notesField = TextEditingController(text: _notes);
    final go = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Meal preferences',
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<Diet>(
                  segments: const [
                    ButtonSegment(
                        value: Diet.everything, label: Text('Everything')),
                    ButtonSegment(
                        value: Diet.vegetarian, label: Text('Vegetarian')),
                  ],
                  selected: {diet},
                  onSelectionChanged: (s) => setSheet(() => diet = s.first),
                ),
              ),
              const SizedBox(height: 4),
              Text('Vegetarian includes eggs and dairy.',
                  style: Theme.of(ctx).textTheme.bodyMedium),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use items that expire soon first'),
                value: expiring,
                onChanged: (v) => setSheet(() => expiring = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notesField,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Anything else? (optional)',
                  hintText: 'e.g. no spicy food, quick dinners',
                  helperText: 'Used when the AI planner is available.',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Generate plan'),
              ),
            ],
          ),
        ),
      ),
    );
    if (go == true) {
      setState(() {
        _diet = diet;
        _expiringFirst = expiring;
        _notes = notesField.text.trim();
      });
      _generate();
    }
  }

  Future<void> _swap(MealPlan plan, DateTime day, MealSlot slot) async {
    final inv = context.read<InventoryService>().items;
    final service = context.read<MealPlanService>();
    final diet = Diet.values.firstWhere(
      (d) => d.name == plan.diet,
      orElse: () => Diet.everything,
    );

    final options = [
      for (final r in _engine.recipesFor(slot, diet)) _engine.describe(r, inv),
    ]..sort((a, b) => a.missing.length.compareTo(b.missing.length));

    final chosen = await showModalBottomSheet<PlannedMeal>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text('Choose ${slot.label.toLowerCase()}',
                  style: Theme.of(ctx).textTheme.titleLarge),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                itemCount: options.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final o = options[i];
                  return Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: AppColors.line),
                    ),
                    child: ListTile(
                      title: Text(o.title),
                      subtitle: Text(o.missing.isEmpty
                          ? 'You have everything'
                          : 'Need: ${o.missing.join(', ')}'),
                      onTap: () => Navigator.of(ctx).pop(o),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null) service.swapMeal(day, slot, chosen);
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final service = context.watch<MealPlanService>();
    final plan = service.plan;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meal planner'),
        actions: [
          if (plan != null)
            IconButton(
              tooltip: 'New plan',
              icon: const Icon(Icons.tune),
              onPressed: _preferences,
            ),
        ],
      ),
      body: SafeArea(
        child: FadeSwitcher(
          child: service.loading
              ? const SkeletonMealPage(key: ValueKey('loading'))
              : KeyedSubtree(
                  key: ValueKey(plan == null ? 'intro' : 'plan'),
                  child: plan == null ? _intro() : _planView(plan),
                ),
        ),
      ),
    );
  }

  Widget _intro() {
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
            child: const Icon(Icons.restaurant_menu,
                size: 44, color: AppColors.basil),
          ),
        ),
        const SizedBox(height: 20),
        Text('Plan your week',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'We build a 7-day plan with breakfast, lunch and dinner from what '
          'you have in your pantry.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        if (_error != null) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFFCE9E4),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_error!, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text('Add some groceries to your pantry first, then try again.',
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => context.go('/inventory'),
                  child: const Text('Go to inventory'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        FilledButton.icon(
          onPressed: _busy ? null : _generate,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome),
          label: Text(_busy ? 'Planning your week...' : 'Generate 7-day plan'),
        ),
        TextButton(
          onPressed: _preferences,
          child: const Text('Set preferences first'),
        ),
      ],
    );
  }

  Widget _planView(MealPlan plan) {
    final dates = plan.dates;
    final selected = _selected != null && dates.contains(_selected)
        ? _selected!
        : _defaultDay(dates);
    final shopping = plan.shoppingList.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          // Wrap, not Row: with a large font the button moves to the next line.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${dates.first.day}/${dates.first.month} to ${dates.last.day}/${dates.last.month}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton.icon(
                onPressed: _busy ? null : _generate,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Regenerate'),
              ),
            ],
          ),
        ),
        // One row of day chips that scrolls sideways: the layout never
        // overflows on a small screen.
        SizedBox(
          // Taller when the person uses a large font, so the date is not cut off.
          height: 68 * MediaQuery.textScalerOf(context).scale(14) / 14,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: dates.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => _dayChip(dates[i], dates[i] == selected),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              for (final slot in MealSlot.values) ...[
                _mealCard(plan, selected, slot),
                const SizedBox(height: 12),
              ],
              if (shopping.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('To buy for this plan',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in shopping)
                      Chip(
                        label: Text(
                            e.value > 1 ? '${e.key} ×${e.value}' : e.key),
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: AppColors.line),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  DateTime _defaultDay(List<DateTime> dates) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return dates.contains(today) ? today : dates.first;
  }

  Widget _dayChip(DateTime d, bool selected) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _selected = d),
      child: Container(
        width: 56,
        decoration: BoxDecoration(
          color: selected ? AppColors.basil : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? AppColors.basil : AppColors.line),
        ),
        // FittedBox: at the largest font sizes the two lines shrink a little instead of being cut.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_weekdays[d.weekday - 1],
                style: TextStyle(
                    fontSize: 12,
                    color: selected ? Colors.white : AppColors.muted)),
            const SizedBox(height: 2),
            Text('${d.day}',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: selected ? Colors.white : AppColors.ink)),
          ],
        )),
      ),
    );
  }

  Widget _mealCard(MealPlan plan, DateTime day, MealSlot slot) {
    final meal = plan.meal(day, slot);
    if (meal == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: meal.isOpenSlot ? AppColors.chalk : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_slotIcon(slot), size: 20, color: AppColors.basil),
              const SizedBox(width: 8),
              Expanded(
                child: Text(slot.label,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: AppColors.basil)),
              ),
              IconButton(
                tooltip: 'Change meal',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.swap_horiz),
                onPressed: () => _swap(plan, day, slot),
              ),
            ],
          ),
          Text(meal.title,
              style: meal.isOpenSlot
                  ? Theme.of(context).textTheme.bodyMedium
                  : Theme.of(context).textTheme.titleMedium),
          if (meal.isOpenSlot)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Nothing in your pantry fits this meal.',
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
          if (meal.uses.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Uses: ${meal.uses.join(', ')}',
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
          if (meal.missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Need to buy: ${meal.missing.join(', ')}',
                  style: const TextStyle(
                      color: AppColors.tomato, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}
