import '../../models/grocery_item.dart';
import '../voice/voice_parser.dart';

class ScannedItem {
  final String id;
  final String name;
  final double quantity;
  final String unit;
  final ItemCategory category;

  /// The receipt line this came from ("manual" if the user added it).
  final String source;

  /// Whether the user wants to save this item.
  bool include;

  ScannedItem({
    required this.id,
    required this.name,
    required this.quantity,
    required this.unit,
    required this.category,
    required this.source,
    this.include = true,
  });
}

/// Heuristic parser that turns OCR text from a grocery receipt into items.
///
/// Receipts vary a lot, so the result is always shown to the user for
/// correction before anything is saved (Sprint 4 requirement).
///
/// Understands lines such as:
///   Olpers Milk 1L        2   240.00   480.00   -> Olpers Milk, 2 L
///   Basmati Rice 5kg      1   2450.00           -> Basmati Rice, 5 kg
///   EGGS 12 pcs               420.00           -> Eggs, 12 pcs
///   Lays Chips x3             150.00           -> Lays Chips, 3 pcs
///   2 x Eggs                  3.00             -> Eggs, 2 pcs
class ReceiptParser {
  /// Shown when the picture is a restaurant bill, a utility bill or similar (same words as the server).
  static const notGroceryMessage =
      'This does not look like a grocery receipt. Please scan a grocery receipt.';

  // Words that show up on restaurant and utility bills and almost never on a grocery receipt.
  static final RegExp _strongNotGrocery = RegExp(
      r'\b(?:kwh|electricity|meter\s+reading|units\s+consumed|dine[\s-]*in|table\s*(?:no|number|#)|'
      r'waiter|waitress|gas\s+bill|water\s+bill|internet\s+bill|phone\s+bill|'
      r'bill\s+of\s+supply|boarding\s+pass|prescription)\b',
      caseSensitive: false);
  static final RegExp _weakNotGrocery = RegExp(
      r'\b(?:take\s*away|takeaway|service\s+charge|guests?|covers|reservation|room\s+(?:no|charge)|'
      r'check[\s-]*in|check[\s-]*out|order\s+type|delivery\s+fee|rider)\b',
      caseSensitive: false);

  /// True when the text (read on the phone, when the server is not available) is clearly a
  /// restaurant or utility bill and not a grocery receipt: one strong word, or three weak ones.
  static bool looksNotGrocery(String text) {
    if (_strongNotGrocery.hasMatch(text)) return true;
    final weak = _weakNotGrocery
        .allMatches(text)
        .map((m) => m.group(0)!.toLowerCase().replaceAll(RegExp(r'[\s-]+'), ''))
        .toSet();
    return weak.length >= 3;
  }

  static final RegExp _noise = RegExp(
      r'\b(?:total|subtotal|sub total|grand|tax|gst|vat|cash|change|card|visa|'
      r'mastercard|balance|discount|rounding|round|receipt|invoice|bill|thank|'
      r'visit|welcome|tel|phone|www|http|cashier|ntn|strn|qty|quantity|'
      r'description|rate|amount|price|payment|paid|tender|savings|points|'
      r'loyalty|branch|address|item\s*count|items\s+(?:sold|count|purchased)|'
      r'(?:no\.?|number)\s+of\s+items)\b'
      r'|@|\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d{1,2}:\d{2}',
      caseSensitive: false);

  static final RegExp _priceTail = RegExp(
      r'((?:\s+(?:rs\.?|pkr|usd|\$)?\s*\d[\d,]*(?:\.\d+)?)+)\s*$',
      caseSensitive: false);

