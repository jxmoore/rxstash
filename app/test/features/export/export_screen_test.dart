import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/export_job.dart';
import 'package:rxstash/features/export/export_runner.dart';
import 'package:rxstash/features/export/export_saver.dart';
import 'package:rxstash/features/export/export_scope.dart';

import '../../data/fixtures.dart';
import '../../test_temp.dart';
import 'export_test_data.dart';

final List<Receipt> _seed = [
  receipt(
    'a',
    amountCents: 1000,
    serviceDate: DateTime.utc(2026, 3),
  ).copyWith(attachments: const [jpg1, pdf1]),
  receipt(
    'b',
    provider: 'Bright Smiles Dental',
    category: CategoryIds.dental,
    amountCents: 2000,
    status: ReimbursementStatus.submitted,
    serviceDate: DateTime.utc(2026, 5),
  ),
  receipt(
    'c',
    provider: 'City Eye Care',
    category: CategoryIds.vision,
    amountCents: 3000,
    status: ReimbursementStatus.reimbursed,
    serviceDate: DateTime.utc(2025, 8),
  ),
];

class _FakeRunner implements ExportRunner {
  final jobs = <ExportJob>[];
  late StreamController<ExportProgress> progress;
  late Completer<ExportResult> result;
  bool cancelled = false;

  @override
  ExportTask start(ExportJob job) {
    jobs.add(job);
    progress = StreamController<ExportProgress>.broadcast();
    result = Completer<ExportResult>();
    return ExportTask(
      progress: progress.stream,
      result: result.future,
      onCancel: () {
        cancelled = true;
        if (!result.isCompleted) {
          result.completeError(const ExportCancelledException());
        }
      },
    );
  }
}

class _FakeSaver implements ExportSaver {
  new(this.dir, {this.shareFirst = false});

  final Directory dir;
  final saved = <ExportResult>[];
  final shared = <ExportResult>[];

  @override
  final bool shareFirst;

  @override
  bool get canSave => true;

  @override
  bool get canShare => true;

  @override
  Future<Directory> prepareWorkDir() async => dir;

  @override
  Future<bool> save(ExportResult result) async {
    saved.add(result);
    return true;
  }

  @override
  Future<void> share(ExportResult result, {Rect? origin}) async {
    shared.add(result);
  }
}

typedef _Harness = ({GoRouter router, _FakeRunner runner, _FakeSaver saver});

Future<_Harness> _pump(
  WidgetTester tester, {
  String initialLocation = Routes.export,
  bool shareFirst = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(800, 1400);
  addTearDown(tester.view.reset);

  final db = memoryDatabase();
  final repo = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    for (final r in _seed) {
      await repo.save(r);
    }
  });

  final router = createAppRouter(initialLocation: initialLocation);
  addTearDown(router.dispose);
  final dir = tempDir('rxstash_export_screen');
  final runner = _FakeRunner();
  final saver = _FakeSaver(dir, shareFirst: shareFirst);

  final container = ProviderContainer(
    overrides: [
      routerProvider.overrideWithValue(router),
      appDatabaseProvider.overrideWithValue(db),
      imageStoreProvider.overrideWith((ref) async => ImageStore(dir)),
      exportRunnerProvider.overrideWithValue(runner),
      exportSaverProvider.overrideWithValue(saver),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    container.dispose();
    await db.close();
    deleteTempDir(dir);
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const RxStashApp()),
  );
  await tester.pumpAndSettle();
  return (router: router, runner: runner, saver: saver);
}

String _count(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('export-count'))).data!;

String _total(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('export-total'))).data!;

