import 'package:flutter/foundation.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';

/// What the export is made of.
enum ExportFormat {
  zip(
    'ZIP',
    'Images, a CSV summary and receipts.json',
    'zip',
    'application/zip',
  ),
  csv('CSV', 'A spreadsheet of the receipts, no images', 'csv', 'text/csv'),
  pdf(
    'PDF',
    'A summary table, then one page per image',
    'pdf',
    'application/pdf',
  );

  new(this.label, this.description, this.extension, this.mime);

  final String label;
  final String description;
  final String extension;
  final String mime;
}

/// Which time span to export.
enum ExportPeriod {
  taxYear('Tax year'),
  dateRange('Date range'),
  allTime('All time');

  new(this.label);

  final String label;
}

/// Which receipts to export by status.
enum ExportStatusScope {
  all('All'),

  /// Unreimbursed or submitted: money still to claim.
  outstanding('Outstanding'),

  /// Paid back by the HSA.
  reimbursed('Reimbursed');

  new(this.label);

  final String label;

  bool matches(ReimbursementStatus status) => switch (this) {
    all => true,
    outstanding => status.isOutstanding,
    reimbursed => status == ReimbursementStatus.reimbursed,
  };
}

/// The receipts an export covers. Pure, so the screen's preview and the
/// export itself always agree.
@immutable
class ExportScope {
  const new({
    this.period = ExportPeriod.taxYear,
    this.year,
    this.from,
    this.to,
    this.status = ExportStatusScope.all,
    this.categories = const {},
    this.selectedIds,
    this.useSelection = false,
  });

  final ExportPeriod period;

  /// Tax (calendar) year for [ExportPeriod.taxYear]; null matches nothing.
  final int? year;

  /// Inclusive service-date bounds for [ExportPeriod.dateRange] (only the
  /// calendar date counts). Null means unbounded.
  final DateTime? from;
  final DateTime? to;

  final ExportStatusScope status;

  /// Category ids; empty means every category.
  final Set<String> categories;

  /// Receipts picked elsewhere (bulk actions); only used with
  /// [useSelection], which then overrides every other criterion.
  final List<String>? selectedIds;
  final bool useSelection;

  /// Whether the selection decides the scope.
  bool get bySelection => useSelection && selectedIds != null;

  /// Whether [receipt] is in the export.
  bool includes(Receipt receipt) {
    if (receipt.deleted) return false;
    if (bySelection) return selectedIds!.contains(receipt.id);
    if (!status.matches(receipt.status)) return false;
    if (categories.isNotEmpty && !categories.contains(receipt.category)) {
      return false;
    }
    final day = _day(receipt.serviceDate);
    return switch (period) {
      ExportPeriod.allTime => true,
      ExportPeriod.taxYear => year != null && receipt.serviceDate.year == year,
      ExportPeriod.dateRange =>
        (from == null || day >= _day(from!)) &&
            (to == null || day <= _day(to!)),
    };
  }

  /// The receipts of [all] in this scope, in export order.
  List<Receipt> apply(Iterable<Receipt> all) =>
      sortReceiptsForExport(all.where(includes));

  /// A short name for file names, e.g. `2026`, `2026-01-01_to_2026-06-30`.
  String get fileLabel {
    if (bySelection) return 'selected';
    return switch (period) {
      ExportPeriod.taxYear => year?.toString() ?? 'year',
      ExportPeriod.allTime => 'all',
      ExportPeriod.dateRange => [
        if (from case final f?) formatIsoDate(f) else 'start',
        if (to case final t?) formatIsoDate(t) else 'today',
      ].join('_to_'),
    };
  }

  ExportScope copyWith({
    ExportPeriod? period,
    int? year,
    DateTime? from,
    DateTime? to,
    ExportStatusScope? status,
    Set<String>? categories,
    bool? useSelection,
  }) => ExportScope(
    period: period ?? this.period,
    year: year ?? this.year,
    from: from ?? this.from,
    to: to ?? this.to,
    status: status ?? this.status,
    categories: categories ?? this.categories,
    selectedIds: selectedIds,
    useSelection: useSelection ?? this.useSelection,
  );

  static int _day(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
}

/// Preview numbers for an export.
@immutable
class ExportSummary {
  const new({
    required this.count,
    required this.totalCents,
    required this.attachmentCount,
    required this.imageCount,
  });

  factory of(Iterable<Receipt> receipts) {
    var count = 0;
    var total = 0;
    var attachments = 0;
    var images = 0;
    for (final r in receipts) {
      count++;
      total += r.amountCents;
      attachments += r.attachments.length;
      images += r.attachments.where(isImageAttachment).length;
    }
    return ExportSummary(
      count: count,
      totalCents: total,
      attachmentCount: attachments,
      imageCount: images,
    );
  }

  final int count;
  final int totalCents;
  final int attachmentCount;
  final int imageCount;
}
