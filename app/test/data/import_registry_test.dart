import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/import_registry.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/imported_file.dart';

import 'fixtures.dart';

const String hashA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String hashB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

void main() {
  late AppDatabase db;
  late DateTime now;
  late LocalImportRegistry registry;

  setUp(() {
    db = memoryDatabase();
    now = DateTime.utc(2026, 12, 15, 9);
    registry = LocalImportRegistry(db, clock: () => now);
  });
  tearDown(() => db.close());

  test('unknown hashes are not known', () async {
    expect(await registry.isKnown(hashA), isFalse);
    expect(await registry.get(hashA), isNull);
  });

  test('record makes a hash known, case-insensitively', () async {
    await registry.record(
      sha256: hashA.toUpperCase(),
      originalPath: r'C:\Scans\a.pdf',
      source: ImportSource.watched,
      receiptId: '01A',
    );
    expect(await registry.isKnown(hashA), isTrue);
    expect(
      await registry.get(hashA),
      ImportedFile(
        sha256: hashA,
        originalPath: r'C:\Scans\a.pdf',
        source: ImportSource.watched,
        importedAt: now,
        receiptId: '01A',
      ),
    );
  });

  test('recording again updates but keeps importedAt', () async {
    await registry.record(
      sha256: hashA,
      originalPath: 'a.jpg',
      source: ImportSource.share,
    );
    final first = now;
    now = now.add(const Duration(hours: 1));
    await registry.dismiss(hashA);
    await registry.record(
      sha256: hashA,
      originalPath: 'b.jpg',
      source: ImportSource.manual,
      receiptId: '01B',
    );
    final file = (await registry.get(hashA))!;
    expect(file.importedAt, first);
    expect(file.originalPath, 'b.jpg');
    expect(file.source, ImportSource.manual);
    expect(file.receiptId, '01B');
    expect(file.dismissed, isFalse);
  });

  test('dismiss records new hashes and flags known ones', () async {
    await registry.dismiss(hashB, originalPath: 'scan.png');
    final b = (await registry.get(hashB))!;
    expect(b.dismissed, isTrue);
    expect(b.source, ImportSource.watched);
    expect(b.originalPath, 'scan.png');
    expect(await registry.isKnown(hashB), isTrue);

    await registry.record(
      sha256: hashA,
      originalPath: 'a.jpg',
      source: ImportSource.share,
      receiptId: '01A',
    );
    await registry.dismiss(hashA, originalPath: 'ignored');
    final a = (await registry.get(hashA))!;
    expect(a.dismissed, isTrue);
    expect(a.originalPath, 'a.jpg');
    expect(a.receiptId, '01A');
  });

  test('knownAmong filters a list of hashes', () async {
    await registry.record(
      sha256: hashA,
      originalPath: 'a',
      source: ImportSource.watched,
    );
    await registry.dismiss(hashB);
    final many = [
      for (var i = 0; i < 1200; i++) i.toRadixString(16).padLeft(64, '0'),
    ];
    expect(await registry.knownAmong([...many, hashA, hashB.toUpperCase()]), {
      hashA,
      hashB,
    });
  });

  test('importRegistryProvider uses the overridden database', () {
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    expect(container.read(importRegistryProvider), isA<LocalImportRegistry>());
  });
}
