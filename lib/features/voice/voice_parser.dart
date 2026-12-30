import '../../models/grocery_item.dart';

enum VoiceAction { add, remove, update }

class ParsedCommand {
  final VoiceAction action;
  final String name;
  final double? quantity;
  final String unit;

  /// true when the user actually said a unit ("2 kg"), false when we defaulted.
  final bool unitGiven;
  final ItemCategory category;

  const ParsedCommand({
    required this.action,
    required this.name,
    required this.category,
    this.quantity,
    this.unit = 'pcs',
    this.unitGiven = false,
  });

  String get _qtyText {
    final q = quantity;
    if (q == null) return '';
    return '${formatQty(q)} ${unitGiven ? unit : ''}'.trim();
  }

  /// Human-readable line shown on the confirmation screen.
  String get summary {
    final q = _qtyText;
    switch (action) {
      case VoiceAction.add:
        return q.isEmpty ? 'Add $name' : 'Add $q $name';
      case VoiceAction.remove:
        return q.isEmpty ? 'Remove $name' : 'Use $q of $name';
      case VoiceAction.update:
        return 'Set $name to $q';
    }
  }
}

class ParseResult {
  final List<ParsedCommand> commands;

  /// Parts of the sentence we could not understand.
  final List<String> skipped;
  const ParseResult(this.commands, this.skipped);

  bool get isEmpty => commands.isEmpty;
}

class _Qty {
  final double? qty;
  final String unit;
  final bool unitGiven;
  final String rest;
  const _Qty(this.qty, this.unit, this.unitGiven, this.rest);
}

/// Rule-based NLP parser for grocery voice commands.
///
/// Handles: add / remove / update, quantities as digits or words, units,
/// filler words ("please", "I just"), and multi-item sentences
/// ("add 2 kg sugar and 1 litre milk and 12 eggs").
///
/// Pure Dart (no Flutter dependencies) so it is easy to unit test, and easy to
/// replace later with a call to the Django endpoint POST /api/voice/process.
class VoiceCommandParser {
  static const Map<String, VoiceAction> _verbs = {
    'add': VoiceAction.add,
    'buy': VoiceAction.add,
    'bought': VoiceAction.add,
    'purchase': VoiceAction.add,
    'purchased': VoiceAction.add,
    'get': VoiceAction.add,
    'got': VoiceAction.add,
    'put': VoiceAction.add,
    'remove': VoiceAction.remove,
    'delete': VoiceAction.remove,
    'finished': VoiceAction.remove,
    'consumed': VoiceAction.remove,
    'used up': VoiceAction.remove,
    'used': VoiceAction.remove,
    'use': VoiceAction.remove,
    'ran out of': VoiceAction.remove,
    'update': VoiceAction.update,
    'change': VoiceAction.update,
    'set': VoiceAction.update,
  };

