import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rxstash/domain/receipt.dart';

/// Above this many sums (after dividing by the amounts' common factor),
/// [selectForTarget] falls back to a greedy pick instead of an exact one.
/// 2^25 cents is about $335,000, far beyond any realistic claim.
const int _maxExactSums = 1 << 25;

/// Picks receipts to claim for [targetCents] (#54).
///
/// Returns the subset of [candidates] whose total is as close as possible
/// to [targetCents] without going over. Among subsets with that total it
/// prefers the oldest: with candidates sorted oldest first (service date,
/// then creation time, then id), it returns the subset whose sorted
/// positions come first lexicographically, i.e. it includes the oldest
/// receipt it can, then the next oldest it can, and so on.
///
/// Receipts with a non-positive amount are ignored. The result is sorted
/// oldest first.
///
/// Exact for any realistic input (a subset-sum over reachable totals with
/// bitsets, keeping memory at about 2·√n bitsets); for targets above
/// roughly $335,000 it falls back to a greedy oldest-first pick.
List<Receipt> selectForTarget(List<Receipt> candidates, int targetCents) {
  final items = [
    for (final r in candidates)
      if (r.amountCents > 0) r,
  ]..sort(compareOldestFirst);
  if (items.isEmpty || targetCents <= 0) return const [];

  final total = items.fold<int>(0, (sum, r) => sum + r.amountCents);
  if (total <= targetCents) return items;

  // Work in units of the amounts' greatest common divisor.
  final unit = items.map((r) => r.amountCents).reduce(_gcd);
  final amounts = [for (final r in items) r.amountCents ~/ unit];
  final target = targetCents ~/ unit;
  if (target + 1 > _maxExactSums) return _greedy(items, targetCents);

  final picked = _lexSmallestBestSubset(amounts, target);
  return [for (final i in picked) items[i]];
}

/// Orders receipts oldest first: service date, creation time, then id.
int compareOldestFirst(Receipt a, Receipt b) {
  final byDate = a.serviceDate.compareTo(b.serviceDate);
  if (byDate != 0) return byDate;
  final byCreated = a.createdAt.compareTo(b.createdAt);
  if (byCreated != 0) return byCreated;
  return a.id.compareTo(b.id);
}

int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

List<Receipt> _greedy(List<Receipt> items, int targetCents) {
  var left = targetCents;
  final picked = <Receipt>[];
  for (final r in items) {
    if (r.amountCents <= left) {
      picked.add(r);
      left -= r.amountCents;
    }
  }
  return picked;
}

/// Indices (ascending) of the lexicographically smallest subset of
/// [amounts] with the largest sum not above [target].
///
/// `suffix[i]` is the bitset of sums reachable with items `i..n-1`. The
/// best sum is the highest bit of `suffix[0]` at or below [target]; then,
/// walking forward, item `i` is taken whenever the rest is still reachable
/// from `suffix[i + 1]`. Only every k-th suffix bitset is kept (k ≈ √n);
/// the others are recomputed one block at a time during the walk.
List<int> _lexSmallestBestSubset(List<int> amounts, int target) {
  final n = amounts.length;
  final words = (target >> 6) + 1;
  final k = math.max(1, math.sqrt(n).ceil());

  Uint64List step(Uint64List next, int amount) {
    final out = Uint64List.fromList(next);
    _orShifted(out, next, amount, target);
    return out;
  }

  // Checkpoints: suffix[i] for i a multiple of k, plus suffix[n].
  final checkpoints = <int, Uint64List>{};
  var current = Uint64List(words)..[0] = 1;
  checkpoints[n] = current;
  for (var i = n - 1; i >= 0; i--) {
    current = step(current, amounts[i]);
    if (i % k == 0) checkpoints[i] = current;
  }

  var remaining = _highestBitAtMost(checkpoints[0]!, target);
  final picked = <int>[];
  for (var blockStart = 0; blockStart < n; blockStart += k) {
    final blockEnd = math.min(blockStart + k, n);
    // suffix[blockStart + 1 .. blockEnd], rebuilt from the checkpoint.
    final block = List<Uint64List?>.filled(blockEnd - blockStart, null);
    var s = checkpoints[blockEnd]!;
    block[blockEnd - blockStart - 1] = s;
    for (var j = blockEnd - 1; j > blockStart; j--) {
      s = step(s, amounts[j]);
      block[j - blockStart - 1] = s;
    }
    for (var i = blockStart; i < blockEnd; i++) {
      if (remaining == 0) return picked;
      final rest = remaining - amounts[i];
      if (rest >= 0 && _testBit(block[i - blockStart]!, rest)) {
        picked.add(i);
        remaining = rest;
      }
    }
  }
  return picked;
}

/// `out |= (source << shift)`, keeping bits 0..[maxBit].
void _orShifted(Uint64List out, Uint64List source, int shift, int maxBit) {
  final wordShift = shift >> 6;
  final bitShift = shift & 63;
  final words = out.length;
  for (var w = words - 1; w >= wordShift; w--) {
    final src = w - wordShift;
    var v = source[src] << bitShift;
    if (bitShift != 0 && src > 0) v |= source[src - 1] >>> (64 - bitShift);
    out[w] |= v;
  }
  final extra = (maxBit & 63) + 1;
  if (extra < 64) out[words - 1] &= (1 << extra) - 1;
}

bool _testBit(Uint64List bits, int i) => (bits[i >> 6] >>> (i & 63)) & 1 == 1;

int _highestBitAtMost(Uint64List bits, int max) {
  for (var i = max; i >= 0; i--) {
    if (_testBit(bits, i)) return i;
  }
  return 0;
}
