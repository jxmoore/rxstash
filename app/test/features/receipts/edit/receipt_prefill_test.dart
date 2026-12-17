import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/edit/ai_prefill.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';
import 'package:rxstash/features/settings/app_settings_store.dart';

import '../../../ai/ocr_helpers.dart';
import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';
import '../../../test_temp.dart';

const _draftId = '01JF3K0000000000000000PRFL';
const _draftAttachments = [
  Attachment(file: 'img_1.jpg', mime: 'image/jpeg'),
  Attachment(file: 'img_2.jpg', mime: 'image/jpeg'),
];

final DateTime _suggestedDate = DateTime(2024, 3, 5);

FieldSuggestion<T> _h<T>(T value) => FieldSuggestion(
  value: value,
  confidence: 0.6,
  source: SuggestionSource.heuristic,
);

FieldSuggestion<T> _llm<T>(T value) => FieldSuggestion(
  value: value,
  confidence: 0.9,
  source: SuggestionSource.llm,
);

final ReceiptSuggestions _fast = ReceiptSuggestions(
  serviceDate: _h(_suggestedDate),
  provider: _h('CVS Pharmacy'),
  description: _h('Atorvastatin 20mg'),
  amountCents: _h(1250),
  categoryId: _h(CategoryIds.pharmacy),
);

/// Returns some text for any image, and records what it was asked.
class _FakeOcr implements OcrEngine {
  final List<String> calls = [];

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrResult> recognize(String imagePath) async {
    calls.add(imagePath);
    return ocrOf(['some receipt text']);
  }
}

/// Answers [result], once [release] completes if `gated`.
class _FakeSuggester implements Suggester {
  new(this.result, {bool gated = false}) {
    if (!gated) release.complete();
  }

  final ReceiptSuggestions result;
  final Completer<void> release = Completer<void>();

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    await release.future;
    return result;
  }
}

Finder _field(String key) => find.byKey(Key(key));

class _Harness {
  new(this.tester, this.service, {this.ocr, this.settings});

  final WidgetTester tester;

  /// Replaces the app's suggestion service, if given.
  final SuggestionService? service;

  /// Replaces the platform OCR engine, if given.
  final OcrEngine? ocr;

  /// AI settings to start with.
  final AiSettings? settings;
  late final AppDatabase db = memoryDatabase();
  late final Directory temp = Directory.systemTemp.createTempSync(
    'rxstash_prefill_',
  );
  late final ImageStore store = ImageStore(temp);
  late final GoRouter router;
  late final ProviderContainer container;

  ReceiptRepository get repo => container.read(receiptRepositoryProvider);

  Future<void> pump({Size size = desktopSize}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);

    router = createAppRouter(initialLocation: Routes.receipts);
    container = ProviderContainer(
      overrides: [
        routerProvider.overrideWithValue(router),
        appDatabaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWith((ref) async => store),
        appSettingsStoreProvider.overrideWith((ref) async {
          final store = AppSettingsStore.inDirectory(
            Directory(p.join(temp.path, 'settings')),
          );
          if (settings case final s?) await store.writeAi(s);
          return store;
        }),
        if (service case final s?)
          suggestionServiceProvider.overrideWithValue(s),
        if (ocr case final o?) ocrEngineProvider.overrideWithValue(o),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      container.dispose();
      router.dispose();
      await tester.runAsync(db.close);
      deleteTempDir(temp);
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RxStashApp(),
      ),
    );
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> openDraft() async {
    final dir = Directory(p.join(temp.path, _draftId))
      ..createSync(recursive: true);
    for (final a in _draftAttachments) {
      File(p.join(dir.path, a.file)).writeAsBytesSync([1, 2, 3]);
    }
    router.go(
      Routes.newReceipt,
      extra: const NewReceiptDraft(
        receiptId: _draftId,
        attachments: _draftAttachments,
      ),
    );
    await settle();
  }

  String text(String key) =>
      tester.widget<TextField>(_field(key)).controller!.text;

  String? get category => tester
      .widget<DropdownButtonFormField<String>>(_field('receipt-category'))
      .initialValue;

  bool showsDate(DateTime date) =>
      find.text(DateFormat.yMMMd().format(date)).evaluate().isNotEmpty;

  Finder bar(String field) => _field('suggestion-$field');

  Future<void> tapKey(String key) async {
    await tester.ensureVisible(_field(key));
    await tester.tap(_field(key));
    await settle();
  }

  Future<void> save() async {
    await tester.tap(_field('receipt-save-action'));
    await settle();
  }

  Future<Receipt?> saved() =>
      tester.runAsync<Receipt?>(() => repo.getReceipt(_draftId));
}

SuggestionService _service(
  _FakeOcr ocr,
  _FakeSuggester fast, {
  _FakeSuggester? slow,
}) => SuggestionService(ocr, suggesters: [fast], slowSuggesters: [?slow]);

