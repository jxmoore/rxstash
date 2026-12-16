import 'package:flutter/foundation.dart';
import 'package:rxstash/data/local/perceptual_hash.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/text_similarity.dart';

/// Provider names at least this similar count as the same place.
const double providerSimilarityThreshold = 0.8;

/// Service dates at most this many days apart count as close.
const int duplicateDateWindowDays = 3;

/// Images whose perceptual hashes differ in at most this many bits count
/// as near-identical.
const int phashDistanceThreshold = 6;

/// Why a receipt looks like a duplicate of another (#56).
enum DuplicateReason {
  /// Same service date and same amount.
  sameDateAndAmount('Same date and amount'),

  /// Similar provider name, same amount, dates within a few days.
  similarProvider('Similar provider and amount'),

  /// A near-identical image (perceptual hash).
  similarImage('Near-identical image');

  new(this.label);

  final String label;
}

/// An existing receipt that may duplicate the one being checked.
@immutable
class DuplicateMatch {
  const new(this.receipt, this.reasons);

  final Receipt receipt;

  /// Never empty.
  final Set<DuplicateReason> reasons;

  @override
  bool operator ==(Object other) =>
      other is DuplicateMatch &&
      other.receipt == receipt &&
      setEquals(other.reasons, reasons);

  @override
  int get hashCode => Object.hash(receipt, Object.hashAllUnordered(reasons));

  @override
  String toString() => 'DuplicateMatch(${receipt.id}, $reasons)';
}

/// Why [candidate] looks like a duplicate of [receipt]; empty if it
/// doesn't. Ignores ids and deletion: callers filter those.
Set<DuplicateReason> duplicateReasons(Receipt receipt, Receipt candidate) {
  final reasons = <DuplicateReason>{};
  final sameAmount = receipt.amountCents == candidate.amountCents;
  final days = receipt.serviceDate
      .difference(candidate.serviceDate)
      .inDays
      .abs();
  if (sameAmount && days == 0) reasons.add(DuplicateReason.sameDateAndAmount);
  if (sameAmount &&
      days <= duplicateDateWindowDays &&
      nameSimilarity(receipt.provider, candidate.provider) >=
          providerSimilarityThreshold) {
    reasons.add(DuplicateReason.similarProvider);
  }
  if (_imagesMatch(receipt, candidate)) {
    reasons.add(DuplicateReason.similarImage);
  }
  return reasons;
}

final RegExp _hex = RegExp(r'^[0-9a-fA-F]+$');

bool _imagesMatch(Receipt a, Receipt b) {
  final hashesB = [
    for (final x in b.attachments)
      if (x.phash != null) x.phash!,
  ];
  if (hashesB.isEmpty) return false;
  for (final x in a.attachments) {
    final ha = x.phash;
    if (ha == null) continue;
    for (final hb in hashesB) {
      // Malformed or different-length hashes aren't comparable.
      if (ha.length != hb.length || !_hex.hasMatch(ha) || !_hex.hasMatch(hb)) {
        continue;
      }
      if (hammingDistance(ha, hb) <= phashDistanceThreshold) return true;
    }
  }
  return false;
}

/// Orders matches most convincing first: more reasons, then closer
/// service date, then newer receipt.
int compareDuplicateMatches(
  Receipt receipt,
  DuplicateMatch a,
  DuplicateMatch b,
) {
  final byReasons = b.reasons.length.compareTo(a.reasons.length);
  if (byReasons != 0) return byReasons;
  int gap(DuplicateMatch m) =>
      m.receipt.serviceDate.difference(receipt.serviceDate).inDays.abs();
  final byGap = gap(a).compareTo(gap(b));
  if (byGap != 0) return byGap;
  return b.receipt.createdAt.compareTo(a.receipt.createdAt);
}
