import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/services/auth_service.dart';
import '../../core/services/inventory_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/skeleton.dart';
import '../inventory/widgets/item_tile.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().user;
    final inv = context.watch<InventoryService>();
    final firstName = (user?.name ?? '').split(' ').first;
    final attention = inv.attentionItems;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shopping_basket_rounded, color: AppColors.basil),
            SizedBox(width: 8),
            Flexible(
              child: Text('GrocerMind AI',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: AppColors.basil)),
            ),
          ],
        ),
        actions: const [_BellButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Hello, $firstName',
              style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text('Here is your pantry at a glance.',
              style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                  child: _StatTile(
                      label: 'In stock',
                      value: '${inv.items.length}',
                      icon: Icons.inventory_2_outlined,
                      color: AppColors.basil)),
              const SizedBox(width: 12),
              Expanded(
                  child: _StatTile(
                      label: 'Running low',
                      value: '${inv.lowStockItems.length}',
                      icon: Icons.warning_amber_rounded,
                      color: AppColors.tomato)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _QuickAction(
                  icon: Icons.mic,
                  label: 'Voice add',
                  onTap: () => context.push('/voice'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _QuickAction(
                  icon: Icons.document_scanner_outlined,
                  label: 'Scan receipt',
                  onTap: () => context.push('/scan'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _QuickAction(
            icon: Icons.trending_up,
            label: "Next week's shopping list",
            onTap: () => context.push('/predictions'),
          ),
          const SizedBox(height: 28),
          Text('Needs attention',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          if (inv.error != null)
            _InfoCard(
              title: 'Could not load your pantry',
              message: inv.error!,
            )
          else if (inv.loading)
            const SkeletonList(
              count: 3,
              padding: EdgeInsets.zero,
              scrollable: false,
            )
          else if (inv.items.isEmpty)
            _InfoCard(
              title: 'Your pantry is empty',
              message: 'Add your first item to start tracking.',
              action: FilledButton(
                onPressed: () => context.push('/inventory/add'),
                child: const Text('Add item'),
              ),
            )
          else if (attention.isEmpty)
            const _InfoCard(
              title: 'Everything looks good',
              message: 'Nothing is running low or close to expiring.',
            )
          else ...[
            for (final item in attention.take(5)) ...[
              ItemTile(
                item: item,
                onTap: () => context.push('/inventory/edit/${item.id}'),
              ),
              const SizedBox(height: 10),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/inventory'),
                child: const Text('See all items'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BellButton extends StatelessWidget {
  const _BellButton();

  @override
  Widget build(BuildContext context) {
    final unread = context.watch<NotificationService>().unread;
    return IconButton(
      tooltip: 'Notifications',
      onPressed: () => context.push('/notifications'),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 9 ? '9+' : '$unread'),
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final String message;
  final Widget? action;

  const _InfoCard({required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.mint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(message, style: Theme.of(context).textTheme.bodyMedium),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(height: 12),
          Text(value,
              style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.mint,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: AppColors.basil),
              const SizedBox(width: 8),
              Flexible(
                child: Text(label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: AppColors.basilDark)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
