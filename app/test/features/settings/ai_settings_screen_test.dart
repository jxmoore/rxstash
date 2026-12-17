import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/model_manager.dart';
import 'package:rxstash/features/settings/ai_settings_screen.dart';
import 'package:rxstash/features/settings/app_settings_store.dart';

import '../../test_temp.dart';

/// A [ModelManager] whose statuses the test sets, recording calls.
class FakeModelManager implements ModelManager {
  final Map<String, ModelStatus> statuses = {};
  final StreamController<(String, ModelStatus)> _changes =
      StreamController.broadcast();
  final List<String> downloads = [];
  final List<String> cancels = [];
  final List<String> deletes = [];

  void set(LlmModelSpec model, ModelStatus status) {
    statuses[model.id] = status;
    _changes.add((model.id, status));
  }

  @override
  Stream<ModelStatus> watch(LlmModelSpec model) async* {
    yield statuses[model.id] ?? const ModelMissing();
    yield* _changes.stream.where((c) => c.$1 == model.id).map((c) => c.$2);
  }

  @override
  Future<ModelStatus> status(LlmModelSpec model) async =>
      statuses[model.id] ?? const ModelMissing();

  @override
  Future<void> download(LlmModelSpec model) async => downloads.add(model.id);

  @override
  Future<void> cancel(LlmModelSpec model) async => cancels.add(model.id);

  @override
  Future<void> delete(LlmModelSpec model) async {
    deletes.add(model.id);
    set(model, const ModelMissing());
  }
}

class Harness {
  new(this.store, this.manager, this.container);

  final AppSettingsStore store;
  final FakeModelManager manager;
  final ProviderContainer container;
}

Future<Harness> pumpAiSettings(
  WidgetTester tester, {
  AiSettings? initial,
  void Function(FakeModelManager manager)? setUp,
  bool animating = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(900, 2400);
  addTearDown(tester.view.reset);

  final root = (await tester.runAsync(() async => tempDir('rxstash_ai')))!;
  addTearDown(() => deleteTempDir(root));
  final store = AppSettingsStore.inDirectory(root);
  if (initial != null) await tester.runAsync(() => store.writeAi(initial));
  final manager = FakeModelManager();
  setUp?.call(manager);

  final container = ProviderContainer(
    overrides: [
      appSettingsStoreProvider.overrideWith((ref) async => store),
      modelManagerProvider.overrideWithValue(manager),
      llmRuntimeLoaderProvider.overrideWithValue(
        const UnsupportedLlmRuntimeLoader(),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AiSettingsScreen()),
    ),
  );
  await settle(tester, animating: animating);
  return Harness(store, manager, container);
}

/// Lets real file IO finish, then rebuilds. Pass [animating] while an
/// endless progress animation runs.
Future<void> settle(WidgetTester tester, {bool animating = false}) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
  if (animating) {
    await tester.pump(const Duration(milliseconds: 300));
  } else {
    await tester.pumpAndSettle();
  }
}

