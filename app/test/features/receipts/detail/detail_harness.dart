import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/detail/file_actions.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';

/// Records what the detail screen asked the platform to do.
class FakeFileActions implements FileActions {
  new({this.canShare = true, this.canSaveCopy = true});

  @override
  final bool canShare;

  @override
  final bool canSaveCopy;

  final List<String> opened = [];
  final List<({String path, String mime, String fileName})> shared = [];
  final List<({String path, String mime, String fileName})> saved = [];

  @override
  Future<String?> open(String path) async {
    opened.add(path);
    return null;
  }

  @override
  Future<void> share(
    String path, {
    required String mime,
    required String fileName,
    Rect? origin,
  }) async {
    shared.add((path: path, mime: mime, fileName: fileName));
  }

  @override
  Future<bool> saveCopy(
    String path, {
    required String mime,
    required String fileName,
  }) async {
    saved.add((path: path, mime: mime, fileName: fileName));
    return true;
  }
}

/// Everything a detail/status widget test needs.
class DetailHarness {
  new({
    required this.db,
    required this.repository,
    required this.router,
    required this.store,
    required this.fileActions,
  });

  final AppDatabase db;
  final ReceiptRepository repository;
  final GoRouter router;
  final ImageStore store;
  final FakeFileActions fileActions;

  /// Writes a stand-in file for [attachment] of [receiptId] to the store.
  static File writeAttachmentFile(
    ImageStore store,
    String receiptId,
    Attachment attachment,
  ) {
    final file = store.fileFor(receiptId, attachment);
    Directory(p.dirname(file.path)).createSync(recursive: true);
    file.writeAsBytesSync([1, 2, 3, 4]);
    return file;
  }
}

/// Pumps the full app at [size], showing the detail of [receiptsToSave]'s
/// first receipt (or [location]), with an in-memory database, a temp-dir
/// image store and a [FakeFileActions].
Future<DetailHarness> pumpDetail(
  WidgetTester tester, {
  required Size size,
  List<Receipt> receiptsToSave = const [],
  String? location,
  bool writeFiles = true,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final temp = Directory.systemTemp.createTempSync('rxstash_detail_');
  addTearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });
  final store = ImageStore(temp);

  final db = memoryDatabase();
  final repository = LocalReceiptRepository(db);
  for (final r in receiptsToSave) {
    await repository.save(r);
    if (writeFiles) {
      for (final a in r.attachments) {
        DetailHarness.writeAttachmentFile(store, r.id, a);
      }
    }
  }

  final router = createAppRouter(
    initialLocation: location ?? Routes.receiptDetail(receiptsToSave.first.id),
  );
  addTearDown(router.dispose);
  final fileActions = FakeFileActions();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        routerProvider.overrideWithValue(router),
        appDatabaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWith((ref) async => store),
        fileActionsProvider.overrideWithValue(fileActions),
      ],
      child: const RxStashApp(),
    ),
  );
  addTearDown(() => closeDatabase(tester, db));
  await tester.pumpAndSettle();

  return DetailHarness(
    db: db,
    repository: repository,
    router: router,
    store: store,
    fileActions: fileActions,
  );
}

/// Scrolls [finder] into view and taps it.
Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
