import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';

Receipt sample({
  int amountCents = 2347,
  ReimbursementStatus status = ReimbursementStatus.unreimbursed,
  DateTime? reimbursedDate,
  int? reimbursedAmountCents,
  DateTime? serviceDate,
}) => Receipt(
  id: '01JF3K0000000000000000000A',
  serviceDate: serviceDate ?? DateTime.utc(2026, 11, 3),
  provider: 'Walgreens',
  description: 'Amoxicillin 500mg',
  category: CategoryIds.pharmacy,
  amountCents: amountCents,
  createdAt: DateTime.utc(2026, 11, 3, 18, 22, 10),
  updatedAt: DateTime.utc(2026, 11, 5, 9, 1, 44),
  status: status,
  reimbursedDate: reimbursedDate,
  reimbursedAmountCents: reimbursedAmountCents,
  tags: const ['prescription', '2026'],
  attachments: const [
    Attachment(
      file: 'img_1.jpg',
      mime: 'image/jpeg',
      phash: 'c3a1e0f09b7d4421',
    ),
  ],
);

void main() {
  group('Receipt JSON', () {
    test('round-trips through receipt.json', () {
      final receipt = sample();
      final json =
          jsonDecode(jsonEncode(receipt.toJson())) as Map<String, Object?>;
      expect(Receipt.fromJson(json), receipt);
    });

    test('uses the OneDrive field names and formats', () {
      final json =
          jsonDecode(jsonEncode(sample().toJson())) as Map<String, Object?>;
      expect(json['serviceDate'], '2026-11-03');
      expect(json['createdAt'], '2026-11-03T18:22:10.000Z');
      expect(json['category'], 'pharmacy');
      expect(json['status'], 'unreimbursed');
      expect(json['paymentMethod'], 'personal_card');
      expect(json['schemaVersion'], receiptSchemaVersion);
      expect(json['deleted'], false);
      final attachments = json['attachments']! as List<Object?>;
      expect((attachments.single! as Map)['kind'], 'receipt');
    });

    test('fills defaults for missing optional fields', () {
      final receipt = Receipt.fromJson(const {
        'id': 'x',
        'serviceDate': '2026-01-02',
        'provider': 'Clinic',
        'description': 'Visit',
        'category': 'medical',
        'amountCents': 5000,
        'createdAt': '2026-01-02T00:00:00Z',
        'updatedAt': '2026-01-02T00:00:00Z',
      });
      expect(receipt.status, ReimbursementStatus.unreimbursed);
      expect(receipt.tags, isEmpty);
      expect(receipt.attachments, isEmpty);
      expect(receipt.currency, 'USD');
      expect(receipt.deleted, isFalse);
    });
  });

  group('validateReceipt', () {
    final today = DateTime(2026, 12, 15);

    test('accepts a valid receipt', () {
      expect(validateReceipt(sample(), today: today), isEmpty);
    });

    test('rejects a zero amount and blank text', () {
      final errors = validateReceipt(
        sample(amountCents: 0).copyWith(provider: ' ', description: ''),
        today: today,
      );
      expect(
        errors.map((e) => e.field),
        containsAll(<String>['amountCents', 'provider', 'description']),
      );
    });

    test('rejects a future service date', () {
      final errors = validateReceipt(
        sample(serviceDate: DateTime.utc(2026, 12, 16)),
        today: today,
      );
      expect(errors.single.field, 'serviceDate');
    });

    test('requires date and amount when reimbursed', () {
      final errors = validateReceipt(
        sample(status: ReimbursementStatus.reimbursed),
        today: today,
      );
      expect(
        errors.map((e) => e.field),
        containsAll(<String>['reimbursedDate', 'reimbursedAmountCents']),
      );
    });

    test('rejects reimbursement before the service date', () {
      final errors = validateReceipt(
        sample(
          status: ReimbursementStatus.reimbursed,
          reimbursedDate: DateTime.utc(2026, 11),
          reimbursedAmountCents: 2347,
        ),
        today: today,
      );
      expect(errors.single.field, 'reimbursedDate');
    });
  });

  test('newId makes 26-char unique ULIDs', () {
    final a = newId();
    final b = newId();
    expect(a, hasLength(26));
    expect(a, isNot(b));
  });
}
