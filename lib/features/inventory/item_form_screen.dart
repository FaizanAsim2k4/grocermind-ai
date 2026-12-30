import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/services/inventory_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/grocery_item.dart';

class ItemFormScreen extends StatefulWidget {
  /// null = add a new item, otherwise edit that item.
  final String? itemId;
  const ItemFormScreen({super.key, this.itemId});

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _threshold = TextEditingController(); // empty = the unit's default
  ItemCategory _category = ItemCategory.other;
  String _unit = 'pcs';
  DateTime? _expiry;
  GroceryItem? _existing;

  bool get _isEdit => _existing != null;

  @override
  void initState() {
    super.initState();
    if (widget.itemId != null) {
      final item = context.read<InventoryService>().byId(widget.itemId!);
      if (item != null) {
        _existing = item;
        _name.text = item.name;
        _qty.text = formatQty(item.quantity);
        final own = item.lowStockThreshold;
        _threshold.text = own == null ? '' : _plain(own);
        _category = item.category;
        _unit = item.unit;
        _expiry = item.expiryDate;
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _threshold.dispose();
    super.dispose();
  }

  /// Up to 2 decimals without trailing zeros, so 0.25 is not shown as 0.3.
  String _plain(double v) => v
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  String? _validateNumber(String? v, String field) {
    final n = _num(v ?? '');
    if (n == null || !n.isFinite) return 'Enter a number for $field.';
    if (n < 0) return '$field cannot be negative.';
    if (n > maxQuantity) return '$field cannot be more than ${maxQuantity.toInt()}.';
    return null;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final svc = context.read<InventoryService>();
    final item = GroceryItem(
      id: _existing?.id ?? svc.newId(),
      name: cleanName(_name.text),
      category: _category,
      quantity: clampQuantity(_num(_qty.text)),
      unit: _unit,
      lowStockThreshold:
          _threshold.text.trim().isEmpty ? null : _num(_threshold.text),
      expiryDate: _expiry,
    );
    _isEdit ? svc.update(item) : svc.add(item);
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Edit item' : 'Add item')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                inputFormatters: [LengthLimitingTextInputFormatter(maxNameLength)],
                decoration: const InputDecoration(
                  labelText: 'Item name',
                  prefixIcon: Icon(Icons.label_outline),
                ),
                validator: (v) => (v == null || cleanName(v).isEmpty)
                    ? 'Enter the item name.'
                    : null,
              ),
              const SizedBox(height: 20),
              Text('Category', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in ItemCategory.values)
                    _choice(c.label, _category == c,
                        () => setState(() => _category = c)),
                ],
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _qty,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Quantity',
                  prefixIcon: Icon(Icons.numbers),
                ),
                validator: (v) => _validateNumber(v, 'quantity'),
              ),
              const SizedBox(height: 16),
              Text('Unit', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final u in itemUnits)
                    _choice(u, _unit == u, () => setState(() => _unit = u)),
                ],
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _threshold,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Low-stock alert at or below (optional)',
                  helperText: 'Leave empty to use the usual level for the '
                      'unit: ${formatQty(GroceryItem.defaultLowStockFor(_unit))} '
                      '$_unit.',
                  prefixIcon: const Icon(Icons.notifications_active_outlined),
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? null
                    : _validateNumber(v, 'threshold'),
              ),
              const SizedBox(height: 16),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(12),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Expiry date (optional)',
                    prefixIcon: const Icon(Icons.event_outlined),
                    suffixIcon: _expiry == null
                        ? null
                        : IconButton(
                            tooltip: 'Clear date',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _expiry = null),
                          ),
                  ),
                  child: Text(
                    _expiry == null ? 'Not set' : formatDate(_expiry!),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
              const SizedBox(height: 28),
              FilledButton(
                onPressed: _save,
                child: Text(_isEdit ? 'Save changes' : 'Add item'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choice(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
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
    );
  }
}
