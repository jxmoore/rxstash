import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';
import 'package:rxstash/features/reimburse/packet/packet_actions.dart';
import 'package:rxstash/features/reimburse/packet/packet_service.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';
import '../../test_temp.dart';

/// Records packet generation instead of building a PDF.
class FakePacketService implements PacketService {
  new(this._batches, this._dir);

  final BatchRepository _batches;
  final Directory _dir;
  final List<({String batchId, List<String> receiptIds})> generated = [];

  @override
  Future<File> generate(
    ReimbursementBatch batch,
    List<Receipt> receipts,
    CategoryLookup categories,
  ) async {
    generated.add((
      batchId: batch.id,
      receiptIds: [for (final r in receipts) r.id],
    ));
    final name = '${batch.id}.pdf';
    await _batches.setPacket(batch.id, name);
    return File(p.join(_dir.path, name));
  }

  @override
  Future<File?> fileOf(ReimbursementBatch batch) async =>
      batch.packet == null ? null : File(p.join(_dir.path, batch.packet));
}

/// Records what the batch screen asked the platform to do with a packet.
class FakePacketActions implements PacketActions {
  final List<String> opened = [];
  final List<({String path, String fileName})> shared = [];
  final List<({String path, String fileName})> saved = [];
  final List<({String path, String name})> printed = [];

  @override
  bool get canShare => true;

  @override
  bool get canSaveCopy => true;

  @override
  Future<String?> open(String path) async {
    opened.add(path);
    return null;
  }

  @override
  Future<void> share(
    String path, {
    required String fileName,
    Rect? origin,
  }) async => shared.add((path: path, fileName: fileName));

  @override
  Future<bool> saveCopy(String path, {required String fileName}) async {
    saved.add((path: path, fileName: fileName));
    return true;
  }

  @override
  Future<void> print(String path, {required String name}) async =>
      printed.add((path: path, name: name));
}

/// Everything a Reimburse widget test needs.
class ReimburseHarness {
  new({
    required this.db,
    required this.receipts,
    required this.batches,
    required this.router,
    required this.packets,
    required this.actions,
  });

  final AppDatabase db;
  final ReceiptRepository receipts;
  final BatchRepository batches;
  final GoRouter router;
  final FakePacketService packets;
  final FakePacketActions actions;
}

/// Pumps the app at [location] (default the Reimburse tab) with
/// [receiptsToSave] in an in-memory database. [seed] then sets up batches;
/// its repository stamps each change one minute after the last, so
/// "newest first" is deterministic.
Future<ReimburseHarness> pumpReimburse(
  WidgetTester tester, {
  List<Receipt> receiptsToSave = const [],
  Future<void> Function(BatchRepository batches)? seed,
  String location = Routes.reimburse,
  Size size = const Size(400, 1400),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final temp = tempDir('rxstash_reimburse_');
  addTearDown(() => deleteTempDir(temp));

  final db = memoryDatabase();
  final receipts = LocalReceiptRepository(db);
  var tick = DateTime.utc(2026, 12);
  final seeder = LocalBatchRepository(
    db,
    clock: () => tick = tick.add(const Duration(minutes: 1)),
  );
  for (final r in receiptsToSave) {
    await receipts.save(r);
  }
  await seed?.call(seeder);

  final router = createAppRouter(initialLocation: location);
  addTearDown(router.dispose);
  final batches = LocalBatchRepository(db);
  final packets = FakePacketService(batches, temp);
  final actions = FakePacketActions();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        routerProvider.overrideWithValue(router),
        appDatabaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWith((ref) async => ImageStore(temp)),
        packetServiceProvider.overrideWithValue(packets),
        packetActionsProvider.overrideWithValue(actions),
      ],
      child: const RxStashApp(),
    ),
  );
  addTearDown(() => closeDatabase(tester, db));
  await tester.pumpAndSettle();

  return ReimburseHarness(
    db: db,
    receipts: receipts,
    batches: batches,
    router: router,
    packets: packets,
    actions: actions,
  );
}

/// Scrolls [finder] into view and taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
