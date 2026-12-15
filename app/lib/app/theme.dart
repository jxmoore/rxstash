import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Brand seed color: a calm teal for "health finance".
const Color rxSeedColor = Color(0xFF1B8A7A);

/// Light and dark Material 3 themes for RxStash.
abstract final class AppTheme {
  static ThemeData get light => _build(Brightness.light);

  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: rxSeedColor,
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: colorScheme,
      // Comfortable density with large touch targets on every platform.
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: const AppBarTheme(centerTitle: false),
      navigationBarTheme: const NavigationBarThemeData(height: 72),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
      ),
      listTileTheme: const ListTileThemeData(minVerticalPadding: 12),
    );
  }
}

/// Font features for money amounts: tabular figures so columns line up.
const List<FontFeature> moneyFontFeatures = [FontFeature.tabularFigures()];

/// Returns [base] (or the theme's `titleMedium`) with tabular figures.
TextStyle moneyTextStyle(BuildContext context, [TextStyle? base]) {
  final style = base ?? Theme.of(context).textTheme.titleMedium!;
  return style.copyWith(fontFeatures: moneyFontFeatures);
}

/// Adds tabular figures to any [TextStyle].
extension MoneyTextStyleX on TextStyle {
  TextStyle get tabular => copyWith(fontFeatures: moneyFontFeatures);
}

/// Formats integer [cents] as a currency string, e.g. `2347` -> `$23.47`.
String formatCents(int cents, {String currency = 'USD', String? locale}) {
  final format = NumberFormat.simpleCurrency(
    locale: locale ?? 'en_US',
    name: currency,
  );
  return format.format(cents / 100);
}

/// Shows a money amount in tabular figures.
class MoneyText extends StatelessWidget {
  const new(this.cents, {super.key, this.currency = 'USD', this.style});

  final int cents;
  final String currency;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(
      formatCents(cents, currency: currency),
      style: moneyTextStyle(context, style),
    );
  }
}
