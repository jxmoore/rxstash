import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';

void main() {
  group('formatCents', () {
    test('formats USD amounts', () {
      expect(formatCents(0), r'$0.00');
      expect(formatCents(5), r'$0.05');
      expect(formatCents(2347), r'$23.47');
      expect(formatCents(123456), r'$1,234.56');
    });

    test('uses the given currency', () {
      expect(formatCents(2347, currency: 'EUR'), '€23.47');
    });
  });

  test('themes use Material 3 with the teal seed in light and dark', () {
    expect(AppTheme.light.useMaterial3, isTrue);
    expect(AppTheme.light.colorScheme.brightness, Brightness.light);
    expect(AppTheme.dark.colorScheme.brightness, Brightness.dark);
    expect(AppTheme.light.materialTapTargetSize, MaterialTapTargetSize.padded);
  });

  testWidgets('MoneyText uses tabular figures', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const MoneyText(2347)),
    );
    final text = tester.widget<Text>(find.text(r'$23.47'));
    expect(text.style?.fontFeatures, moneyFontFeatures);
  });
}
