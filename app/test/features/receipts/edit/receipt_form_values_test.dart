import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';
import 'package:rxstash/features/receipts/edit/suggestions.dart';

import '../../../data/fixtures.dart';

void main() {
  final today = DateTime(2026, 12, 15, 10);

  group('ReceiptFormValues', () {
    test('fromReceipt then applyTo changes nothing', () {
      final original = fullReceipt('01A');
      expect(
        ReceiptFormValues.fromReceipt(original).applyTo(original),
        original,
      );
    });

    test('applyTo keeps every field the form does not edit', () {
      final original = fullReceipt('01A');
      final values = ReceiptFormValues(
        serviceDate: DateTime.utc(2026, 11, 20),
        provider: '  CVS ',
        description: 'Glasses',
        category: CategoryIds.vision,
        amountText: r'$1,234.50',
        paymentMethod: PaymentMethod.cash,
        tags: const ['eyes'],
        notes: 'New frames\n',
      );
      expect(
        values.applyTo(original),
        original.copyWith(
          serviceDate: DateTime.utc(2026, 11, 20),
          provider: 'CVS',
          description: 'Glasses',
          category: CategoryIds.vision,
          amountCents: 123450,
          paymentMethod: PaymentMethod.cash,
          tags: const ['eyes'],
          notes: 'New frames',
        ),
      );
    });

    test('toNewReceipt fills id, timestamps and attachments', () {
      const attachments = [Attachment(file: 'img_1.jpg', mime: 'image/jpeg')];
      final now = DateTime.utc(2026, 12, 15, 9);
      final r = ReceiptFormValues(
        serviceDate: DateTime.utc(2026, 12, 14),
        provider: 'Walgreens',
        description: 'Ibuprofen',
        amountText: '8.99',
      ).toNewReceipt(id: '01B', now: now, attachments: attachments);
      expect(r.id, '01B');
      expect(r.amountCents, 899);
      expect(r.createdAt, now);
      expect(r.updatedAt, now);
      expect(r.attachments, attachments);
      expect(r.status, ReimbursementStatus.unreimbursed);
    });

    test('equality ignores spaces around the amount', () {
      final date = DateTime.utc(2026, 12);
      expect(
        ReceiptFormValues(serviceDate: date, amountText: '5.00 '),
        ReceiptFormValues(serviceDate: date, amountText: '5.00'),
      );
      expect(
        ReceiptFormValues(serviceDate: date, tags: const ['a']),
        isNot(ReceiptFormValues(serviceDate: date, tags: const ['b'])),
      );
    });
  });

  group('validateForm', () {
    Map<String, String> errorsFor(ReceiptFormValues values) {
      final candidate = values.toNewReceipt(id: '01C', now: today);
      return {
        for (final e in validateForm(values, candidate, today: today))
          e.field: e.message,
      };
    }

    test('valid values have no errors', () {
      expect(
        errorsFor(
          ReceiptFormValues(
            serviceDate: DateTime.utc(2026, 12, 15),
            provider: 'CVS',
            description: 'Bandages',
            amountText: '4.00',
          ),
        ),
        isEmpty,
      );
    });

    test('reports missing fields and a future date', () {
      final errors = errorsFor(
        ReceiptFormValues(serviceDate: DateTime.utc(2026, 12, 16)),
      );
      expect(errors.keys, unorderedEquals(formFields));
      expect(errors[amountField], 'Enter the amount.');
    });

    test('explains an amount that does not parse', () {
      final errors = errorsFor(
        ReceiptFormValues(
          serviceDate: DateTime.utc(2026, 12, 15),
          amountText: '1.234',
        ),
      );
      expect(errors[amountField], 'Enter an amount like 23.47.');
    });

    test('zero amount uses the domain message', () {
      final errors = errorsFor(
        ReceiptFormValues(
          serviceDate: DateTime.utc(2026, 12, 15),
          amountText: '0.00',
        ),
      );
      expect(errors[amountField], 'Amount must be more than zero.');
    });
  });

  group('distinctProviders', () {
    test('merges case variants, most used first', () {
      final receipts = [
        receipt('1', provider: 'CVS'),
        receipt('2', provider: 'walgreens'),
        receipt('3'),
        receipt('4', provider: 'Walgreens '),
        receipt('5', provider: 'Aetna'),
        receipt('6', provider: '  '),
      ];
      expect(distinctProviders(receipts), ['Walgreens', 'Aetna', 'CVS']);
    });

    test('providerSuggestions skips exact matches', () {
      const known = ['Walgreens', 'CVS Pharmacy', 'Dr. Walsh'];
      expect(providerSuggestions(known, 'wal'), ['Walgreens', 'Dr. Walsh']);
      expect(providerSuggestions(known, 'cvs pharmacy'), isEmpty);
      expect(providerSuggestions(known, ''), isEmpty);
    });
  });
}
