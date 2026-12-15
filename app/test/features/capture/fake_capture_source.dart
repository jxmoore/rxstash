import 'dart:collection';

import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/capture/capture_source.dart';

/// [CaptureSource] that returns queued results, one list per [pick] call,
/// and an empty list (cancelled) once the queue is empty.
class FakeCaptureSource implements CaptureSource {
  new({
    this.supportsDrop = false,
    Iterable<List<CapturedFile>> results = const [],
  }) : _results = Queue.of(results);

  final Queue<List<CapturedFile>> _results;

  /// Actions passed to [pick], in order.
  final List<CaptureAction> picks = [];

  @override
  final bool supportsDrop;

  static const scan = CaptureOption(
    action: CaptureAction.scan,
    label: 'Scan receipt',
    icon: Icons.document_scanner_outlined,
  );

  static const files = CaptureOption(
    action: CaptureAction.files,
    label: 'Choose files',
    icon: Icons.folder_open_outlined,
  );

  @override
  List<CaptureOption> get options =>
      supportsDrop ? const [files] : const [scan, files];

  @override
  CaptureOption get retakeOption => options.first;

  /// Queues the result of a later [pick].
  void enqueue(List<CapturedFile> files) => _results.add(files);

  @override
  Future<List<CapturedFile>> pick(CaptureAction action) async {
    picks.add(action);
    return _results.isEmpty ? const [] : _results.removeFirst();
  }
}