  // Longest phrases first so "used up" wins over "used".
  static final List<String> _verbPhrases = (_verbs.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length)));

  static const Map<String, double> _numberWords = {
    'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
    'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11,
    'twelve': 12, 'half': 0.5,
  };

  static const Map<String, String> _units = {
    'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'kilos': 'kg',
    'kilogram': 'kg', 'kilograms': 'kg',
    'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g',
    'l': 'L', 'liter': 'L', 'liters': 'L', 'litre': 'L', 'litres': 'L',
    'ml': 'ml', 'milliliter': 'ml', 'milliliters': 'ml',
    'millilitre': 'ml', 'millilitres': 'ml',
    'pack': 'pack', 'packs': 'pack', 'packet': 'pack', 'packets': 'pack',
    'box': 'pack', 'boxes': 'pack', 'bottle': 'pack', 'bottles': 'pack',
    'can': 'pack', 'cans': 'pack', 'bag': 'pack', 'bags': 'pack',
    'dozen': 'dozen', 'dozens': 'dozen',
    'piece': 'pcs', 'pieces': 'pcs', 'pc': 'pcs', 'pcs': 'pcs',
  };

  static final RegExp _filler = RegExp(
      r'^(?:please|hey|okay|ok|um|umm|uh|hmm|so|also|just|can you|could you|'
      r'go ahead and|i have|i just|ive|i|we have|we just|we)\s+');

  static final RegExp _target = RegExp(
      r'\s+(?:to|from|in|into)\s+(?:(?:the|my|our)\s+)?'
      r'(?:inventory|pantry|list|stock|kitchen|fridge)$');

  static const Map<ItemCategory, List<String>> _keywords = {
    ItemCategory.dairy: [
      'milk', 'cheese', 'yogurt', 'yoghurt', 'butter', 'cream', 'egg', 'eggs',
      'curd', 'ghee', 'paneer'
    ],
    ItemCategory.produce: [
      'tomato', 'tomatoes', 'onion', 'onions', 'potato', 'potatoes', 'apple',
      'apples', 'banana', 'bananas', 'carrot', 'carrots', 'lettuce', 'spinach',
      'lemon', 'lemons', 'cucumber', 'garlic', 'ginger', 'orange', 'oranges',
      'mango', 'mangoes', 'grape', 'grapes', 'fruit', 'fruits', 'vegetable',
      'vegetables', 'chili', 'chilli'
    ],
    ItemCategory.meat: [
      'chicken', 'beef', 'mutton', 'fish', 'lamb', 'meat', 'shrimp', 'prawn',
      'prawns'
    ],
    ItemCategory.bakery: [
      'bread', 'bun', 'buns', 'cake', 'roti', 'naan', 'toast', 'rusk'
    ],
    ItemCategory.pantry: [
      'rice', 'sugar', 'flour', 'salt', 'oil', 'lentil', 'lentils', 'dal',
      'pasta', 'spice', 'spices', 'atta', 'noodles', 'beans', 'cereal',
      'honey', 'jam', 'sauce', 'ketchup'
    ],
    ItemCategory.beverages: [
      'juice', 'tea', 'coffee', 'water', 'cola', 'soda', 'drink', 'drinks'
    ],
    ItemCategory.snacks: [
      'chips', 'biscuit', 'biscuits', 'chocolate', 'chocolates', 'cookie',
      'cookies', 'candy', 'nuts'
    ],
    ItemCategory.household: [
      'soap', 'detergent', 'tissue', 'tissues', 'shampoo', 'toothpaste',
      'cleaner', 'bleach'
    ],
  };

  static ParseResult parse(String input) {
    final text = _normalize(input);
    if (text.isEmpty) return const ParseResult([], []);
    // A minus sign in front of a number ("add -5 kg") is not a command: the sign would
    // otherwise be dropped and the amount read as +5.
    if (RegExp(r'(?<![\w.])-\s*\d').hasMatch(input)) {
      return ParseResult(const [], [input.trim()]);
    }

    final commands = <ParsedCommand>[];
    final skipped = <String>[];
    VoiceAction? current;

    for (final raw in text.split(RegExp(r'\s+(?:and|plus|then|aur)\s+'))) {
      final clause = _stripFillers(raw);
      if (clause.isEmpty) continue;

      var body = clause;
      final phrase = _matchVerb(clause);
      if (phrase != null) {
        current = _verbs[phrase];
        body = clause.substring(phrase.length).trim();
      }

      // The first clause must start with a verb, otherwise it is not a command.
      if (current == null) {
        skipped.add(raw.trim());
        continue;
      }

      final cmd = _build(current, body);
      if (cmd == null) {
        skipped.add(raw.trim());
      } else {
        commands.add(cmd);
      }
    }
    return ParseResult(commands, skipped);
  }

  static String _normalize(String input) {
    var t = input.toLowerCase();
    t = t.replaceAll(RegExp(r'[,;]'), ' and ');
    t = t.replaceAll("'", '').replaceAll('\u2019', '');
    t = t.replaceAll(RegExp(r'[^a-z0-9.\s]'), ' ');
    t = t.replaceAll(RegExp(r'(?<!\d)\.|\.(?!\d)'), ' ');
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _stripFillers(String s) {
    var t = s.trim();
    while (true) {
      final next = t.replaceFirst(_filler, '').trim();
      if (next == t) return t;
      t = next;
    }
  }

  static String? _matchVerb(String clause) {
    for (final phrase in _verbPhrases) {
      if (clause == phrase || clause.startsWith('$phrase ')) return phrase;
    }
    return null;
  }

  static ParsedCommand? _build(VoiceAction action, String body) {
    final b = body.replaceFirst(_target, '').trim();
    if (b.isEmpty) return null;

    if (action == VoiceAction.update) {
      final parts = b.split(RegExp(r'\s+to\s+'));
      if (parts.length != 2) return null;
      final name = _cleanName(
          parts[0].replaceFirst(RegExp(r'\s+(?:quantity|amount|stock)$'), ''));
      final q = _takeQuantity(parts[1]);
      if (name == null || cleanQuantity(q.qty) == null) return null;
      return ParsedCommand(
        action: action,
        name: name,
        quantity: q.qty,
        unit: q.unit,
        unitGiven: q.unitGiven,
        category: _guessCategory(name),
      );
    }

    final q = _takeQuantity(b);
    final name = _cleanName(q.rest);
    if (name == null) return null;
    // Adding or removing 0, a negative or an absurd amount is not a real command.
    final amount = q.qty;
    if (amount != null && (!amount.isFinite || amount <= 0 || amount > maxQuantity)) {
      return null;
    }

    return ParsedCommand(
      action: action,
      name: name,
      quantity: action == VoiceAction.add ? (cleanQuantity(q.qty) ?? 1) : cleanQuantity(q.qty),
      unit: q.unit,
      unitGiven: q.unitGiven,
      category: _guessCategory(name),
    );
  }

  static _Qty _takeQuantity(String s) {
    var rest = s.trim();
    double? qty;

    final d = RegExp(r'^(\d+(?:\.\d+)?)\s*').firstMatch(rest);
    if (d != null) {
      qty = double.parse(d.group(1)!);
      rest = rest.substring(d.end);
    } else {
      final w = RegExp(r'^([a-z]+)\s+').firstMatch(rest);
      final word = w?.group(1);
      final val = word == null ? null : _numberWords[word];
      if (w != null && val != null) {
        qty = val;
        rest = rest.substring(w.end);
        if (word == 'half') {
          rest = rest.replaceFirst(RegExp(r'^(?:a|an)\s+'), '');
        }
      }
    }

    var unit = 'pcs';
    var unitGiven = false;
    if (qty != null) {
      final u = RegExp(r'^([a-z]+)(?:\s+|$)').firstMatch(rest);
      final canon = u == null ? null : _units[u.group(1)];
      if (u != null && canon != null) {
        unit = canon;
        unitGiven = true;
        rest = rest.substring(u.end);
      }
      rest = rest.replaceFirst(RegExp(r'^of\s+'), '');
    }
    return _Qty(qty, unit, unitGiven, rest.trim());
  }

  static String? _cleanName(String raw) {
    final n =
        raw.trim().replaceFirst(RegExp(r'^(?:the|some|my|our)\s+'), '').trim();
    if (n.isEmpty || RegExp(r'\d').hasMatch(n)) return null;
    if (n.split(RegExp(r'\s+')).length > 5) return null;
    final clean = cleanName(n);
    if (clean.isEmpty) return null;
    return clean[0].toUpperCase() + clean.substring(1);
  }

  /// Best-guess category for an item name (also used by the receipt parser).
  static ItemCategory guessCategory(String name) => _guessCategory(name);

  static ItemCategory _guessCategory(String name) {
    final words = name.toLowerCase().split(' ');
    for (final entry in _keywords.entries) {
      for (final w in words) {
        final singular = w.endsWith('s') ? w.substring(0, w.length - 1) : w;
        if (entry.value.contains(w) || entry.value.contains(singular)) {
          return entry.key;
        }
      }
    }
    return ItemCategory.other;
  }
}
