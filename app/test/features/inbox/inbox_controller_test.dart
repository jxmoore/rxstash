import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/features/inbox/inbox_controller.dart';
import 'package:rxstash/features/inbox/inbox_item.dart';
import 'package:rxstash/features/inbox/incoming_share_source.dart';

import '../../data/fixtures.dart';
import 'inbox_test_utils.dart';

void main() {
  group('inbox_item helpers', () {
    test('sha256OfFile hashes the contents as lowercase hex', () async {
      final fx = InboxFixture();
      addTearDown(fx.dispose);
      final file = writeFile(fx.watched, 'a.pdf', utf8.encode('abc'));
      expect(
        await sha256OfFile(file),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('isInboxCandidate accepts images and PDFs only', () {
      for (final name in [
        'a.jpg',
        'b.JPEG',
        'c.png',
        'd.webp',
        'e.heic',
        'f.PDF',
      ]) {
        expect(isInboxCandidate(name), isTrue, reason: name);
      }
      for (final name in [
        'a.txt',
        'b.docx',
        '.hidden.jpg',
        r'~$lock.pdf',
        'scan.pdf.tmp',
        'noext',
      ]) {
        expect(isInboxCandidate(name), isFalse, reason: name);
      }
    });

    test('formatFileSize', () {
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1536), '1.5 KB');
      expect(formatFileSize(5 * 1024 * 1024), '5.0 MB');
      expect(formatFileSize(300 * 1024), '300 KB');
    });
  });

  group('InboxController', () {
    late InboxFixture fx;
    late ProviderContainer container;
    late InboxController inbox;

    setUp(() {
      fx = InboxFixture();
      container = fx.container();
      inbox = container.read(inboxProvider.notifier);
    });

    tearDown(() async {
      container.dispose();
      await fx.dispose();
    });

    List<InboxItem> items() => container.read(inboxProvider);

    test('offer adds a file once, with its hash, size and source', () async {
      final file = writeFile(fx.watched, 'scan.png', pngBytes());
      final item = await inbox.offer(file, ImportSource.watched);

      expect(item, isNotNull);
      expect(item!.path, file.path);
      expect(item.size, file.lengthSync());
      expect(item.sha256, await sha256OfFile(file));
      expect(item.source, ImportSource.watched);
      expect(items(), [item]);
      expect(container.read(pendingInboxCountProvider), 1);

      // Same file again, and a copy with the same bytes: ignored.
      expect(await inbox.offer(file, ImportSource.watched), isNull);
      final copy = writeFile(fx.watched, 'copy.png', pngBytes());
      expect(await inbox.offer(copy, ImportSource.watched), isNull);
      expect(items(), hasLength(1));
    });

    test('offer of concurrent duplicates adds one item', () async {
      final a = writeFile(fx.watched, 'a.pdf', pdfBytes());
      final b = writeFile(fx.watched, 'b.pdf', pdfBytes());
      await Future.wait([
        inbox.offer(a, ImportSource.watched),
        inbox.offer(b, ImportSource.watched),
      ]);
      expect(items(), hasLength(1));
    });

    test('offer skips files already imported into a saved receipt', () async {
      final file = writeFile(fx.watched, 'old.pdf', pdfBytes('old'));
      await container.read(receiptRepositoryProvider).save(receipt('r1'));
      await container
          .read(importRegistryProvider)
          .record(
            sha256: await sha256OfFile(file),
            originalPath: file.path,
            source: ImportSource.watched,
            receiptId: 'r1',
          );
      expect(await inbox.offer(file, ImportSource.watched), isNull);
      expect(items(), isEmpty);
    });

    test('offer brings back a file whose receipt was never saved', () async {
      final file = writeFile(fx.watched, 'cancelled.pdf', pdfBytes('c'));
      await container
          .read(importRegistryProvider)
          .record(
            sha256: await sha256OfFile(file),
            originalPath: file.path,
            source: ImportSource.watched,
            receiptId: 'never-saved',
          );
      expect(await inbox.offer(file, ImportSource.watched), isNotNull);
    });

    test('offer skips empty and unsupported files', () async {
      final empty = writeFile(fx.watched, 'empty.pdf', const []);
      final text = writeFile(fx.watched, 'notes.txt', utf8.encode('hi'));
      expect(await inbox.offer(empty, ImportSource.watched), isNull);
      expect(await inbox.offer(text, ImportSource.watched), isNull);
      expect(
        await inbox.offer(
          File(p.join(fx.watched.path, 'gone.pdf')),
          ImportSource.watched,
        ),
        isNull,
      );
    });

    test('scanFolder finds candidates, deduplicates and respects '
        'subfolders', () async {
      writeFile(fx.watched, 'a.pdf', pdfBytes('a'));
      writeFile(fx.watched, 'b.png', pngBytes());
      writeFile(fx.watched, 'b-copy.png', pngBytes());
      writeFile(fx.watched, 'readme.txt', utf8.encode('x'));
      writeFile(fx.watched, p.join('sub', 'c.pdf'), pdfBytes('c'));

      final top = await inbox.scanFolder(
        fx.watched,
        recursive: false,
        source: ImportSource.watched,
      );
      expect(top.map((i) => i.name), ['a.pdf', 'b-copy.png']);

      final deep = await inbox.scanFolder(
        fx.watched,
        recursive: true,
        source: ImportSource.watched,
      );
      expect(deep.map((i) => i.name), ['c.pdf']);
      expect(items(), hasLength(3));

      // Nothing in the watched folder was moved or deleted.
      expect(
        fx.watched
            .listSync(recursive: true)
            .whereType<File>()
            .map((f) => p.basename(f.path))
            .toSet(),
        {'a.pdf', 'b.png', 'b-copy.png', 'readme.txt', 'c.pdf'},
      );
    });

    test('scanFolder of a missing folder adds nothing', () async {
      final added = await inbox.scanFolder(
        Directory(p.join(fx.root.path, 'missing')),
        recursive: true,
        source: ImportSource.watched,
      );
      expect(added, isEmpty);
    });

    test('createReceipt from one file stores it and records it', () async {
      final file = writeFile(fx.watched, 'scan.png', pngBytes());
      final item = (await inbox.offer(file, ImportSource.watched))!;

      final draft = await inbox.createReceipt([item]);

      expect(draft.attachments, hasLength(1));
      expect(draft.attachments.single.mime, 'image/jpeg');
      expect(
        fx.store
            .fileFor(draft.receiptId, draft.attachments.single)
            .existsSync(),
        isTrue,
      );
      final record = await container
          .read(importRegistryProvider)
          .get(item.sha256);
      expect(record!.receiptId, draft.receiptId);
      expect(record.source, ImportSource.watched);
      expect(record.dismissed, isFalse);
      expect(items(), isEmpty);
      // The watched-folder original is left alone.
      expect(file.existsSync(), isTrue);

      // Until the form is saved, a rescan offers it again (the form may
      // have been cancelled).
      Future<List<InboxItem>> rescan() => inbox.scanFolder(
        fx.watched,
        recursive: false,
        source: ImportSource.watched,
      );
      expect(await rescan(), hasLength(1));
      inbox.hide(items());

      // Once the receipt is saved, it isn't offered again.
      await container
          .read(receiptRepositoryProvider)
          .save(receipt(draft.receiptId));
      container.invalidate(inboxProvider);
      inbox = container.read(inboxProvider.notifier);
      expect(await rescan(), isEmpty);
    });

    test('createReceipt from several files makes one receipt with pages in '
        'order', () async {
      final a = (await inbox.offer(
        writeFile(fx.watched, 'page1.pdf', pdfBytes('1')),
        ImportSource.watched,
      ))!;
      final b = (await inbox.offer(
        writeFile(fx.watched, 'page2.png', pngBytes(shade: 90)),
        ImportSource.watched,
      ))!;
      final c = (await inbox.offer(
        writeFile(fx.watched, 'other.png', pngBytes(shade: 30)),
        ImportSource.watched,
      ))!;

      final draft = await inbox.createReceipt([a, b]);

      expect(draft.attachments.map((x) => x.mime), [
        'application/pdf',
        'image/jpeg',
      ]);
      final registry = container.read(importRegistryProvider);
      expect((await registry.get(a.sha256))!.receiptId, draft.receiptId);
      expect((await registry.get(b.sha256))!.receiptId, draft.receiptId);
      expect(await registry.isKnown(c.sha256), isFalse);
      expect(items(), [c]);
    });

    test('createReceipt with an unreadable image stores nothing', () async {
      final good = (await inbox.offer(
        writeFile(fx.watched, 'good.pdf', pdfBytes('g')),
        ImportSource.watched,
      ))!;
      final heic = (await inbox.offer(
        writeFile(fx.watched, 'photo.heic', utf8.encode('not really heic')),
        ImportSource.watched,
      ))!;

      await expectLater(
        inbox.createReceipt([good, heic]),
        throwsA(
          isA<InboxImportException>().having(
            (e) => e.message,
            'message',
            contains('photo.heic'),
          ),
        ),
      );
      expect(items(), hasLength(2));
      expect(
        await container.read(importRegistryProvider).isKnown(good.sha256),
        isFalse,
      );
      expect(
        fx.imagesDir.existsSync()
            ? fx.imagesDir.listSync().whereType<Directory>()
            : const <Directory>[],
        isEmpty,
      );
    });

    test('createReceipt for a file that vanished removes it', () async {
      final file = writeFile(fx.watched, 'tmp.pdf', pdfBytes('t'));
      final item = (await inbox.offer(file, ImportSource.watched))!;
      file.deleteSync();
      await expectLater(
        inbox.createReceipt([item]),
        throwsA(isA<InboxImportException>()),
      );
      expect(items(), isEmpty);
    });

    test('commitDismiss records the dismissal; the file is kept', () async {
      final file = writeFile(fx.watched, 'junk.pdf', pdfBytes('j'));
      final item = (await inbox.offer(file, ImportSource.watched))!;

      await inbox.commitDismiss([item]);

      expect(items(), isEmpty);
      final record = await container
          .read(importRegistryProvider)
          .get(item.sha256);
      expect(record!.dismissed, isTrue);
      expect(file.existsSync(), isTrue);
      expect(await inbox.offer(file, ImportSource.watched), isNull);
    });

    test('hide and undoDismiss put the item back without recording', () async {
      final item = (await inbox.offer(
        writeFile(fx.watched, 'x.pdf', pdfBytes('x')),
        ImportSource.watched,
      ))!;

      inbox.hide([item]);
      expect(items(), isEmpty);
      // While hidden, the same file is not offered again.
      expect(await inbox.offer(File(item.path), ImportSource.watched), isNull);

      inbox.undoDismiss([item]);
      expect(items(), [item]);
      expect(
        await container.read(importRegistryProvider).isKnown(item.sha256),
        isFalse,
      );
    });

    test('importShared copies into the app inbox folder, once', () async {
      final shareCache = Directory(p.join(fx.root.path, 'share_cache'))
        ..createSync();
      final shared = writeFile(shareCache, 'IMG_1.png', pngBytes());
      final noExt = writeFile(shareCache, 'document', pdfBytes('s'));

      final added = await inbox.importShared([
        SharedFile(path: shared.path, mimeType: 'image/png'),
        SharedFile(path: noExt.path, mimeType: 'application/pdf'),
        SharedFile(path: shared.path, mimeType: 'image/png'),
        const SharedFile(path: 'missing.png'),
      ]);

      expect(added, hasLength(2));
      for (final item in added) {
        expect(p.isWithin(fx.inboxDir.path, item.path), isTrue);
        expect(File(item.path).existsSync(), isTrue);
        expect(item.source, ImportSource.share);
      }
      expect(added.last.name, endsWith('document.pdf'));

      // Sharing it again is a no-op.
      expect(
        await inbox.importShared([SharedFile(path: shared.path)]),
        isEmpty,
      );

      // The copy is ours: deleted once dismissed or imported.
      await inbox.commitDismiss([added.first]);
      expect(File(added.first.path).existsSync(), isFalse);
      final draft = await inbox.createReceipt([added.last]);
      expect(draft.attachments.single.mime, 'application/pdf');
      // Kept until the receipt is saved, in case the form is cancelled;
      // the next scan after saving cleans it up.
      expect(File(added.last.path).existsSync(), isTrue);
      await container
          .read(receiptRepositoryProvider)
          .save(receipt(draft.receiptId));
      expect(
        await inbox.offer(File(added.last.path), ImportSource.share),
        isNull,
      );
      expect(File(added.last.path).existsSync(), isFalse);
      // The sender's file is untouched.
      expect(shared.existsSync(), isTrue);
    });

    test('importShared skips files that are not images or PDFs', () async {
      final shareCache = Directory(p.join(fx.root.path, 'share_cache'))
        ..createSync();
      final text = writeFile(shareCache, 'note', utf8.encode('hello'));
      final added = await inbox.importShared([
        SharedFile(path: text.path, mimeType: 'text/plain'),
      ]);
      expect(added, isEmpty);
    });
  });
}
