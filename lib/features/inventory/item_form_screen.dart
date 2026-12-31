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
  // The unit the low-stock level is typed in: the item's unit, or its smaller unit (g, ml, pcs).
  String _thresholdUnit = 'pcs';
  DateTime? _expiry;
  // True while the expiry date is the automatic one for cooked food (so it can follow the category).
  bool _autoExpiry = false;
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
        _category = item.category;
        _unit = item.unit;
        _thresholdUnit = item.unit;
        final own = item.lowStockThreshold;
        if (own != null) {
          // Stored in the item's own unit; shown in pieces / g / ml when that reads better.
          final shown = thresholdForDisplay(own, item.unit);
          _threshold.text = _plain(shown.value);
          _thresholdUnit = shown.unit;
        }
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

  String? _validateQuantity(String? v) {
    final same = _existing != null && _existing!.unit == _unit;
    return quantityError(_num(v ?? ''), _unit,
        allowZero: _isEdit, original: same ? _existing!.quantity : null);
  }

  String? _validateThreshold(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final n = _num(v);
    if (n == null || !n.isFinite) return 'Enter a number for the alert level.';
    if (n < 0) return 'The alert level cannot be negative.';
    final stored = thresholdFromInput(n, _thresholdUnit, _unit);
    if (stored == null) return 'Use $_unit for the alert level.';
    if (stored > maxStoredQuantity) {
      return 'The alert level cannot be more than ${maxStoredQuantity.toInt()}.';
    }
    return null;
  }

  /// The unit chip changed: carry the typed alert level over, so 250 g does not become 250 kg.
  void _changeUnit(String unit) {
    if (unit == _unit) return;
    final typed = _num(_threshold.text);
    String? text;
    if (typed != null && typed.isFinite) {
      final old = thresholdFromInput(typed, _thresholdUnit, _unit);
      final moved = old == null ? null : convertQuantity(old, _unit, unit);
      if (moved != null) {
        final shown = thresholdForDisplay((moved * 1000).round() / 1000, unit);
        text = _plain(shown.value);
        _thresholdUnit = shown.unit;
      }
    }
    setState(() {
      _unit = unit;
      if (text == null) _thresholdUnit = unit;
      _threshold.text = text ?? '';
    });
  }

  void _pickCategory(ItemCategory c) {
    setState(() {
      _category = c;
      // Cooked food gets a short default expiry date (editable); other categories drop it again
      // unless the user picked a date themselves.
      if (c == ItemCategory.cooked && _expiry == null) {
        _expiry = defaultExpiryFor(c);
        _autoExpiry = true;
      } else if (c != ItemCategory.cooked && _autoExpiry) {
        _expiry = null;
        _autoExpiry = false;
      }
    });
  }

  /// Switches the unit the alert level is typed in, converting what is already typed.
  void _setThresholdUnit(String unit) {
    if (unit == _thresholdUnit) return;
    final typed = _num(_threshold.text);
    setState(() {
      if (typed != null && typed.isFinite) {
        final moved = convertQuantity(typed, _thresholdUnit, unit);
        if (moved != null) _threshold.text = _plain(moved);
      }
      _thresholdUnit = unit;
    });
  }

  String _thresholdHelp() {
    final usual = GroceryItem.defaultLowStockFor(_unit);
    final small = smallUnitOf(_unit);
    final usualText = small == null
        ? '${formatQty(usual)} $_unit'
        : '${formatQty(usual)} $_unit (${formatQty(convertQuantity(usual, _unit, small)!)} $small)';
    final extra = small != null
        ? ' You can type it in $small: 3 pieces is 0.25 dozen.'
        : (_unit == 'pack' ? ' Half a pack is 0.5.' : '');
    return 'Leave empty to use the usual level: $usualText.$extra';
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) {
      setState(() {
        _expiry = picked;
        _autoExpiry = false;
      });
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final svc = context.read<InventoryService>();
    final typed = _threshold.text.trim().isEmpty ? null : _num(_threshold.text);
    final item = GroceryItem(
      id: _existing?.id ?? svc.newId(),
      name: cleanName(_name.text),
      category: _category,
      quantity: clampQuantity(_num(_qty.text)),
      unit: _unit,
      // Stored in the item's own unit whatever unit it was typed in (3 pcs of a dozen = 0.25).
      lowStockThreshold:
          typed == null ? null : thresholdFromInput(typed, _thresholdUnit, _unit),
      expiryDate: _expiry,
    );
    if (_isEdit) {
      svc.update(item);
    } else if (!svc.add(item)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(pantryFullMessage)));
      return;
    }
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
              if (!_isEdit && context.watch<InventoryService>().isFull)
                Container(
                  key: const ValueKey('pantry-full-banner'),
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF3E0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(pantryFullMessage),
                ),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                inputFormatters: [LengthLimitingTextInputFormatter(maxNameLength)],
                decoration: const InputDecoration(
                  labelText: 'Item name',
                  prefixIcon: Icon(Icons.label_outline),
                ),
                validator: (v) {
                  if (v == null || cleanName(v).isEmpty) return 'Enter the item name.';
                  // One row per name: voice and receipts merge into it, so a second row would
                  // only split the stock and the usage history.
                  final key = nameKey(cleanName(v));
                  // An old pantry may already hold two rows with one name: saving a row under its
                  // own name is always fine, and only a different row with that name blocks.
                  if (_existing != null && key == nameKey(_existing!.name)) return null;
                  final others = context
                      .read<InventoryService>()
                      .items
                      .where((i) => i.id != _existing?.id && nameKey(i.name) == key);
                  if (others.isNotEmpty) {
                    return 'You already have ${others.first.name}. Edit that item instead.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              Text('Category', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in ItemCategory.values)
                    _choice(c.label, _category == c, () => _pickCategory(c)),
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
                validator: _validateQuantity,
              ),
              const SizedBox(height: 16),
              Text('Unit', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final u in itemUnits)
                    _choice(u, _unit == u, () => _changeUnit(u)),
                ],
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _threshold,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Low-stock alert at or below (optional)',
                  helperText: _thresholdHelp(),
                  helperMaxLines: 3,
                  suffixText: _thresholdUnit,
                  prefixIcon: const Icon(Icons.notifications_active_outlined),
                ),
                validator: _validateThreshold,
              ),
              if (smallUnitOf(_unit) != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final u in [_unit, smallUnitOf(_unit)!])
                      _choice('in $u', _thresholdUnit == u, () => _setThresholdUnit(u)),
                  ],
                ),
              ],
              if (_unit == 'pack' || _unit == 'pcs') ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final v in const ['0.5', '1', '2'])
                      _choice(v == '0.5' ? 'half ($v)' : v, _threshold.text.trim() == v,
                          () => setState(() => _threshold.text = v)),
                  ],
                ),
              ],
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
