import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/batch_selection.dart';
import 'package:rxstash/domain/receipt.dart';

import '../data/fixtures.dart';

/// Receipt [i] is serviced on day [i], so lower index means older.
Receipt _r(int i, int cents) => receipt(
  'r${i.toString().padLeft(4, '0')}',
  serviceDate: DateTime.utc(2024).add(Duration(days: i)),
  amountCents: cents,
);

List<int> _indices(List<Receipt> picked) => [
  for (final r in picked) int.parse(r.id.substring(1)),
];

/// Brute force: best sum ≤ target, ties to the lexicographically smallest
/// index list.
List<int> _bruteForce(List<int> amounts, int target) {
  var bestSum = -1;
  List<int>? best;
  for (var mask = 0; mask < 1 << amounts.length; mask++) {
    var sum = 0;
    final set = <int>[];
    for (var i = 0; i < amounts.length; i++) {
      if (mask & (1 << i) != 0) {
        sum += amounts[i];
        set.add(i);
      }
    }
    if (sum > target) continue;
    if (sum > bestSum || (sum == bestSum && _lexLess(set, best!))) {
      bestSum = sum;
      best = set;
    }
  }
  return best!;
}

bool _lexLess(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return a.length < b.length;
}

int _sum(List<Receipt> rs) => rs.fold(0, (s, r) => s + r.amountCents);

void main() {
  test('empty input or non-positive target picks nothing', () {
    expect(selectForTarget([], 1000), isEmpty);
    expect(selectForTarget([_r(0, 100)], 0), isEmpty);
    expect(selectForTarget([_r(0, 100)], -5), isEmpty);
  });

  test('takes everything when it all fits', () {
    final all = [_r(2, 100), _r(0, 200), _r(1, 300)];
    expect(_indices(selectForTarget(all, 600)), [0, 1, 2]);
  });

  test('is exact where greedy is not', () {
    // Greedy oldest-first takes 600 and stops at 600; best is 400 + 600.
    final rs = [_r(0, 600), _r(1, 500), _r(2, 400), _r(3, 600)];
    final picked = selectForTarget(rs, 1000);
    expect(_sum(picked), 1000);
    expect(_indices(picked), [0, 2]);
  });

  test('prefers the oldest receipts on ties', () {
    final rs = [_r(3, 500), _r(1, 500), _r(2, 500), _r(0, 500)];
    expect(_indices(selectForTarget(rs, 1000)), [0, 1]);
  });

  test('orders by service date, then createdAt, then id', () {
    final a = receipt('b', serviceDate: DateTime.utc(2025), amountCents: 5);
    final b = receipt('a', serviceDate: DateTime.utc(2025), amountCents: 5);
    final c = receipt(
      'c',
      serviceDate: DateTime.utc(2025),
      amountCents: 5,
      createdAt: DateTime.utc(2020),
    );
    expect(
      [
        for (final r in selectForTarget([a, b, c], 10)) r.id,
      ],
      ['c', 'a'],
    );
  });

  test('ignores zero and negative amounts', () {
    final rs = [_r(0, 0), _r(1, -100), _r(2, 300)];
    expect(_indices(selectForTarget(rs, 500)), [2]);
  });

  test('matches brute force on random small sets', () {
    final random = Random(54);
    for (var trial = 0; trial < 400; trial++) {
      final n = 1 + random.nextInt(12);
      final amounts = [
        for (var i = 0; i < n; i++)
          // Small ranges make ties common; some trials use a common factor.
          (1 + random.nextInt(trial.isEven ? 20 : 5000)) *
              (trial % 3 == 0 ? 25 : 1),
      ];
      final total = amounts.reduce((a, b) => a + b);
      final target = random.nextInt(total + 10);
      final candidates = [for (var i = 0; i < n; i++) _r(i, amounts[i])]
        ..shuffle(random);

      final picked = selectForTarget(candidates, target);
      final expected = _bruteForce(amounts, target);
      expect(_sum(picked), lessThanOrEqualTo(max(target, 0)));
      expect(
        _indices(picked),
        target <= 0 ? isEmpty : expected,
        reason: 'amounts $amounts target $target',
      );
    }
  });

  test('200 candidates with a large target in well under 100 ms', () {
    final random = Random(7);
    final rs = [
      for (var i = 0; i < 200; i++) _r(i, 500 + random.nextInt(49500)),
    ];
    const target = 1000000 + 37; // $10,000.37
    selectForTarget(rs, target); // warm up
    final watch = Stopwatch()..start();
    final picked = selectForTarget(rs, target);
    watch.stop();
    expect(_sum(picked), lessThanOrEqualTo(target));
    expect(_sum(picked), greaterThan(target - 5));
    expect(watch.elapsedMilliseconds, lessThan(100));
  });
}
