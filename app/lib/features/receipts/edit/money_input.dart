/// Parsing and formatting for the dollar amount field.
///
/// Everything here works on the text and integer cents directly, never on
/// floating-point numbers, so "19.99" is always exactly 1999 cents.
library;

/// Most digits accepted before the decimal point (up to $999,999,999.99),
/// which keeps cents far inside the integer range.
const int maxDollarDigits = 9;

/// Digits with optional properly grouped thousands separators, then an
/// optional decimal part.
final RegExp _amountPattern = RegExp(r'^(\d{1,3}(?:,\d{3})+|\d*)(?:\.(\d*))?$');

/// Parses a dollar amount typed by the user into cents.
///
/// Accepts `23.47`, `23`, `23.5`, `.99`, `$1,234.50` and surrounding spaces.
/// Returns null for anything else: empty text, letters, negative amounts,
/// more than two decimals, badly grouped commas, or too many digits.
int? parseDollarsToCents(String input) {
  var text = input.trim();
  if (text.startsWith(r'$')) text = text.substring(1).trimLeft();
  if (text.isEmpty) return null;

  final match = _amountPattern.firstMatch(text);
  if (match == null) return null;

  final whole = match.group(1)!.replaceAll(',', '');
  final fraction = match.group(2) ?? '';
  if (whole.isEmpty && fraction.isEmpty) return null;
  if (fraction.length > 2) return null;
  if (whole.replaceFirst(RegExp('^0+'), '').length > maxDollarDigits) {
    return null;
  }

  final dollars = whole.isEmpty ? 0 : int.parse(whole);
  final cents = int.parse(fraction.padRight(2, '0'));
  return dollars * 100 + cents;
}

/// Formats [cents] for the amount field: `123450` -> `1,234.50`.
///
/// No currency symbol (the field shows it as a prefix). Negative values are
/// shown with a leading minus, though the form never produces them.
String formatCentsForInput(int cents) {
  final negative = cents < 0;
  final abs = cents.abs();
  final dollars = (abs ~/ 100).toString();
  final fraction = (abs % 100).toString().padLeft(2, '0');

  final grouped = StringBuffer();
  for (var i = 0; i < dollars.length; i++) {
    if (i > 0 && (dollars.length - i) % 3 == 0) grouped.write(',');
    grouped.write(dollars[i]);
  }
  return '${negative ? '-' : ''}$grouped.$fraction';
}
