import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/features/inbox/folder_watch_source.dart';

import '../../test_temp.dart';
import 'inbox_test_utils.dart';

void main() {
  late Directory dir;

  setUp(() => dir = tempDir('rxstash_watch_test'));
  tearDown(() => deleteTempDir(dir));

  group('StableFileGate', () {
    const debounce = Duration(milliseconds: 40);
    const stableFor = Duration(milliseconds: 40);

    test('reports a file once it stops changing', () async {
      final stable = <String>[];
      final gate = StableFileGate(
        onStable: stable.add,
        debounce: debounce,
        stableFor: stableFor,
      );
      addTearDown(gate.dispose);
      final file = writeFile(dir, 'a.pdf', pdfBytes());

      gate
        ..touch(file.path)
        ..touch(file.path);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(stable, [file.path]);
    });

    test('waits while the file keeps growing', () async {
      final stable = <String>[];
      final gate = StableFileGate(
        onStable: stable.add,
        debounce: debounce,
        stableFor: stableFor,
      );
      addTearDown(gate.dispose);
      final file = writeFile(dir, 'big.pdf', pdfBytes());
      gate.touch(file.path);

      // Keep appending (without new events) for a while.
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        file.writeAsBytesSync(pdfBytes('$i'), mode: FileMode.append);
      }
      expect(stable, isEmpty);

      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stable, [file.path]);
    });

    test('ignores empty and removed files', () async {
      final stable = <String>[];
      final gate = StableFileGate(
        onStable: stable.add,
        debounce: debounce,
        stableFor: stableFor,
        maxChecks: 3,
      );
      addTearDown(gate.dispose);
      final empty = writeFile(dir, 'empty.pdf', const []);
      final gone = writeFile(dir, 'gone.pdf', pdfBytes());
      gate
        ..touch(empty.path)
        ..touch(gone.path)
        ..forget(gone.path);
      gone.deleteSync();

      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stable, isEmpty);
    });
  });

  group('WatcherFolderWatchSource', () {
    Future<List<String>> collect(bool recursive, void Function() change) async {
      final source = WatcherFolderWatchSource(
        debounce: const Duration(milliseconds: 100),
        stableFor: const Duration(milliseconds: 100),
      );
      final seen = <String>[];
      final sub = source.watch(dir.path, recursive: recursive).listen(seen.add);
      // Give the native watcher time to start.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      change();
      for (var i = 0; i < 50 && seen.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await sub.cancel();
      return seen;
    }

    test('reports new candidate files at the top level', () async {
      final seen = await collect(false, () {
        writeFile(dir, 'scan.pdf', pdfBytes());
        writeFile(dir, 'notes.txt', pdfBytes());
        writeFile(dir, p.join('sub', 'deep.pdf'), pdfBytes('d'));
      });
      expect(seen.map(p.basename), ['scan.pdf']);
    });

    test('includes subfolders when recursive', () async {
      final seen = await collect(true, () {
        writeFile(dir, p.join('sub', 'deep.pdf'), pdfBytes('d'));
      });
      expect(seen.map(p.basename), ['deep.pdf']);
    });
  });
}
