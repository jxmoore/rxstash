import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_reading_order.dart';

OcrLine line(String text, double left, double top, {double height = 20}) =>
    OcrLine(text: text, left: left, top: top, width: 100, height: height);

List<String> texts(List<OcrLine> lines) => [for (final l in lines) l.text];

void main() {
  test('orders lines top to bottom', () {
    final sorted = sortReadingOrder([
      line('third', 10, 200),
      line('first', 10, 10),
      line('second', 10, 100),
    ]);
    expect(texts(sorted), ['first', 'second', 'third']);
  });

  test('reads a row left to right when centers are close', () {
    // "TOTAL" and its amount come back as two lines a few pixels apart.
    final sorted = sortReadingOrder([
      line('12.34', 300, 104),
      line('TOTAL', 10, 100),
      line('Thank you', 10, 140),
      line('Header', 10, 50),
    ]);
    expect(texts(sorted), ['Header', 'TOTAL', '12.34', 'Thank you']);
  });

  test('a right-hand line slightly higher still follows the left one', () {
    final sorted = sortReadingOrder([
      line(r'$5.00', 400, 95),
      line('Copay', 20, 100),
    ]);
    expect(texts(sorted), ['Copay', r'$5.00']);
  });

  test('lines more than half a line height apart are separate rows', () {
    final sorted = sortReadingOrder([
      line('right, lower', 300, 112),
      line('left, upper', 10, 100),
    ]);
    expect(texts(sorted), ['left, upper', 'right, lower']);
  });

  test('uses the mean height of the row and the line', () {
    // Tall heading (h=60, center 130) and a small line whose center is 20
    // lower: within half of the mean height (40 / 2 = 20).
    final sorted = sortReadingOrder([
      line('small', 400, 140),
      line('BIG', 10, 100, height: 60),
    ]);
    expect(texts(sorted), ['BIG', 'small']);
  });

  test('drops blank lines and handles empty input', () {
    expect(sortReadingOrder(const []), isEmpty);
    expect(texts(sortReadingOrder([line('  ', 0, 0), line('a', 0, 50)])), [
      'a',
    ]);
  });
}
