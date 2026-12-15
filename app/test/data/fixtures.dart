import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// A fresh in-memory database for one test.
AppDatabase memoryDatabase() {
  // Each test opens its own in-memory database; that's intended.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return AppDatabase(NativeDatabase.memory());
}

/// A minimal valid receipt; override what a test cares about.
Receipt receipt(
  String id, {
  DateTime? serviceDate,
  String provider = 'Walgreens',
  String description = 'Amoxicillin 500mg',
  String category = CategoryIds.pharmacy,
  int amountCents = 2347,
  ReimbursementStatus status = ReimbursementStatus.unreimbursed,
  List<String> tags = const [],
  String notes = '',
  DateTime? createdAt,
  bool deleted = false,
}) => Receipt(
  id: id,
  serviceDate: serviceDate ?? DateTime.utc(2026, 11, 3),
  provider: provider,
  description: description,
  category: category,
  amountCents: amountCents,
  status: status,
  tags: tags,
  notes: notes,
  createdAt: createdAt ?? DateTime.utc(2026, 11, 3, 18, 22, 10),
  updatedAt: DateTime.utc(2026, 11, 3, 18, 22, 10),
  deleted: deleted,
);

/// A receipt with every optional field set.
Receipt fullReceipt(String id) => Receipt(
  id: id,
  serviceDate: DateTime.utc(2026, 11, 3),
  provider: 'Walgreens',
  description: 'Amoxicillin 500mg',
  category: CategoryIds.mentalHealth,
  amountCents: 2347,
  createdAt: DateTime.utc(2026, 11, 3, 18, 22, 10),
  updatedAt: DateTime.utc(2026, 11, 5, 9, 1, 44),
  currency: 'CAD',
  paymentMethod: PaymentMethod.hsaCard,
  status: ReimbursementStatus.reimbursed,
  reimbursedDate: DateTime.utc(2026, 12),
  reimbursedAmountCents: 2000,
  reimbursementBatchId: '01JG7Q0000000000000000000B',
  tags: const ['prescription', '2026', 'kids'],
  notes: 'Picked up after the clinic visit.',
  attachments: const [
    Attachment(
      file: 'img_1.jpg',
      mime: 'image/jpeg',
      phash: 'c3a1e0f09b7d4421',
    ),
    Attachment(
      file: 'eob.pdf',
      mime: 'application/pdf',
      kind: AttachmentKind.eob,
    ),
    Attachment(file: 'note.png', mime: 'image/png', kind: AttachmentKind.other),
  ],
  ai: const AiInfo(
    suggestedBy: 'ocr+qwen2.5-1.5b',
    acceptedFields: ['provider', 'amount'],
  ),
  updatedByDevice: 'pixel-9',
);
