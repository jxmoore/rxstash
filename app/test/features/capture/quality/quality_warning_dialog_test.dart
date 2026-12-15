import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/capture/quality/image_quality.dart';
import 'package:rxstash/features/capture/quality/quality_warning_dialog.dart';

const _dark = QualityReport(blurScore: 500, brightness: 10, contrast: 40);
const _blurry = QualityReport(blurScore: 5, brightness: 200, contrast: 60);

/// Pumps a button that opens the dialog and records the decision.
Future<List<QualityDecision>> pumpHost(
  WidgetTester tester,
  QualityReport report,
) async {
  final decisions = <QualityDecision>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async =>
                decisions.add(await showQualityWarning(context, report)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return decisions;
}

void main() {
  testWidgets('shows title, reason and both buttons', (tester) async {
    await pumpHost(tester, _dark);
    expect(find.text('This looks blurry or dark'), findsOneWidget);
    expect(find.text(QualityIssue.dark.message), findsOneWidget);
    expect(find.text('Retake'), findsOneWidget);
    expect(find.text('Keep anyway'), findsOneWidget);
  });

  testWidgets('names blur as the reason for a blurry capture', (tester) async {
    await pumpHost(tester, _blurry);
    expect(find.text(QualityIssue.blurry.message), findsOneWidget);
  });

  testWidgets('Retake returns retake', (tester) async {
    final decisions = await pumpHost(tester, _blurry);
    await tester.tap(find.text('Retake'));
    await tester.pumpAndSettle();
    expect(decisions, [QualityDecision.retake]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Keep anyway returns keep', (tester) async {
    final decisions = await pumpHost(tester, _blurry);
    await tester.tap(find.text('Keep anyway'));
    await tester.pumpAndSettle();
    expect(decisions, [QualityDecision.keep]);
  });

  testWidgets('dismissing counts as keep', (tester) async {
    final decisions = await pumpHost(tester, _dark);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(decisions, [QualityDecision.keep]);
  });
}
