import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/duplicate_matcher.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/receipt.dart';

import 'fixtures.dart';

const String hash = 'c3a1e0f09b7d4421';

/// [hash] with its last [bits] bits flipped.
String flipped(int bits) {
  final value =
      BigInt.parse(hash, radix: 16) ^ ((BigInt.one << bits) - BigInt.one);
  return value.toRadixString(16).padLeft(16, '0');
}

Receipt withHash(Receipt r, String? phash) => r.copyWith(
  attachments: [
    Attachment(file: 'img_1.jpg', mime: 'image/jpeg', phash: phash),
  ],
);

void main() {
  final base = receipt(
    'new',
    provider: 'Walgreens #1234',
    serviceDate: DateTime.utc(2026, 11, 3),
  );

  group('duplicateReasons', () {
    test('same date and amount', () {
      final other = receipt(
        'x',
        provider: 'CVS',
        serviceDate: DateTime.utc(2026, 11, 3),
      );
      expect(duplicateReasons(base, other), {
        DuplicateReason.sameDateAndAmount,
      });
    });

    test('similar provider, same amount, within 3 days', () {
      final other = receipt(
        'x',
        provider: 'walgreens 1243',
        serviceDate: DateTime.utc(2026, 11, 6),
      );
      expect(duplicateReasons(base, other), {DuplicateReason.similarProvider});
      // Same date adds the first reason too.
      expect(
        duplicateReasons(
          base,
          other.copyWith(serviceDate: DateTime.utc(2026, 11, 3)),
        ),
        {DuplicateReason.sameDateAndAmount, DuplicateReason.similarProvider},
      );
    });

    test('similar provider needs the amount and the date window', () {
      final other = receipt(
        'x',
        provider: 'Walgreens #1234',
        serviceDate: DateTime.utc(2026, 11, 7),
      );
      expect(duplicateReasons(base, other), isEmpty, reason: '4 days apart');
      expect(
        duplicateReasons(
          base,
          other.copyWith(
            serviceDate: DateTime.utc(2026, 10, 31),
            amountCents: 2348,
          ),
        ),
        isEmpty,
        reason: 'different amount',
      );
      expect(
        duplicateReasons(
          base,
          other.copyWith(
            serviceDate: DateTime.utc(2026, 10, 31),
            provider: 'Target Pharmacy',
          ),
        ),
        isEmpty,
        reason: 'different provider',
      );
    });

    test('near-identical image, up to 6 bits apart', () {
      final other = receipt(
        'x',
        provider: 'Other',
        serviceDate: DateTime.utc(2025),
        amountCents: 1,
      );
      final mine = withHash(base, hash);
      expect(duplicateReasons(mine, withHash(other, flipped(6))), {
        DuplicateReason.similarImage,
      });
      expect(duplicateReasons(mine, withHash(other, flipped(7))), isEmpty);
      expect(duplicateReasons(mine, withHash(other, null)), isEmpty);
      expect(duplicateReasons(mine, withHash(other, 'zz')), isEmpty);
      expect(
        duplicateReasons(mine, withHash(other, 'not-hex-at-all!!')),
        isEmpty,
      );
    });
  });

  group('findDuplicateCandidates', () {
    late AppDatabase db;
    late LocalReceiptRepository repo;

    setUp(() async {
      db = memoryDatabase();
      repo = LocalReceiptRepository(db);
      await repo.save(
        receipt(
          'same',
          provider: 'CVS',
          serviceDate: DateTime.utc(2026, 11, 3),
        ),
      );
      await repo.save(
        receipt(
          'fuzzy',
          provider: 'Walgreen',
          serviceDate: DateTime.utc(2026, 11, 5),
        ),
      );
      await repo.save(
        withHash(
          receipt(
            'image',
            provider: 'Scanner',
            serviceDate: DateTime.utc(2025),
            amountCents: 99,
          ),
          flipped(3),
        ),
      );
      await repo.save(
        receipt(
          'deleted',
          serviceDate: DateTime.utc(2026, 11, 3),
          deleted: true,
        ),
      );
      await repo.save(receipt('far', serviceDate: DateTime.utc(2026, 11, 20)));
    });
    tearDown(() => db.close());

    test('finds each kind of match, most convincing first', () async {
      final mine = withHash(
        receipt('new', serviceDate: DateTime.utc(2026, 11, 3)),
        hash,
      );
      final matches = await repo.findDuplicateCandidates(mine);
      expect(
        [for (final m in matches) m.receipt.id],
        ['same', 'fuzzy', 'image'],
      );
      expect(matches[0].reasons, {DuplicateReason.sameDateAndAmount});
      expect(matches[1].reasons, {DuplicateReason.similarProvider});
      expect(matches[2].reasons, {DuplicateReason.similarImage});
    });

    test('excludes the receipt itself', () async {
      final same = (await repo.getReceipt('same'))!;
      final matches = await repo.findDuplicateCandidates(same);
      expect(matches.map((m) => m.receipt.id), isNot(contains('same')));
    });

    test('a receipt matching on several signals ranks first', () async {
      await repo.save(
        withHash(receipt('both', serviceDate: DateTime.utc(2026, 11, 3)), hash),
      );
      final mine = withHash(
        receipt('new', serviceDate: DateTime.utc(2026, 11, 3)),
        hash,
      );
      final matches = await repo.findDuplicateCandidates(mine);
      expect(matches.first.receipt.id, 'both');
      expect(matches.first.reasons, hasLength(3));
    });
  });
}
