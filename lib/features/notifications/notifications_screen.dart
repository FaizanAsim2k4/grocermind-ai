import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/auth_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/app_notification.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  Future<void> _confirmClear(BuildContext context) async {
    final service = context.read<NotificationService>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all notifications?'),
        content: const Text('This only clears them for you.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Clear all')),
        ],
      ),
    );
    if (ok == true) await service.clearAll();
  }

  @override
  Widget build(BuildContext context) {
    final service = context.watch<NotificationService>();
    final uid = context.watch<AuthService>().user?.uid ?? '';
    final items = service.items;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: 'Mark all as read',
            icon: const Icon(Icons.done_all),
            onPressed: service.unread == 0 ? null : service.markAllRead,
          ),
          IconButton(
            tooltip: 'Clear all',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: items.isEmpty ? null : () => _confirmClear(context),
          ),
        ],
      ),
      body: items.isEmpty
          ? const _Empty()
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _Tile(n: items[i], uid: uid),
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.mint,
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(Icons.notifications_none,
                  size: 36, color: AppColors.basil),
            ),
            const SizedBox(height: 16),
            Text('No notifications yet',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              'Low stock alerts, new predictions and household updates '
              'will show up here.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final AppNotification n;
  final String uid;
  const _Tile({required this.n, required this.uid});

  IconData get _icon {
    switch (n.type) {
      case NotificationType.lowStock:
        return Icons.warning_amber_rounded;
      case NotificationType.predictionReady:
        return Icons.trending_up;
      case NotificationType.syncUpdate:
        return Icons.groups_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final unread = n.isUnreadFor(uid);
    final alert = n.type == NotificationType.lowStock;
    final color = alert ? AppColors.tomato : AppColors.basil;
    final when = timeAgo(
        DateTime.fromMillisecondsSinceEpoch(n.createdAt), DateTime.now());

    return Material(
      color: unread ? AppColors.mint : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.read<NotificationService>().markRead(n.id),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_icon, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(n.message,
                        style: TextStyle(
                            fontWeight:
                                unread ? FontWeight.w700 : FontWeight.w500,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(when, style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              ),
              if (unread)
                Container(
                  margin: const EdgeInsets.only(top: 6, left: 8),
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                      color: AppColors.tomato, shape: BoxShape.circle),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
