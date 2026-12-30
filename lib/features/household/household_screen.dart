import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/services/household_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/household.dart';

class HouseholdScreen extends StatelessWidget {
  const HouseholdScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final h = context.watch<HouseholdService>();
    return Scaffold(
      appBar: AppBar(title: const Text('Household')),
      body: h.resolving
          ? const Center(child: CircularProgressIndicator())
          : (h.inHousehold ? const _InHousehold() : const _NoHousehold()),
    );
  }
}

/// A dialog with one text field that reports errors inline (e.g. TC-22).
class _InputDialog extends StatefulWidget {
  final String title;
  final String label;
  final String action;
  final TextCapitalization capitalization;
  final Future<void> Function(String value) onSubmit;

  const _InputDialog({
    required this.title,
    required this.label,
    required this.action,
    required this.onSubmit,
    this.capitalization = TextCapitalization.words,
  });

  @override
  State<_InputDialog> createState() => _InputDialogState();
}

class _InputDialogState extends State<_InputDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_controller.text);
      if (!mounted) return;
      Navigator.pop(context, true);
    } on HouseholdException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Something went wrong. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        enabled: !_busy,
        textCapitalization: widget.capitalization,
        decoration:
            InputDecoration(
                labelText: widget.label, errorText: _error, errorMaxLines: 4),
        onSubmitted: (_) => _busy ? null : _submit(),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.action),
        ),
      ],
    );
  }
}

class _NoHousehold extends StatelessWidget {
  const _NoHousehold();

  Future<void> _create(BuildContext context) async {
    final service = context.read<HouseholdService>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _InputDialog(
        title: 'Create household',
        label: 'Household name',
        action: 'Create',
        onSubmit: service.create,
      ),
    );
    if (ok == true) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Household created. Your pantry is now shared.')));
    }
  }

  Future<void> _join(BuildContext context) async {
    final service = context.read<HouseholdService>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _InputDialog(
        title: 'Join household',
        label: 'Invite code',
        action: 'Join',
        capitalization: TextCapitalization.characters,
        onSubmit: service.join,
      ),
    );
    if (ok == true) {
      messenger.showSnackBar(
          const SnackBar(content: Text('You joined the household.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.mint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.groups_outlined,
                  size: 36, color: AppColors.basil),
              const SizedBox(height: 12),
              Text('Share your pantry',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                'Create a household and invite family with a code. Everyone '
                'sees the same pantry, usage history, meal plan and '
                'notifications, updated live.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: () => _create(context),
          icon: const Icon(Icons.add_home_outlined),
          label: const Text('Create a household'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _join(context),
          icon: const Icon(Icons.vpn_key_outlined),
          label: const Text('Join with invite code'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            foregroundColor: AppColors.basil,
            side: const BorderSide(color: AppColors.line),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Creating a household moves your current pantry into it. Joining '
          'one shows the household pantry instead; your personal items stay '
          'safe and come back if you leave.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}

class _InHousehold extends StatelessWidget {
  const _InHousehold();

  String _expiry(int ms) {
    final left = DateTime.fromMillisecondsSinceEpoch(ms)
        .difference(DateTime.now());
    if (left.isNegative) return 'Expired. Make a new code.';
    if (left.inDays >= 1) return 'Expires in ${left.inDays} d';
    if (left.inHours >= 1) return 'Expires in ${left.inHours} h';
    return 'Expires soon';
  }

  Future<void> _newCode(BuildContext context) async {
    final service = context.read<HouseholdService>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await service.regenerateInvite();
      messenger.showSnackBar(
          const SnackBar(content: Text('New invite code created.')));
    } on HouseholdException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _leave(BuildContext context) async {
    final service = context.read<HouseholdService>();
    final messenger = ScaffoldMessenger.of(context);
    final sole = service.isOwner && service.members.length <= 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sole ? 'Delete household?' : 'Leave household?'),
        content: Text(sole
            ? 'You are the only member. The shared pantry will be closed.'
            : 'You will go back to your personal pantry.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(sole ? 'Delete' : 'Leave')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await service.leave();
    } on HouseholdException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = context.watch<HouseholdService>();
    final info = h.household;
    final sole = h.isOwner && h.members.length <= 1;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(info?.name ?? 'Household',
            style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(h.isOwner ? 'You are the owner' : 'You are a member',
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 20),
        if (info != null)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Invite code',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(info.inviteCode,
                          style: const TextStyle(
                              fontSize: 30,
                              letterSpacing: 4,
                              fontWeight: FontWeight.w800,
                              color: AppColors.basil)),
                    ),
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await Clipboard.setData(
                            ClipboardData(text: info.inviteCode));
                        messenger.showSnackBar(
                            const SnackBar(content: Text('Code copied.')));
                      },
                    ),
                  ],
                ),
                Text(_expiry(info.inviteExpiresAt),
                    style: Theme.of(context).textTheme.bodyMedium),
                if (h.isOwner) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => _newCode(context),
                    icon: const Icon(Icons.refresh),
                    label: const Text('New code'),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 20),
        Text('Members (${h.members.length})',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final m in h.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: AppColors.mint,
              child: Text(m.name.isEmpty ? '?' : m.name[0].toUpperCase(),
                  style: const TextStyle(
                      color: AppColors.basil, fontWeight: FontWeight.w800)),
            ),
            title: Text(m.name),
            subtitle: Text(m.email),
            trailing: m.isOwner
                ? const Chip(
                    label: Text('Owner'), visualDensity: VisualDensity.compact)
                : null,
          ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: () => _leave(context),
          icon: Icon(sole ? Icons.delete_outline : Icons.logout),
          label: Text(sole ? 'Delete household' : 'Leave household'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            foregroundColor: AppColors.tomato,
            side: const BorderSide(color: AppColors.line),
          ),
        ),
      ],
    );
  }
}