  static final RegExp _sizeRe = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*'
      r'(kgs?|kilos?|grams?|gms?|g|ltrs?|litres?|liters?|l|ml|pcs?|pieces?|pack|dozen)\b',
      caseSensitive: false);

  static const Map<String, String> _units = {
    'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'kilos': 'kg',
    'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g',
    'l': 'L', 'ltr': 'L', 'ltrs': 'L', 'litre': 'L', 'litres': 'L',
    'liter': 'L', 'liters': 'L',
    'ml': 'ml',
    'pc': 'pcs', 'pcs': 'pcs', 'piece': 'pcs', 'pieces': 'pcs',
    'pack': 'pack', 'dozen': 'dozen',
  };

  static List<ScannedItem> parse(String text) {
    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim().replaceAll(RegExp(r'\s+'), ' '))
        // A real item line is short; very long lines are OCR noise and cost regex time.
        .where((l) => l.isNotEmpty && l.length <= 200)
        .toList();

    // On a normal receipt most item lines end with a price. When that is the
    // case, lines without a price (shop name, address) are ignored. With fewer
    // than two priced lines the text is a plain list, or not a receipt at all, and
    // only lines that look like groceries are kept (see _parseLine).
    final priced = lines.where(_endsWithPrice).length;
    final requirePrice = priced >= 2;

    final items = <ScannedItem>[];
    for (final line in lines) {
      final item = _parseLine(line, requirePrice, items.length);
      if (item != null) items.add(item);
    }
    return items;
  }

  /// A price prints with two decimals ("120.00"). A date ("Nov 19"), a page number or a
  /// phone setting ("Wi-Fi 5") also ends in a number, but that is not a price.
  static final RegExp _decimalPrice = RegExp(r'\d[.,]\d{2}$');

  static final RegExp _number = RegExp(r'\d[\d,]*(?:\.\d+)?');

  static bool _endsWithPrice(String line) {
    final tail = _priceTail.firstMatch(line);
    if (tail == null) return false;
    return _decimalPrice.hasMatch(_number.allMatches(tail.group(1)!).last.group(0)!);
  }

  static ScannedItem? _parseLine(String raw, bool requirePrice, int index) {
    // "Milk 2L qty 2 480.00": a quantity written as "qty 2" is a count like "x2". (A header
    // line such as "Description Qty Rate" has no number after qty and is still noise.)
    var line = raw.replaceFirstMapped(
        RegExp(r'\s+qty\.?:?\s*(\d{1,3})(?![\d.,]*\d)', caseSensitive: false),
        (m) => ' x${m.group(1)}');
    if (_noise.hasMatch(line)) return null;
    line = line.replaceFirst(RegExp(r'^\d{1,3}[.)]\s+'), '');

    // Explicit count: "2 x Eggs" or "Chips x3".
    double? count;
    final lead =
        RegExp(r'^(\d{1,3})\s*[x\u00d7]\s+', caseSensitive: false).firstMatch(line);
    if (lead != null) {
      count = double.parse(lead.group(1)!);
      line = line.substring(lead.end);
    }
    final xm = RegExp(r'\s[x\u00d7]\s*(\d{1,3})(?=\s|$)', caseSensitive: false)
        .firstMatch(line);
    if (xm != null && count == null) {
      count = double.parse(xm.group(1)!);
      line = line.substring(0, xm.start) + line.substring(xm.end);
    }

    // Trailing numbers are quantity / unit price / line total.
    final tail = _priceTail.firstMatch(line);
    var tokens = <String>[];
    if (tail != null) {
      tokens = _number
          .allMatches(tail.group(1)!)
          .map((m) => m.group(0)!)
          .toList();
      line = line.substring(0, tail.start);
    }
    if (requirePrice && tokens.isEmpty) return null;

    // With two or more trailing numbers, a small whole number is the count.
    if (count == null && tokens.length >= 2) {
      for (final t in tokens) {
        if (!t.contains('.') && !t.contains(',')) {
          final n = int.tryParse(t); // garbled OCR can give a number too big for an int
          if (n != null && n >= 1 && n <= 99) {
            count = n.toDouble();
            break;
          }
        }
      }
    }

    // Pack size such as "1L" or "5 kg".
    double? size;
    var unit = 'pcs';
    final s = _sizeRe.firstMatch(line);
    if (s != null) {
      size = double.parse(s.group(1)!.replaceAll(',', '.'));
      unit = _units[s.group(2)!.toLowerCase()] ?? 'pcs';
      line = '${line.substring(0, s.start)} ${line.substring(s.end)}';
    }
    final rawQuantity = size != null ? (count ?? 1) * size : (count ?? 1);
    // Garbled OCR can give a huge or zero amount: that is not an item.
    // Over the per-unit limit (50, or 50000 for g and ml) is not a real purchase either.
    final quantity = cleanQuantity(rawQuantity, unit);
    if (quantity == null || quantity <= 0) return null;

    var name = line.replaceAll(RegExp(r"[^A-Za-z0-9\s&'\-]"), ' ');
    name = name.replaceAll(RegExp(r'\b\d+\b'), ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    name = name.replaceAll(RegExp(r'^[-&\s]+|[-&\s]+$'), '');

    final letters = RegExp(r'[A-Za-z]').allMatches(name).length;
    if (letters < 3 || name.split(' ').length > 6 || name.length > 40) {
      return null;
    }
    name = name
        .split(' ')
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');

    final category = VoiceCommandParser.guessCategory(name, unit: unit);
    // Without prices there is little to tell a shopping list from random text (a phone
    // screenshot, a page of a book), so keep only lines that look like groceries: a
    // recognised food or household word, an explicit quantity or unit, or a price of
    // its own (a receipt where OCR kept just one price) (TC-13).
    final hasPrice = tokens.isNotEmpty && _decimalPrice.hasMatch(tokens.last);
    if (!requirePrice &&
        category == ItemCategory.other &&
        count == null &&
        size == null &&
        !hasPrice) {
      return null;
    }

    return ScannedItem(
      id: 'scan_$index',
      name: name,
      quantity: quantity,
      unit: unit,
      category: category,
      source: raw,
    );
  }
}
