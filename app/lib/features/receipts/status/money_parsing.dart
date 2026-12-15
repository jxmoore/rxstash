/// Largest whole-dollar part accepted, so cents always fit comfortably.
const int _maxDollarDigits = 9;

final RegExp _amountPattern = RegExp(r'^(\d*)(?:\.(\d{0,2}))?$');

/// Parses a dollar amount typed by the user into integer cents, exactly (no
/// floating point). Accepts an optional leading `$`, thousands separators,
/// and up to two decimals: `23.47`, `$1,000`, `.5`, `7.`.
///
/// Returns null if [input] is not such an amount. Zero is returned as 0; the
/// caller decides whether it is allowed.
int? parseDollarsToCents(String input) {
  var text = input.trim();
  if (text.startsWith(r'$')) text = text.substring(1).trimLeft();
  text = text.replaceAll(',', '');
  final match = _amountPattern.firstMatch(text);
  if (match == null) return null;
  final whole = match.group(1)!;
  final fraction = match.group(2) ?? '';
  if (whole.isEmpty && fraction.isEmpty) return null;
  if (whole.length > _maxDollarDigits) return null;
  final dollars = whole.isEmpty ? 0 : int.parse(whole);
  final cents = fraction.isEmpty ? 0 : int.parse(fraction.padRight(2, '0'));
  return dollars * 100 + cents;
}

/// Formats [cents] for an editable field, e.g. `2347` -> `23.47`.
String centsToDollarsText(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final fraction = (abs % 100).toString().padLeft(2, '0');
  return '$sign${abs ~/ 100}.$fraction';
}
