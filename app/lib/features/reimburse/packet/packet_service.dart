import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import 'packet_builder.dart';

/// Turns a PDF attachment into one PNG per page.
typedef PdfRasterizer = Future<List<Uint8List>> Function(Uint8List pdf);

/// Builds the batch's PDF packet in an isolate.
typedef PacketPdfBuilder = Future<Uint8List> Function(PacketInput input);

/// Generates and finds batch packets (#55). Behind an interface so widget
/// tests can fake it via [packetServiceProvider].
abstract interface class PacketService {
  /// Builds the packet for [batch] holding [receipts], saves it as
  /// `packets/<batchId>.pdf`, records the file name with
  /// [BatchRepository.setPacket] and returns the file.
  Future<File> generate(
    ReimbursementBatch batch,
    List<Receipt> receipts,
    CategoryLookup categories,
  );

  /// The saved packet of [batch], or null if it has none (or the file is
  /// gone).
  Future<File?> fileOf(ReimbursementBatch batch);
}

/// The production folder for packets: `<documents>/RxStash/packets`.
Future<Directory> defaultPacketDir() async {
  final docs = await getApplicationDocumentsDirectory();
  return Directory(p.join(docs.path, 'RxStash', 'packets'));
}

/// File name a packet is shared or saved as, e.g.
/// `rxstash-batch-2026-12-15.pdf`.
String packetShareName(ReimbursementBatch batch) =>
    'rxstash-batch-'
    '${DateFormat('yyyy-MM-dd').format(batch.createdAt.toLocal())}.pdf';

/// [PacketService] that reads attachments from an [ImageStore] and writes
/// packets to a packet folder.
class LocalPacketService implements PacketService {
  new({
    required this._batches,
    required this._store,
    required this._packetDir,
    this._rasterize = rasterizeWithPrinting,
    this._build = buildPacketPdfInIsolate,
    this._today = DateTime.now,
  });

  final BatchRepository _batches;
  final Future<ImageStore> _store;
  final Future<Directory> _packetDir;
  final PdfRasterizer _rasterize;
  final PacketPdfBuilder _build;
  final DateTime Function() _today;

  /// Builds the [PacketInput] for [batch]: reads every attachment, and
  /// rasterizes PDF attachments (on this isolate: it needs the platform).
  Future<PacketInput> input(
    ReimbursementBatch batch,
    List<Receipt> receipts,
    CategoryLookup categories,
  ) async {
    final store = await _store;
    final lines = <PacketLine>[];
    for (final r in receipts) {
      final pages = <PacketPage>[];
      for (final a in r.attachments) {
        pages.addAll(await _pagesOf(store, r, a));
      }
      lines.add(
        PacketLine(
          serviceDate: r.serviceDate,
          provider: r.provider,
          description: r.description,
          category: categories.labelOf(r.category),
          amountCents: r.amountCents,
          pages: pages,
        ),
      );
    }
    return PacketInput(
      date: _today(),
      reference: batch.reference,
      currency: receipts.firstOrNull?.currency ?? 'USD',
      lines: lines,
    );
  }

  Future<List<PacketPage>> _pagesOf(
    ImageStore store,
    Receipt receipt,
    Attachment attachment,
  ) async {
    final file = store.fileFor(receipt.id, attachment);
    if (!file.existsSync()) {
      return [PacketPage(note: '${attachment.file} is missing.')];
    }
    final bytes = await file.readAsBytes();
    if (attachment.mime == 'application/pdf' || isPdf(bytes)) {
      try {
        final images = await _rasterize(bytes);
        if (images.isNotEmpty) {
          return [for (final png in images) PacketPage(image: png)];
        }
      } on Object {
        // Fall through to the note.
      }
      return [
        PacketPage(
          note:
              '${attachment.file} (PDF) could not be included. '
              'Attach it separately.',
        ),
      ];
    }
    if (attachment.mime.startsWith('image/')) {
      return [PacketPage(image: bytes)];
    }
    return [PacketPage(note: '${attachment.file} is not an image.')];
  }

  @override
  Future<File> generate(
    ReimbursementBatch batch,
    List<Receipt> receipts,
    CategoryLookup categories,
  ) async {
    final pdf = await _build(await input(batch, receipts, categories));
    final dir = await _packetDir;
    await dir.create(recursive: true);
    final name = '${batch.id}.pdf';
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(pdf, flush: true);
    await _batches.setPacket(batch.id, name);
    return file;
  }

  @override
  Future<File?> fileOf(ReimbursementBatch batch) async {
    final name = batch.packet;
    if (name == null || name.isEmpty) return null;
    final file = File(p.join((await _packetDir).path, p.basename(name)));
    return file.existsSync() ? file : null;
  }
}

/// Rasterizes [pdf] with the printing plugin at 150 dpi.
Future<List<Uint8List>> rasterizeWithPrinting(Uint8List pdf) async => [
  await for (final page in Printing.raster(pdf, dpi: 150)) await page.toPng(),
];

/// Where packets are saved. Override in tests with a temp folder.
final FutureProvider<Directory> packetDirProvider = FutureProvider<Directory>(
  (ref) => defaultPacketDir(),
);

/// The app's [PacketService]. Override in tests with a fake.
final Provider<PacketService> packetServiceProvider = Provider<PacketService>(
  (ref) => LocalPacketService(
    batches: ref.watch(batchRepositoryProvider),
    store: ref.watch(imageStoreProvider.future),
    packetDir: ref.watch(packetDirProvider.future),
  ),
);
