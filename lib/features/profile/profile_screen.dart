import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/services/auth_service.dart';
import '../../core/services/consumption_service.dart';
import '../../core/services/household_service.dart';
import '../../core/services/inventory_service.dart';
import '../../core/theme/app_theme.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().user;
    final name = user?.name ?? '';
    final initial = name.isEmpty ? '?' : name[0].toUpperCase();

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: CircleAvatar(
              radius: 40,
              backgroundColor: AppColors.mint,
              child: Text(initial,
                  style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: AppColors.basil)),
            ),
          ),
          const SizedBox(height: 16),
          Center(
              child:
                  Text(name, style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: 4),
          Center(
              child: Text(user?.email ?? '',
                  style: Theme.of(context).textTheme.bodyMedium)),
          const SizedBox(height: 24),
          const _HouseholdTile(),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await context.read<InventoryService>().addSampleItems();
              messenger.showSnackBar(
                const SnackBar(content: Text('Sample items added.')),
              );
            },
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Add sample pantry items'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: AppColors.basil,
              side: const BorderSide(color: AppColors.line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await context.read<ConsumptionService>().addSampleHistory();
              messenger.showSnackBar(
                const SnackBar(content: Text('Demo usage history added.')),
              );
            },
            icon: const Icon(Icons.history),
            label: const Text('Add demo usage history'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: AppColors.basil,
              side: const BorderSide(color: AppColors.line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => context.read<AuthService>().signOut(),
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: AppColors.tomato,
              side: const BorderSide(color: AppColors.line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ),
    );
  }
}

class _HouseholdTile extends StatelessWidget {
  const _HouseholdTile();

  @override
  Widget build(BuildContext context) {
    final h = context.watch<HouseholdService>();
    final subtitle = h.resolving
        ? 'Loading...'
        : h.inHousehold
            ? '${h.household?.name ?? 'Household'}  ·  ${h.members.length} '
                '${h.members.length == 1 ? 'member' : 'members'}'
            : 'Share your pantry with family';
    return Material(
      color: AppColors.mint,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: const Icon(Icons.groups_outlined, color: AppColors.basil),
        title: const Text('Household',
            style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/household'),
      ),
    );
  }
}
