import 'package:json_annotation/json_annotation.dart';

/// Serializes a date (no time) as `yyyy-MM-dd`.
class DateOnlyConverter implements JsonConverter<DateTime, String> {
  const new();

  @override
  DateTime fromJson(String json) {
    final parsed = DateTime.parse(json);
    return DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  @override
  String toJson(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

/// Serializes a timestamp as ISO-8601 in UTC (e.g. `2026-11-03T18:22:10.000Z`).
class UtcDateTimeConverter implements JsonConverter<DateTime, String> {
  const new();

  @override
  DateTime fromJson(String json) => DateTime.parse(json).toUtc();

  @override
  String toJson(DateTime dateTime) => dateTime.toUtc().toIso8601String();
}
