import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/features/receipts/status/money_parsing.dart';

void main() {
  test('parses dollars to exact cents', () {
    expect(parseDollarsToCents('23.47'), 2347);
    expect(parseDollarsToCents(r'$23.47'), 2347);
    expect(parseDollarsToCents(r' $ 1,234.5 '), 123450);
    expect(parseDollarsToCents('0.29'), 29);
    expect(parseDollarsToCents('.5'), 50);
    expect(parseDollarsToCents('7.'), 700);
    expect(parseDollarsToCents('19.99'), 1999);
    expect(parseDollarsToCents('0'), 0);
  });

  test('rejects anything else', () {
    for (final bad in [
      '',
      ' ',
      '.',
      'abc',
      '12.345',
      '-5',
      '1e3',
      '1.2.3',
      '9999999999',
    ]) {
      expect(parseDollarsToCents(bad), isNull, reason: bad);
    }
  });

  test('formats cents for editing', () {
    expect(centsToDollarsText(2347), '23.47');
    expect(centsToDollarsText(5), '0.05');
    expect(centsToDollarsText(100000), '1000.00');
  });
}
