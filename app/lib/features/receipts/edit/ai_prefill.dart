import 'package:flutter/foundation.dart';
import 'package:rxstash/ai/suggestions.dart';
import 'package:rxstash/domain/receipt.dart';

/// Names of the fields suggestions can fill, as recorded in
/// [AiInfo.acceptedFields].
abstract final class PrefillFields {
  static const String serviceDate = 'serviceDate';
  static const String provider = 'provider';
  static const String description = 'description';
  static const String amountCents = 'amountCents';
  static const String category = 'category';

  static const List<String> all = [
    serviceDate,
    provider,
    description,
    amountCents,
    category,
  ];
}

/// A value proposed for one form field, in the form's terms (a UTC
/// midnight date, trimmed text, cents, a category id).
@immutable
class ProposedValue {
  const new(this.value, this.source);

  final Object value;
  final SuggestionSource source;
}

/// A suggestion written into a form field.
@immutable
class AppliedSuggestion {
  const new({
    required this.value,
    required this.previous,
    required this.source,
  });

  /// The suggested value now (or once) in the field.
  final Object value;

  /// What the field held before; restored when the suggestion is
  /// dismissed.
  final Object? previous;

  final SuggestionSource source;
}

/// Keeps track of which receipt form fields were filled from suggestions
/// (#46), which of those still await review, and which the user owns.
///
/// Field values are compared in the form's terms: dates as UTC midnights,
/// text trimmed, the amount in cents (null when empty or invalid).
class PrefillTracker {
  final Map<String, AppliedSuggestion> _applied = {};
  final Set<String> _pending = {};

  /// Fields the user edited or whose suggestion was dismissed: never
  /// filled again.
  final Set<String> _blocked = {};

  String? _llmModelId;
  bool _llmContributed = false;

  /// Whether any suggestion has been written into the form.
  bool get anyApplied => _everApplied;
  bool _everApplied = false;

  /// Fields showing a suggestion that hasn't been accepted or edited.
  Set<String> get pending => Set.unmodifiable(_pending);

  bool isPending(String field) => _pending.contains(field);

  AppliedSuggestion? appliedTo(String field) => _applied[field];

  /// The user changed [field]: it is theirs now.
  void userEdited(String field) {
    _blocked.add(field);
    _pending.remove(field);
  }

  /// Works out which fields the [proposed] values may fill, given the form's
  /// [current] and [initial] values, and records them as applied. Returns
  /// the values to write into the form, by field.
  ///
  /// A field is filled only if the user hasn't touched it and it still
  /// holds its initial value, or (for a later, better pass) the earlier
  /// suggestion that hasn't been accepted yet.
  Map<String, Object> offer({
    required Map<String, ProposedValue> proposed,
    required Map<String, Object?> current,
    required Map<String, Object?> initial,
    String? llmModelId,
  }) {
    if (llmModelId != null) _llmModelId = llmModelId;
    final writes = <String, Object>{};
    for (final MapEntry(key: field, value: p) in proposed.entries) {
      if (_blocked.contains(field)) continue;
      final earlier = _applied[field];
      final Object? previous;
      if (earlier == null) {
        if (current[field] != initial[field]) continue;
        previous = current[field];
      } else {
        if (!_pending.contains(field) || current[field] != earlier.value) {
          continue;
        }
        if (earlier.value == p.value) {
          // Same value; a better source still counts as contributing.
          if (p.source == SuggestionSource.llm) {
            _applied[field] = AppliedSuggestion(
              value: p.value,
              previous: earlier.previous,
              source: p.source,
            );
          }
          continue;
        }
        previous = earlier.previous;
      }
      _applied[field] = AppliedSuggestion(
        value: p.value,
        previous: previous,
        source: p.source,
      );
      _pending.add(field);
      _everApplied = true;
      if (p.source == SuggestionSource.llm) _llmContributed = true;
      writes[field] = p.value;
    }
    return writes;
  }

  /// The user accepted the suggestion in [field].
  void accept(String field) => _pending.remove(field);

  /// Accepts every pending suggestion.
  void acceptAll() => _pending.clear();

  /// The user dismissed the suggestion in [field]. Returns the value to put
  /// back ([AppliedSuggestion.previous]), or null if nothing was applied.
  AppliedSuggestion? dismiss(String field) {
    final applied = _applied.remove(field);
    _pending.remove(field);
    _blocked.add(field);
    return applied;
  }

  /// What to store as `receipt.ai` when saving with [saved] values, or null
  /// if no suggestion was ever applied.
  ///
  /// A field counts as accepted when its saved value equals the
  /// suggestion, whether it was accepted explicitly or left in place.
  AiInfo? aiInfo(Map<String, Object?> saved) {
    if (!_everApplied) return null;
    final accepted = [
      for (final field in PrefillFields.all)
        if (_applied[field] case final a? when saved[field] == a.value) field,
    ];
    final usedLlm = accepted.isEmpty
        ? _llmContributed || _llmModelId != null
        : accepted.any((f) => _applied[f]!.source == SuggestionSource.llm);
    return AiInfo(
      suggestedBy: usedLlm
          ? 'heuristic+llm:${_llmModelId ?? 'unknown'}'
          : 'heuristic',
      acceptedFields: accepted,
    );
  }
}
