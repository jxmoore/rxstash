import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/receipt_repository.dart';

import 'fixtures.dart';

void main() {
  test('saveAll saves every receipt, stamped and dirty', () async {
    final db = memoryDatabase();
    addTearDown(db.close);
    final now = DateTime.utc(2026, 12, 1, 9);
    final repo = LocalReceiptRepository(db, clock: () => now);
    await repo.save(receipt('a'));

    await repo.saveAll([
      receipt('a', tags: const ['x']),
      receipt('b', deleted: true),
    ]);

    final a = await repo.getReceipt('a');
    expect(a!.tags, ['x']);
    expect(a.updatedAt, now);
    expect(await repo.getReceipt('b'), isNull);
    final rows = await db.select(db.receipts).get();
    expect(rows, hasLength(2));
    expect(rows.every((r) => r.dirty), isTrue);
  });
}
