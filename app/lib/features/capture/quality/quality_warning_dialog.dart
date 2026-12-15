import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/capture/quality/image_quality.dart';

/// What the user chose in the quality warning.
enum QualityDecision {
  /// Discard this capture and take it again.
  retake,

  /// Use the capture as is.
  keep,
}

/// Asks whether to retake a capture that [report] flags as poor.
///
/// Never blocks saving: dismissing the dialog (back button, tapping outside)
/// counts as [QualityDecision.keep].
Future<QualityDecision> showQualityWarning(
  BuildContext context,
  QualityReport report,
) async {
  final decision = await showDialog<QualityDecision>(
    context: context,
    builder: (context) => QualityWarningDialog(report: report),
  );
  return decision ?? QualityDecision.keep;
}

/// Material 3 dialog offering Retake or Keep anyway.
class QualityWarningDialog extends StatelessWidget {
  const new({required this.report, super.key});

  final QualityReport report;

  @override
  Widget build(BuildContext context) {
    final reason = (report.primaryIssue ?? QualityIssue.blurry).message;
    return AlertDialog(
      icon: const Icon(Icons.photo_camera_outlined),
      title: const Text('This looks blurry or dark'),
      content: Text(reason),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(QualityDecision.keep),
          child: const Text('Keep anyway'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(QualityDecision.retake),
          child: const Text('Retake'),
        ),
      ],
    );
  }
}
