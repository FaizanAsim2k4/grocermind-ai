import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/services/inventory_service.dart';
import '../../core/services/api_client.dart';
import '../../core/services/ocr_engine.dart';
import '../../core/services/remote_ai.dart';
import '../../core/services/scan_history_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/grocery_item.dart';
import '../voice/voice_applier.dart';
import '../voice/voice_parser.dart';
import 'receipt_import.dart';
import 'receipt_parser.dart';

enum _Phase { idle, processing, review, error, typing }

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  /// On-phone OCR, used whenever the server cannot be reached.
  final OcrEngine _engine = MlKitOcrEngine();
  final RemoteAi _remote = RemoteAi();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _typed = TextEditingController();

  _Phase _phase = _Phase.idle;
  String? _imagePath;
  String _rawText = '';
  String _error = '';
  List<ScannedItem> _items = [];
  int _nextId = 1000;

  @override
  void dispose() {
    _engine.dispose();
    _typed.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- scanning

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        imageQuality: 90,
        maxWidth: 2400,
      );
      if (file == null) return;
      setState(() {
        _imagePath = file.path;
        _phase = _Phase.processing;
      });
      try {
        final items = await _remote.readReceipt(file.path);
        if (!mounted) return;
        _handleItems(items, 'Read by Claude');
        return;
      } on BackendRejected catch (e) {
        if (!mounted) return;
        context.read<ScanHistoryService>().add(ScanRecord(
              itemsExtracted: 0,
              success: false,
              time: DateTime.now(),
            ));
        // TC-13: blurry or non-receipt images show a clear error.
        _fail(e.status == 422
            ? e.message
            : 'Could not read the image. Please try again.');
        return;
      } catch (e) {
        if (kDebugMode) debugPrint('Receipt server unavailable, using the phone: ${e.runtimeType}: $e');
        // Server offline, not configured or rate limited: read it on the phone.
        if (e is BackendUnavailable && e.worthMentioning && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
        }
      }
      final text = await _engine.recognize(file.path);
      if (!mounted) return;
      _handleText(text);
    } catch (_) {
      _fail('Could not read the image. Please try again.');
    }
  }

  void _handleText(String text) {
    // The phone reader cannot tell a grocery receipt from a restaurant or utility bill by
    // itself, so a bill that is clearly something else is refused here, as the server does.
    if (ReceiptParser.looksNotGrocery(text)) {
      context.read<ScanHistoryService>().add(ScanRecord(
            itemsExtracted: 0,
            success: false,
            time: DateTime.now(),
          ));
      _fail(ReceiptParser.notGroceryMessage);
      return;
    }
    _handleItems(ReceiptParser.parse(text), text);
  }

  void _handleItems(List<ScannedItem> items, String text) {
    context.read<ScanHistoryService>().add(ScanRecord(
          itemsExtracted: items.length,
          success: items.isNotEmpty,
          time: DateTime.now(),
        ));

    if (items.isEmpty) {
      // TC-13: blurry or non-receipt images show a clear error.
      _fail('OCR Failed – please upload a clearer image');
      return;
    }
    setState(() {
      _rawText = text;
      _items = items;
      _phase = _Phase.review;
    });
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _error = message;
    });
  }

  void _reset() {
    setState(() {
      _phase = _Phase.idle;
      _imagePath = null;
      _rawText = '';
      _items = [];
    });
  }

  // -------------------------------------------------------------- editing

  Future<void> _edit(ScannedItem? existing) async {
    final result = await showModalBottomSheet<ScannedItem>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ItemEditor(item: existing),
    );
    if (result == null) return;
    setState(() {
      if (existing == null) {
        _items.add(ScannedItem(
          id: 'manual_${_nextId++}',
          name: result.name,
          quantity: result.quantity,
          unit: result.unit,
          category: result.category,
          source: 'manual',
        ));
      } else {
        final i = _items.indexWhere((x) => x.id == existing.id);
        if (i != -1) {
          _items[i] = ScannedItem(
            id: existing.id,
            name: result.name,
            quantity: result.quantity,
            unit: result.unit,
            category: result.category,
            source: existing.source,
            include: existing.include,
          );
        }
      }
    });
  }

  void _save() {
    final inv = context.read<InventoryService>();
    final messenger = ScaffoldMessenger.of(context);
    final chosen = _items.where((i) => i.include).toList();

    // Add as many as fit; the ones that do not are counted and named in the message.
    final result = importScannedItems(inv, chosen);
    messenger.showSnackBar(SnackBar(
      content: Text(receiptSavedMessage(
          added: result.added, leftOut: result.leftOut, capped: result.capped)),
    ));
    context.pop();
  }

  void _showHistory() {
    final records = context.read<ScanHistoryService>().records;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        if (records.isEmpty) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 40),
            child: Text('No receipts scanned yet.'),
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
                r.success ? Icons.receipt_long_outlined : Icons.error_outline,
                color: r.success ? AppColors.basil : AppColors.tomato,
              ),
              title: Text(r.success
                  ? '${r.itemsExtracted} items found'
                  : 'OCR failed'),
              trailing:
                  Text(TimeOfDay.fromDateTime(r.time).format(sheetContext)),
            );
          },
        );
      },
    );
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan receipt'),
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
        return _buildIdle();
      case _Phase.processing:
        return _buildProcessing();
      case _Phase.review:
        return _buildReview();
      case _Phase.error:
        return _buildError();
      case _Phase.typing:
        return _buildTyping();
    }
  }

  Widget _buildIdle() {
    return ListView(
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
            child: const Icon(Icons.document_scanner_outlined,
                size: 44, color: AppColors.basil),
          ),
        ),
        const SizedBox(height: 20),
        Text('Scan a grocery receipt',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('We read the items and you check them before saving.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 28),
        FilledButton.icon(
          onPressed: () => _pick(ImageSource.camera),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Take a photo'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _pick(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Choose from gallery'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            foregroundColor: AppColors.basil,
            side: const BorderSide(color: AppColors.line),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.mint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('For best results',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final tip in const [
                'Lay the receipt flat on a plain surface',
                'Use good light and avoid shadows',
                'Fill the frame and keep the text sharp',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('•  $tip',
                      style: Theme.of(context).textTheme.bodyMedium),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => setState(() => _phase = _Phase.typing),
          child: const Text('Paste receipt text instead'),
        ),
      ],
    );
  }

  Widget _buildProcessing() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_imagePath != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              // cacheHeight: decode a screen-sized copy, not the full 2400 px camera photo.
              child: Image.file(File(_imagePath!),
                  height: 220, cacheHeight: 440, fit: BoxFit.cover),
            ),
          const SizedBox(height: 24),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text('Reading receipt...',
              style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }

  Widget _buildTyping() {
    return ListView(
      children: [
        Text('Paste receipt text',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('One item per line, for example "Milk 1L 2 240.00".',
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        TextField(
          controller: _typed,
          minLines: 8,
          maxLines: 14,
          decoration: const InputDecoration(
            hintText: 'Olpers Milk 1L   2   240.00\nBasmati Rice 5kg   2450.00',
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            final text = _typed.text.trim();
            if (text.isEmpty) return;
            _imagePath = null;
            _handleText(text);
          },
          child: const Text('Read text'),
        ),
        TextButton(onPressed: _reset, child: const Text('Back')),
      ],
    );
  }

  /// How many ticked items need a new pantry slot (the others add to an item already there).
  int _newSlotsNeeded() {
    final inv = context.read<InventoryService>();
    final planned = <String>{};
    return _items
        .where((i) => i.include)
        .where((i) => VoiceApplier.needsNewSlot(
            inv,
            planned: planned,
            ParsedCommand(
              action: VoiceAction.add,
              name: i.name,
              quantity: i.quantity,
              unit: i.unit,
              unitGiven: i.unit != 'pcs',
              category: i.category,
            )))
        .length;
  }

  Widget _buildReview() {
    final selected = _items.where((i) => i.include).length;
    final free = context.watch<InventoryService>().freeSlots;
    final needed = _newSlotsNeeded();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (_imagePath != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(File(_imagePath!),
                      width: 52,
                      height: 52,
                      cacheWidth: 156,
                      cacheHeight: 156,
                      fit: BoxFit.cover),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _items.length == 1
                        ? 'Found 1 item'
                        : 'Found ${_items.length} items',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text('Check and correct them before saving.',
                      style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (needed > free)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3E0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              free == 0
                  ? pantryFullMessage
                  : 'Your pantry has room for $free more '
                      '${free == 1 ? 'item' : 'items'}, so the last ${needed - free} '
                      'will be left out. Untick or remove items to choose which.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        Expanded(
          child: ListView(
            children: [
              for (final item in _items) ...[
                _itemTile(item),
                const SizedBox(height: 10),
              ],
              OutlinedButton.icon(
                onPressed: () => _edit(null),
                icon: const Icon(Icons.add),
                label: const Text('Add a missing item'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: AppColors.basil,
                  side: const BorderSide(color: AppColors.line),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                title: const Text('Recognised text'),
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(_rawText,
                        style: Theme.of(context).textTheme.bodyMedium),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: selected == 0 ? null : _save,
          child: Text(selected == 1
              ? 'Add 1 item to inventory'
              : 'Add $selected items to inventory'),
        ),
        TextButton(onPressed: _reset, child: const Text('Scan again')),
      ],
    );
  }

  Widget _itemTile(ScannedItem item) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Checkbox(
            value: item.include,
            activeColor: AppColors.basil,
            onChanged: (v) => setState(() => item.include = v ?? true),
          ),
          Expanded(
            child: Opacity(
              opacity: item.include ? 1 : 0.45,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium),
                  Text(
                      '${formatQty(item.quantity)} ${item.unit}  ·  ${item.category.label}',
                      style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _edit(item),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close, color: AppColors.tomato),
            onPressed: () => setState(() => _items.remove(item)),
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
          child: const Icon(Icons.image_not_supported_outlined,
              size: 36, color: AppColors.tomato),
        ),
        const SizedBox(height: 20),
        Text(_error,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text('Make sure the receipt is flat, well lit and in focus.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 28),
        FilledButton(onPressed: _reset, child: const Text('Try again')),
      ],
    );
  }
}

/// Bottom sheet for editing (or adding) one scanned item.
class _ItemEditor extends StatefulWidget {
  final ScannedItem? item;
  const _ItemEditor({this.item});

  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  late final TextEditingController _name =
      TextEditingController(text: widget.item?.name ?? '');
  late final TextEditingController _qty =
      TextEditingController(text: formatQty(widget.item?.quantity ?? 1));
  late String _unit = widget.item?.unit ?? 'pcs';
  late ItemCategory _category = widget.item?.category ?? ItemCategory.other;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    super.dispose();
  }

  void _done() {
    final name = cleanName(_name.text);
    final typed = double.tryParse(_qty.text.trim().replaceAll(',', '.'));
    if (name.isEmpty) {
      setState(() => _error = 'Enter the item name.');
      return;
    }
    final problem = quantityError(typed, _unit,
        allowZero: false,
        original: widget.item?.unit == _unit ? widget.item?.quantity : null);
    if (problem != null || typed == null) {
      setState(() => _error = problem ?? 'Enter a quantity.');
      return;
    }
    final qty = clampQuantity(typed);
    Navigator.of(context).pop(ScannedItem(
      id: widget.item?.id ?? '',
      name: name,
      quantity: qty,
      unit: _unit,
      category: _category,
      source: widget.item?.source ?? 'manual',
    ));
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

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.item == null ? 'Add item' : 'Edit item',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Item name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _qty,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Quantity'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final u in itemUnits)
                  _choice(u, _unit == u, () => setState(() => _unit = u)),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in ItemCategory.values)
                  _choice(c.label, _category == c,
                      () => setState(() => _category = c)),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppColors.tomato)),
            ],
            const SizedBox(height: 16),
            FilledButton(onPressed: _done, child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
