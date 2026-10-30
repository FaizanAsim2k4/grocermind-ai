import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Turns a receipt photo into plain text.
///
/// The app talks only to this interface, so the engine can be swapped later
/// (for example a BackendOcrEngine that calls POST /api/ocr/scan on the Django
/// server, where Tesseract runs) without touching any screen.
abstract class OcrEngine {
  Future<String> recognize(String imagePath);
  Future<void> dispose();
}

/// On-device OCR using Google ML Kit. Free, offline, no API key.
///
/// Receipts print prices in a column next to the item name, and ML Kit returns
/// them as separate lines. We group lines that sit on the same row so that
/// "Olpers Milk 1L" and "480.00" come back as one line.
class MlKitOcrEngine implements OcrEngine {
  final TextRecognizer _recognizer =
      TextRecognizer(script: TextRecognitionScript.latin);

  @override
  Future<String> recognize(String imagePath) async {
    final result =
        await _recognizer.processImage(InputImage.fromFilePath(imagePath));

    final lines = <TextLine>[];
    for (final block in result.blocks) {
      lines.addAll(block.lines);
    }
    if (lines.isEmpty) return '';

    lines.sort((a, b) =>
        a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy));

    final heights = lines.map((l) => l.boundingBox.height).toList()..sort();
    final tolerance = heights[heights.length ~/ 2] * 0.6;

    final rows = <List<TextLine>>[];
    for (final line in lines) {
      if (rows.isNotEmpty &&
          (line.boundingBox.center.dy - _rowY(rows.last)).abs() <= tolerance) {
        rows.last.add(line);
      } else {
        rows.add([line]);
      }
    }

    return rows.map((row) {
      row.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
      return row.map((l) => l.text).join('   ');
    }).join('\n');
  }

  static double _rowY(List<TextLine> row) =>
      row.map((l) => l.boundingBox.center.dy).reduce((a, b) => a + b) /
      row.length;

  @override
  Future<void> dispose() => _recognizer.close();
}
