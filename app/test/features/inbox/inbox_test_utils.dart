import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/features/inbox/inbox_controller.dart';

import '../../data/fixtures.dart';
import '../../test_temp.dart';

/// A small valid PNG; [shade] makes the bytes (and hash) differ.
Uint8List pngBytes({int shade = 200}) => img.encodePng(
  img.Image(width: 40, height: 60)..clear(img.ColorRgb8(shade, shade, shade)),
);

/// A minimal PDF; [tag] makes the bytes (and hash) differ.
Uint8List pdfBytes([String tag = '']) => Uint8List.fromList(
  utf8.encode('%PDF-1.4\n% $tag\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n'),
);

/// Writes [bytes] to [name] under [dir] (creating subfolders).
File writeFile(Directory dir, String name, List<int> bytes) {
  final file = File(p.join(dir.path, name));
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
  return file;
}

/// Temp folders and an in-memory database wired into a container.
class InboxFixture {
  new() {
    root = tempDir('rxstash_inbox_test');
    watched = Directory(p.join(root.path, 'watched'))..createSync();
    inboxDir = Directory(p.join(root.path, 'inbox'));
    imagesDir = Directory(p.join(root.path, 'images'));
    db = memoryDatabase();
  }

  late final Directory root;
  late final Directory watched;
  late final Directory inboxDir;
  late final Directory imagesDir;
  late final AppDatabase db;

  late final ImageStore store = ImageStore(imagesDir);

  List<Override> get overrides => [
    appDatabaseProvider.overrideWithValue(db),
    imageStoreProvider.overrideWith((ref) async => store),
    inboxDirProvider.overrideWith((ref) async => inboxDir),
  ];

  ProviderContainer container([List<Override> extra = const []]) {
    final c = ProviderContainer(overrides: [...overrides, ...extra]);
    return c;
  }

  Future<void> dispose() async {
    await db.close();
    deleteTempDir(root);
  }
}