Future<void> _tapSegment(WidgetTester tester, String key, String label) async {
  await tester.tap(
    find.descendant(of: find.byKey(Key(key)), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// Pumps while an export runs (its progress bar animates forever, so
/// pumpAndSettle would time out).
Future<void> _pumpRunning(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

ExportResult _result(String name) => ExportResult(
  path: '/tmp/$name',
  fileName: name,
  mime: 'application/zip',
  sizeBytes: 2048,
);

void main() {
  testWidgets('defaults to the newest tax year', (tester) async {
    await _pump(tester);
    expect(find.text('2026'), findsOneWidget);
    expect(_count(tester), '2 receipts');
    expect(_total(tester), r'$30.00');
    expect(find.text('2 attachments'), findsOneWidget);
  });

  testWidgets('picking another year updates the counts', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('export-year')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2025').last);
    await tester.pumpAndSettle();
    expect(_count(tester), '1 receipt');
    expect(_total(tester), r'$30.00');
  });

  testWidgets('all time, status and category narrow the scope', (tester) async {
    await _pump(tester);
    await _tapSegment(tester, 'export-period', 'All time');
    expect(_count(tester), '3 receipts');
    expect(_total(tester), r'$60.00');

    await _tapSegment(tester, 'export-status', 'Outstanding');
    expect(_count(tester), '2 receipts');
    expect(_total(tester), r'$30.00');

    await tester.tap(find.byKey(const Key('export-category-dental')));
    await tester.pumpAndSettle();
    expect(_count(tester), '1 receipt');
    expect(_total(tester), r'$20.00');

    await tester.tap(find.byKey(const Key('export-category-all')));
    await _tapSegment(tester, 'export-status', 'Reimbursed');
    expect(_count(tester), '1 receipt');
    expect(_total(tester), r'$30.00');
  });

  testWidgets('nothing to export disables the button', (tester) async {
    await _pump(tester);
    await _tapSegment(tester, 'export-status', 'Reimbursed');
    expect(find.text('No receipts match'), findsOneWidget);
    final button = tester.widget<ButtonStyleButton>(
      find.byKey(const Key('export-start')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('exports the selected receipts passed as route extra', (
    tester,
  ) async {
    final h = await _pump(tester, initialLocation: Routes.home);
    unawaited(h.router.push(Routes.export, extra: ['a', 'c']));
    await tester.pumpAndSettle();

    expect(find.text('Only the 2 selected receipts'), findsOneWidget);
    expect(_count(tester), '2 receipts');
    expect(_total(tester), r'$40.00');

    await tester.tap(find.byKey(const Key('export-use-selection')));
    await tester.pumpAndSettle();
    expect(_count(tester), '2 receipts');
    expect(_total(tester), r'$30.00');

    await tester.tap(find.byKey(const Key('export-use-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export-start')));
    await _pumpRunning(tester);
    expect([for (final r in h.runner.jobs.single.receipts) r.id], ['c', 'a']);
    expect(h.runner.jobs.single.fileStem, 'rxstash-selected');
  });

  testWidgets('runs, shows progress, then offers to save', (tester) async {
    final h = await _pump(tester);
    await _tapSegment(tester, 'export-format', 'PDF');
    await tester.tap(find.byKey(const Key('export-start')));
    await _pumpRunning(tester);

    final job = h.runner.jobs.single;
    expect(job.format, ExportFormat.pdf);
    expect(job.fileStem, 'rxstash-2026');
    expect([for (final r in job.receipts) r.id], ['a', 'b']);
    expect(job.categoryLabels[CategoryIds.dental], 'Dental');
    expect(find.byKey(const Key('export-progress')), findsOneWidget);

    h.runner.progress.add(const ExportProgress(1, 3));
    await tester.pump();
    expect(find.text('Exporting 1 of 3…'), findsOneWidget);

    h.runner.result.complete(_result('rxstash-2026.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('rxstash-2026.pdf'), findsOneWidget);
    expect(h.saver.saved.single.fileName, 'rxstash-2026.pdf');
    expect(find.text('Saved rxstash-2026.pdf'), findsOneWidget);

    await tester.tap(find.byKey(const Key('export-share')));
    await tester.pumpAndSettle();
    expect(h.saver.shared, hasLength(1));
  });

  testWidgets('on phones the share sheet opens first', (tester) async {
    final h = await _pump(tester, shareFirst: true);
    await tester.tap(find.byKey(const Key('export-start')));
    await _pumpRunning(tester);
    h.runner.result.complete(_result('rxstash-2026.zip'));
    await tester.pumpAndSettle();
    expect(h.saver.shared, hasLength(1));
    expect(h.saver.saved, isEmpty);
    expect(find.text('Save to device'), findsOneWidget);
  });

  testWidgets('cancel stops the export', (tester) async {
    final h = await _pump(tester);
    await tester.tap(find.byKey(const Key('export-start')));
    await _pumpRunning(tester);
    await tester.tap(find.byKey(const Key('export-cancel')));
    await tester.pumpAndSettle();

    expect(h.runner.cancelled, isTrue);
    expect(find.text('Export cancelled'), findsOneWidget);
    expect(find.byKey(const Key('export-progress')), findsNothing);
    expect(find.byKey(const Key('export-start')), findsOneWidget);
  });
}