void main() {
  testWidgets('a captured receipt opens pre-filled for review', (tester) async {
    final ocr = _FakeOcr();
    final h = _Harness(tester, _service(ocr, _FakeSuggester(_fast)));
    await h.pump();
    await h.openDraft();

    // Both pages were read, from the image store.
    expect(ocr.calls, [
      for (final a in _draftAttachments) p.join(h.temp.path, _draftId, a.file),
    ]);
    expect(h.showsDate(_suggestedDate), isTrue);
    expect(h.text('receipt-provider'), 'CVS Pharmacy');
    expect(h.text('receipt-description'), 'Atorvastatin 20mg');
    expect(h.text('receipt-amount'), '12.50');
    expect(h.category, CategoryIds.pharmacy);
    for (final f in PrefillFields.all) {
      expect(h.bar(f), findsOneWidget, reason: f);
    }
    expect(find.text('Suggested — check it'), findsNWidgets(5));
    expect(
      find.text('Check the 5 suggested fields before saving.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Accept suggested amount'), findsOneWidget);
    expect(find.byTooltip('Dismiss suggested provider'), findsOneWidget);

    // Nothing is saved until the user saves; then leaving the suggestions
    // in place accepts them.
    expect(await h.saved(), isNull);
    await h.save();
    final saved = (await h.saved())!;
    expect(saved.provider, 'CVS Pharmacy');
    expect(saved.amountCents, 1250);
    expect(saved.serviceDate, DateTime.utc(2024, 3, 5));
    expect(saved.category, CategoryIds.pharmacy);
    expect(
      saved.ai,
      const AiInfo(suggestedBy: 'heuristic', acceptedFields: PrefillFields.all),
    );
  });

  testWidgets('suggestions only fill fields the user has not touched', (
    tester,
  ) async {
    final fast = _FakeSuggester(_fast, gated: true);
    final h = _Harness(tester, _service(_FakeOcr(), fast));
    await h.pump();
    await h.openDraft();
    expect(find.text('Reading receipt…'), findsOneWidget);

    // The form is usable while the receipt is read.
    await tester.enterText(_field('receipt-provider'), 'Walgreens');
    await tester.enterText(_field('receipt-amount'), '9.99');
    fast.release.complete();
    await h.settle();

    expect(find.text('Reading receipt…'), findsNothing);
    expect(h.text('receipt-provider'), 'Walgreens');
    expect(h.text('receipt-amount'), '9.99');
    expect(h.bar(PrefillFields.provider), findsNothing);
    expect(h.bar(PrefillFields.amountCents), findsNothing);
    expect(h.text('receipt-description'), 'Atorvastatin 20mg');
    expect(h.bar(PrefillFields.description), findsOneWidget);

    // Editing a suggested field makes it the user's.
    await tester.enterText(_field('receipt-description'), 'Statin refill');
    await tester.pump();
    expect(h.bar(PrefillFields.description), findsNothing);

    await h.save();
    final saved = (await h.saved())!;
    expect(saved.provider, 'Walgreens');
    expect(saved.description, 'Statin refill');
    expect(saved.ai!.suggestedBy, 'heuristic');
    expect(saved.ai!.acceptedFields, [
      PrefillFields.serviceDate,
      PrefillFields.category,
    ]);
  });

  testWidgets('the local AI pass only replaces untouched suggestions', (
    tester,
  ) async {
    final slow = _FakeSuggester(
      ReceiptSuggestions(
        provider: _llm('CVS'),
        description: _llm('Atorvastatin 20 mg tablets'),
        amountCents: _llm(1999),
        categoryId: _llm(CategoryIds.otc),
        llmModelId: 'tiny-model',
      ),
      gated: true,
    );
    final h = _Harness(
      tester,
      _service(_FakeOcr(), _FakeSuggester(_fast), slow: slow),
    );
    await h.pump();
    await h.openDraft();

    expect(h.text('receipt-provider'), 'CVS Pharmacy');
    expect(
      find.text('Check the suggested fields. Local AI is still refining them…'),
      findsOneWidget,
    );

    // Accept the provider, edit the description, leave the rest.
    await h.tapKey('suggestion-accept-${PrefillFields.provider}');
    expect(h.bar(PrefillFields.provider), findsNothing);
    await tester.enterText(_field('receipt-description'), 'Lipitor');
    slow.release.complete();
    await h.settle();

    expect(h.text('receipt-provider'), 'CVS Pharmacy');
    expect(h.text('receipt-description'), 'Lipitor');
    expect(h.text('receipt-amount'), '19.99');
    expect(h.category, CategoryIds.otc);
    expect(find.text('Suggested by local AI — check it'), findsNWidgets(2));
    expect(
      find.text('Check the 3 suggested fields before saving.'),
      findsOneWidget,
    );

    await h.save();
    final saved = (await h.saved())!;
    expect(saved.amountCents, 1999);
    expect(saved.ai!.suggestedBy, 'heuristic+llm:tiny-model');
    expect(saved.ai!.acceptedFields, [
      PrefillFields.serviceDate,
      PrefillFields.provider,
      PrefillFields.amountCents,
      PrefillFields.category,
    ]);
  });

  testWidgets('a field the user edited is not replaced by the AI pass', (
    tester,
  ) async {
    final slow = _FakeSuggester(
      ReceiptSuggestions(provider: _llm('CVS'), llmModelId: 'tiny-model'),
      gated: true,
    );
    final h = _Harness(
      tester,
      _service(_FakeOcr(), _FakeSuggester(_fast), slow: slow),
    );
    await h.pump();
    await h.openDraft();
    await tester.enterText(_field('receipt-provider'), 'CVS #123');
    slow.release.complete();
    await h.settle();

    expect(h.text('receipt-provider'), 'CVS #123');
    await h.save();
    final saved = (await h.saved())!;
    // The AI ran, but only heuristic suggestions were kept.
    expect(saved.ai!.suggestedBy, 'heuristic');
    expect(saved.ai!.acceptedFields, isNot(contains(PrefillFields.provider)));
  });

  testWidgets('accept keeps a suggestion; dismiss puts the field back', (
    tester,
  ) async {
    final h = _Harness(tester, _service(_FakeOcr(), _FakeSuggester(_fast)));
    await h.pump(size: phoneSize);
    await h.openDraft();

    await h.tapKey('suggestion-accept-${PrefillFields.amountCents}');
    expect(h.bar(PrefillFields.amountCents), findsNothing);
    expect(h.text('receipt-amount'), '12.50');

    await h.tapKey('suggestion-dismiss-${PrefillFields.provider}');
    expect(h.bar(PrefillFields.provider), findsNothing);
    expect(h.text('receipt-provider'), '');

    await h.tapKey('suggestion-dismiss-${PrefillFields.serviceDate}');
    expect(h.showsDate(todayAsServiceDate()), isTrue);

    await h.tapKey('suggestion-dismiss-${PrefillFields.category}');
    expect(h.category, CategoryIds.medical);

    expect(
      find.text('Check the suggested field before saving.'),
      findsOneWidget,
    );
    await h.tapKey('suggestion-accept-${PrefillFields.description}');
    expect(find.byKey(const Key('prefill-banner')), findsNothing);

    await tester.enterText(_field('receipt-provider'), 'Rite Aid');
    await h.save();
    final saved = (await h.saved())!;
    expect(saved.provider, 'Rite Aid');
    expect(saved.category, CategoryIds.medical);
    expect(
      saved.ai,
      const AiInfo(
        suggestedBy: 'heuristic',
        acceptedFields: [PrefillFields.description, PrefillFields.amountCents],
      ),
    );
  });

  testWidgets('Accept all clears every suggestion style', (tester) async {
    final h = _Harness(tester, _service(_FakeOcr(), _FakeSuggester(_fast)));
    await h.pump();
    await h.openDraft();
    await h.tapKey('prefill-accept-all');
    for (final f in PrefillFields.all) {
      expect(h.bar(f), findsNothing, reason: f);
    }
    expect(h.text('receipt-provider'), 'CVS Pharmacy');
  });

  testWidgets('editing a saved receipt never suggests', (tester) async {
    final ocr = _FakeOcr();
    final h = _Harness(tester, _service(ocr, _FakeSuggester(_fast)));
    await h.pump();
    await tester.runAsync(() => h.repo.save(fullReceipt('01EDIT')));
    h.router.go(Routes.receiptEdit('01EDIT'));
    await h.settle();

    expect(find.text('Edit receipt'), findsOneWidget);
    expect(ocr.calls, isEmpty);
    expect(h.text('receipt-provider'), 'Walgreens');
    expect(find.byKey(const Key('prefill-banner')), findsNothing);
    expect(find.text('Suggested — check it'), findsNothing);
  });

  testWidgets('with AI off the form starts empty', (tester) async {
    final ocr = _FakeOcr();
    final h = _Harness(
      tester,
      null,
      ocr: ocr,
      settings: const AiSettings(mode: AiMode.off),
    );
    await h.pump();
    await h.openDraft();

    expect(ocr.calls, isEmpty);
    expect(h.text('receipt-provider'), '');
    expect(h.text('receipt-amount'), '');
    expect(h.showsDate(todayAsServiceDate()), isTrue);
    expect(find.byKey(const Key('prefill-banner')), findsNothing);

    await tester.enterText(_field('receipt-provider'), 'CVS');
    await tester.enterText(_field('receipt-description'), 'Statin');
    await tester.enterText(_field('receipt-amount'), '5');
    await h.save();
    expect((await h.saved())!.ai, isNull);
  });

  testWidgets('the default settings read the receipt with the parser', (
    tester,
  ) async {
    final ocr = _FakeOcr();
    final h = _Harness(tester, null, ocr: ocr);
    await h.pump();
    await h.openDraft();
    expect(ocr.calls, hasLength(2));
  });

  testWidgets('nothing found leaves the form empty and ai unset', (
    tester,
  ) async {
    final h = _Harness(
      tester,
      _service(_FakeOcr(), _FakeSuggester(ReceiptSuggestions.empty)),
    );
    await h.pump();
    await h.openDraft();
    expect(h.text('receipt-provider'), '');
    expect(find.byKey(const Key('prefill-banner')), findsNothing);
  });
}
