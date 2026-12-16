import 'package:rxstash/ai/ocr.dart';

/// Sorts OCR lines into reading order: top to bottom, then left to right.
///
/// Lines whose vertical centers are within half a line height of a row's
/// center share that row (a receipt's "TOTAL ..... 12.34" often comes back as
/// two lines); each row is then read left to right. Lines with empty text are
/// dropped.
List<OcrLine> sortReadingOrder(Iterable<OcrLine> lines) {
  final byCenter = lines.where((l) => l.text.trim().isNotEmpty).toList()
    ..sort((a, b) {
      final c = _centerY(a).compareTo(_centerY(b));
      return c != 0 ? c : a.left.compareTo(b.left);
    });

  final rows = <_Row>[];
  for (final line in byCenter) {
    final row = rows.isEmpty ? null : rows.last;
    if (row != null && row.accepts(line)) {
      row.add(line);
    } else {
      rows.add(_Row(line));
    }
  }

  return [
    for (final row in rows)
      ...(row.lines..sort((a, b) => a.left.compareTo(b.left))),
  ];
}

double _centerY(OcrLine l) => l.top + l.height / 2;

class _Row {
  new(OcrLine first) {
    add(first);
  }

  final List<OcrLine> lines = [];
  double _centerSum = 0;
  double _heightSum = 0;

  double get center => _centerSum / lines.length;
  double get height => _heightSum / lines.length;

  bool accepts(OcrLine line) {
    final lineHeight = (height + line.height) / 2;
    return (_centerY(line) - center).abs() <= lineHeight / 2;
  }

  void add(OcrLine line) {
    lines.add(line);
    _centerSum += _centerY(line);
    _heightSum += line.height;
  }
}