/// Pumps until the saved AI settings satisfy [done] (about 5 s at most).
Future<AiSettings?> waitForSaved(
  WidgetTester tester,
  AppSettingsStore store,
  bool Function(AiSettings) done,
) async {
  AiSettings? value;
  for (var i = 0; i < 100; i++) {
    value = await tester.runAsync(store.readAi);
    if (value != null && done(value)) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  return value;
}

Finder modeTile(AiMode mode) => find.byKey(ValueKey('ai-mode-${mode.name}'));

void main() {
  final model = defaultLlmModel;

  testWidgets('shows the modes, the privacy note and the models', (
    tester,
  ) async {
    await pumpAiSettings(tester);

    for (final mode in AiMode.values) {
      expect(find.text(mode.label), findsOneWidget);
    }
    expect(find.textContaining('never uploaded'), findsOneWidget);
    for (final m in llmModels) {
      expect(find.text(m.displayName), findsOneWidget);
    }
    expect(find.textContaining('1.1 GB · Apache 2.0'), findsWidgets);
    // Tests have no llama.cpp runtime.
    expect(find.textContaining("can't run on this device"), findsOneWidget);
  });

  testWidgets('the chosen mode and model are saved', (tester) async {
    final h = await pumpAiSettings(tester);

    await tester.tap(modeTile(AiMode.off));
    await settle(tester);
    var saved = await waitForSaved(
      tester,
      h.store,
      (s) => s.mode == AiMode.off,
    );
    expect(saved!.mode, AiMode.off);

    final other = llmModels[1];
    await tester.tap(find.byKey(ValueKey('ai-model-${other.id}')));
    await settle(tester);
    saved = await waitForSaved(tester, h.store, (s) => s.modelId == other.id);
    expect(saved!.modelId, other.id);
    expect(find.text('${other.displayName}: Not downloaded'), findsOneWidget);
  });

  testWidgets('choosing the local model offers the download', (tester) async {
    final h = await pumpAiSettings(tester);

    await tester.tap(modeTile(AiMode.llm));
    await settle(tester);

    expect(find.text('Download ${model.displayName}?'), findsOneWidget);
    expect(find.textContaining('1.1 GB from huggingface.co'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Download'));
    await settle(tester);

    expect(h.manager.downloads, [model.id]);
    final saved = await waitForSaved(
      tester,
      h.store,
      (s) => s.mode == AiMode.llm,
    );
    expect(saved!.mode, AiMode.llm);
    // Until the model is ready the text recognition carries on.
    expect(find.textContaining('Text recognition is used until'), findsOne);
  });

  testWidgets('declining the download keeps the mode and downloads nothing', (
    tester,
  ) async {
    final h = await pumpAiSettings(tester);

    await tester.tap(modeTile(AiMode.llm));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(tester);

    expect(h.manager.downloads, isEmpty);
    expect(find.text('Download (1.1 GB)'), findsOneWidget);
  });

  testWidgets('download, progress and cancel', (tester) async {
    final h = await pumpAiSettings(
      tester,
      initial: const AiSettings(mode: AiMode.llm),
    );

    await tester.tap(find.text('Download (1.1 GB)'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Download'));
    await settle(tester);
    expect(h.manager.downloads, [model.id]);

    h.manager.set(
      model,
      ModelDownloading(receivedBytes: 500000000, totalBytes: model.sizeBytes),
    );
    await settle(tester);
    expect(find.text('500 MB of 1117 MB'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(500000000 / model.sizeBytes, 1e-9));

    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await settle(tester);
    expect(h.manager.cancels, [model.id]);

    h.manager.set(model, const ModelMissing(partialBytes: 500000000));
    await settle(tester);
    expect(find.text('${model.displayName}: Download paused'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Resume'));
    await settle(tester);
    expect(h.manager.downloads, [model.id, model.id]);
  });

  testWidgets('verifying, then ready with Remove', (tester) async {
    final h = await pumpAiSettings(
      tester,
      setUp: (m) => m.set(model, const ModelVerifying()),
      animating: true,
    );
    expect(find.text('${model.displayName}: Checking the download'), findsOne);

    h.manager.set(
      model,
      ModelReady(path: 'x.gguf', sizeBytes: model.sizeBytes),
    );
    await settle(tester);
    expect(find.text('${model.displayName}: Downloaded'), findsOneWidget);
    expect(find.text('1.1 GB on this device.'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Remove'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);
    expect(h.manager.deletes, [model.id]);
    expect(find.text('Download (1.1 GB)'), findsOneWidget);
  });

  testWidgets('a failed download shows the message and Retry', (tester) async {
    final h = await pumpAiSettings(
      tester,
      setUp: (m) => m.set(model, const ModelFailed('No connection.')),
    );
    expect(find.text('No connection.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await settle(tester);
    expect(h.manager.downloads, [model.id]);

    h.manager.set(model, const ModelFailed('Stalled.', partialBytes: 10));
    await settle(tester);
    expect(find.widgetWithText(FilledButton, 'Resume'), findsOneWidget);
  });

  testWidgets('after repeated slow runs it offers text recognition only', (
    tester,
  ) async {
    final h = await pumpAiSettings(
      tester,
      initial: const AiSettings(mode: AiMode.llm),
    );
    expect(find.byKey(const ValueKey('ai-fallback')), findsNothing);
    final health = h.container.read(llmHealthProvider.notifier);
    for (var i = 0; i < LlmHealth.fallbackAfter; i++) {
      health.record(const Duration(seconds: 15), timedOut: true);
    }
    await settle(tester);

    expect(find.byKey(const ValueKey('ai-fallback')), findsOneWidget);
    expect(find.text('Gave up after 15.0 s'), findsOneWidget);

    await tester.tap(find.text('Use text recognition only'));
    await settle(tester);
    final saved = await waitForSaved(
      tester,
      h.store,
      (s) => s.mode == AiMode.heuristics,
    );
    expect(saved!.mode, AiMode.heuristics);
    expect(h.container.read(llmHealthProvider).fellBack, isFalse);
    expect(find.byKey(const ValueKey('ai-fallback')), findsNothing);
  });

  testWidgets('shows the last run time', (tester) async {
    final h = await pumpAiSettings(tester);
    h.container
        .read(llmHealthProvider.notifier)
        .record(const Duration(milliseconds: 4200));
    await settle(tester);
    expect(find.text('Last AI run'), findsOneWidget);
    expect(find.text('4.2 s'), findsOneWidget);
  });
}
