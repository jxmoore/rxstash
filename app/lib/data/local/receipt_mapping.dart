import 'package:drift/drift.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/domain/receipt.dart';

/// Builds a domain [Receipt] from its database rows.
///
/// [attachments] and [tags] may come in any order; they are sorted by
/// their stored position.
Receipt receiptFromRows(
  ReceiptRow row, {
  Iterable<AttachmentRow> attachments = const [],
  Iterable<ReceiptTagRow> tags = const [],
}) {
  final sortedAttachments = attachments.toList()
    ..sort((a, b) => a.position.compareTo(b.position));
  final sortedTags = tags.toList()
    ..sort((a, b) => a.position.compareTo(b.position));
  return Receipt(
    id: row.id,
    schemaVersion: row.schemaVersion,
    serviceDate: row.serviceDate,
    provider: row.provider,
    description: row.description,
    category: row.category,
    amountCents: row.amountCents,
    currency: row.currency,
    paymentMethod: row.paymentMethod,
    status: row.status,
    reimbursedDate: row.reimbursedDate,
    reimbursedAmountCents: row.reimbursedAmountCents,
    reimbursementBatchId: row.reimbursementBatchId,
    tags: [for (final t in sortedTags) t.tag],
    notes: row.notes,
    attachments: [for (final a in sortedAttachments) attachmentFromRow(a)],
    ai: row.ai,
    createdAt: row.createdAt.toUtc(),
    updatedAt: row.updatedAt.toUtc(),
    updatedByDevice: row.updatedByDevice,
    deleted: row.deleted,
  );
}

Attachment attachmentFromRow(AttachmentRow row) => Attachment(
  file: row.file,
  mime: row.mime,
  kind: row.kind,
  phash: row.phash,
);

/// The `receipts` row for [receipt].
///
/// Sync bookkeeping is left out unless given: [dirty] defaults to absent
/// (the column default is true), and `etag` / `lastSyncedAt` are never
/// written here, so an upsert keeps their stored values.
ReceiptsCompanion receiptToCompanion(
  Receipt receipt, {
  Value<bool> dirty = const Value.absent(),
}) => ReceiptsCompanion(
  id: Value(receipt.id),
  schemaVersion: Value(receipt.schemaVersion),
  serviceDate: Value(receipt.serviceDate),
  provider: Value(receipt.provider),
  description: Value(receipt.description),
  category: Value(receipt.category),
  amountCents: Value(receipt.amountCents),
  currency: Value(receipt.currency),
  paymentMethod: Value(receipt.paymentMethod),
  status: Value(receipt.status),
  reimbursedDate: Value(receipt.reimbursedDate),
  reimbursedAmountCents: Value(receipt.reimbursedAmountCents),
  reimbursementBatchId: Value(receipt.reimbursementBatchId),
  notes: Value(receipt.notes),
  ai: Value(receipt.ai),
  createdAt: Value(receipt.createdAt.toUtc()),
  updatedAt: Value(receipt.updatedAt.toUtc()),
  updatedByDevice: Value(receipt.updatedByDevice),
  deleted: Value(receipt.deleted),
  dirty: dirty,
);

/// The `attachments` rows for [receipt], numbered in list order.
List<AttachmentsCompanion> attachmentsToCompanions(Receipt receipt) => [
  for (final (i, a) in receipt.attachments.indexed)
    AttachmentsCompanion.insert(
      receiptId: receipt.id,
      position: i,
      file: a.file,
      mime: a.mime,
      kind: a.kind,
      phash: Value(a.phash),
    ),
];

/// The `receipt_tags` rows for [receipt], numbered in list order.
///
/// Tags are a set: blank tags are dropped, surrounding whitespace is
/// trimmed, and only the first of any duplicates is kept.
List<ReceiptTagsCompanion> tagsToCompanions(Receipt receipt) {
  final seen = <String>{};
  final rows = <ReceiptTagsCompanion>[];
  for (final raw in receipt.tags) {
    final tag = raw.trim();
    if (tag.isEmpty || !seen.add(tag)) continue;
    rows.add(
      ReceiptTagsCompanion.insert(
        receiptId: receipt.id,
        tag: tag,
        position: rows.length,
      ),
    );
  }
  return rows;
}
