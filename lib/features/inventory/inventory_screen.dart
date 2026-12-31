import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/services/inventory_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/skeleton.dart';
import '../../models/grocery_item.dart';
import 'widgets/item_tile.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  String _query = '';
  ItemCategory? _category;
  // Ids already on screen. Rows added later (a new item, a scan, an undo) slide in; the rows
  // that were there when the list first appeared do not animate.
  final Set<String> _shown = {};
  bool _firstList = true;

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<InventoryService>();
    final q = _query.trim().toLowerCase();
    final items = svc.items
        .where((i) =>
            (_category == null || i.category == _category) &&
            (q.isEmpty || i.name.toLowerCase().contains(q)))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventory'),
        actions: [
          IconButton(
            tooltip: 'Scan receipt',
            icon: const Icon(Icons.document_scanner_outlined),
            onPressed: () => context.push('/scan'),
          ),
          IconButton(
            tooltip: 'Add by voice',
            icon: const Icon(Icons.mic_none),
            onPressed: () => context.push('/voice'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/inventory/add'),
        backgroundColor: AppColors.basil,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add item'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Search your pantry',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                _chip('All', _category == null,
                    () => setState(() => _category = null)),
                for (final c in ItemCategory.values)
                  _chip(c.label, _category == c,
                      () => setState(() => _category = c)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FadeSwitcher(
              child: KeyedSubtree(
                key: ValueKey(svc.loading ? 'loading' : 'list'),
                child: _buildList(context, svc, items),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: AppColors.basil,
        labelStyle: TextStyle(
          color: selected ? Colors.white : AppColors.ink,
          fontWeight: FontWeight.w600,
        ),
        backgroundColor: Colors.white,
        side: const BorderSide(color: AppColors.line),
        showCheckmark: false,
      ),
    );
  }

  Widget _buildList(
      BuildContext context, InventoryService svc, List<GroceryItem> items) {
    if (svc.loading) {
      // A (re)load, for example after joining a household: the next list is a fresh start.
      _firstList = true;
      _shown.clear();
      return const SkeletonList(key: ValueKey('loading'), count: 7);
    }
    if (_firstList) {
      // Everything already in the pantry counts as "was there"; later additions animate in.
      _shown.addAll(svc.items.map((i) => i.id));
      _firstList = false;
    } else {
      // Forget deleted items, so an undo (which puts the same id back) slides in again.
      _shown.retainAll(svc.items.map((i) => i.id).toSet());
    }
    if (svc.items.isEmpty) {
      return _EmptyState(
        title: 'Your pantry is empty',
        message: 'Add your first item to start tracking what you have.',
        action: FilledButton(
          onPressed: () => context.push('/inventory/add'),
          child: const Text('Add item'),
        ),
      );
    }
    if (items.isEmpty) {
      return const _EmptyState(
        title: 'No matches',
        message: 'Try a different search or choose another category.',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 96),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = items[index];
        final isNew = !_firstList && !_shown.contains(item.id);
        _shown.add(item.id);
        return EntranceAnimation(
          key: ValueKey('in-${item.id}'),
          animate: isNew,
          child: Dismissible(
          key: ValueKey(item.id),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(
              color: AppColors.tomato,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.delete_outline, color: Colors.white),
          ),
          onDismissed: (_) {
            final service = context.read<InventoryService>();
            final messenger = ScaffoldMessenger.of(context);
            final pos = service.remove(item.id);
            messenger.hideCurrentSnackBar();
            messenger.showSnackBar(
              SnackBar(
                content: Text('${item.name} deleted'),
                action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () {
                    if (!service.restore(item, pos)) {
                      messenger.showSnackBar(SnackBar(content: Text(pantryFullMessage)));
                    }
                  },
                ),
              ),
            );
          },
          child: ItemTile(
            item: item,
            onTap: () => context.push('/inventory/edit/${item.id}'),
          ),
        ));
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String title;
  final String message;
  final Widget? action;

  const _EmptyState({required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inventory_2_outlined,
                size: 48, color: AppColors.muted),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}
