import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/model_manager.dart';

import 'confirm_dialog.dart';

/// On-device AI settings (#47): mode, local model, download and health.
class AiSettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(aiSettingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('On-device suggestions')),
      body: switch (settings) {
        AsyncData(:final value) => _Body(settings: value),
        AsyncError() => const Center(
          child: Text('Could not load the AI settings.'),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// `806 MB`, `1.1 GB` (decimal units, like download sizes elsewhere).
String formatBytes(int bytes) {
  if (bytes >= 1000 * 1000 * 1000) {
    return '${(bytes / 1e9).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1000 * 1000) return '${(bytes / 1e6).round()} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).round()} KB';
  return '$bytes B';
}

String _megabytes(int bytes) => (bytes / 1e6).toStringAsFixed(0);

/// `4.2 s`, `850 ms`.
String formatRunTime(Duration d) => d.inMilliseconds < 1000
    ? '${d.inMilliseconds} ms'
    : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

String _mode(AiMode mode) => switch (mode) {
  AiMode.off => 'No text recognition or suggestions. Forms start empty.',
  AiMode.heuristics =>
    'Reads the receipt text and fills in fields with rules. Fast, no '
        'download.',
  AiMode.llm =>
    'Also runs a small AI model on this device for better suggestions. '
        'Needs a one-time download.',
};

/// Asks before downloading [model]; starts the download if confirmed.
Future<void> confirmModelDownload(
  BuildContext context,
  WidgetRef ref,
  LlmModelSpec model,
) async {
  final host = Uri.tryParse(model.url)?.host ?? 'the internet';
  final ok = await confirmAction(
    context,
    title: 'Download ${model.displayName}?',
    message:
        'This downloads ${formatBytes(model.sizeBytes)} from $host. Use '
        'Wi-Fi if you can; mobile data may cost extra.\n\n'
        'The model is stored and runs only on this device. Your receipts '
        'are never uploaded.',
    action: 'Download',
  );
  if (!ok) return;
  unawaited(ref.read(modelManagerProvider).download(model));
}

class _Body extends ConsumerWidget {
  const new({required this.settings});

  final AiSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final notifier = ref.read(aiSettingsProvider.notifier);
    final model = settings.model;
    final supported = ref.watch(llmRuntimeLoaderProvider).isSupported;
    final health = ref.watch(llmHealthProvider);

    Future<void> setMode(AiMode? mode) async {
      if (mode == null || mode == settings.mode) return;
      await notifier.change((current) => current.copyWith(mode: mode));
      if (mode != AiMode.llm || !context.mounted) return;
      final status = await ref.read(modelManagerProvider).status(model);
      if (!context.mounted) return;
      if (status is ModelMissing || status is ModelFailed) {
        await confirmModelDownload(context, ref, model);
      }
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Suggestions are made entirely on this device. Only the '
                  'AI model itself is downloaded; receipts and their text '
                  'are never uploaded.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        const _Header('Mode'),
        RadioGroup<AiMode>(
          groupValue: settings.mode,
          onChanged: setMode,
          child: Column(
            children: [
              for (final mode in AiMode.values)
                RadioListTile<AiMode>(
                  key: ValueKey('ai-mode-${mode.name}'),
                  value: mode,
                  title: Text(mode.label),
                  subtitle: Text(_mode(mode)),
                ),
            ],
          ),
        ),
        if (settings.mode == AiMode.llm && health.fellBack)
          _FallbackCard(health: health),
        if (!supported)
          const _Note(
            icon: Icons.info_outline,
            text:
                "The local AI model can't run on this device yet, so text "
                'recognition is used instead.',
          ),
        const _Header('Local AI model'),
        RadioGroup<String>(
          groupValue: settings.modelId,
          onChanged: (id) {
            if (id == null) return;
            unawaited(notifier.change((c) => c.copyWith(modelId: id)));
          },
          child: Column(
            children: [
              for (final m in llmModels)
                RadioListTile<String>(
                  key: ValueKey('ai-model-${m.id}'),
                  value: m.id,
                  title: Text(m.displayName),
                  subtitle: Text(
                    '${formatBytes(m.sizeBytes)} · ${m.license}'
                    '${m.id == defaultLlmModelId ? ' · Recommended' : ''}',
                  ),
                ),
            ],
          ),
        ),
        _ModelStatusCard(model: model, settings: settings),
        if (health.lastRun case final lastRun?)
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Last AI run'),
            subtitle: Text(
              health.lastTimedOut
                  ? 'Gave up after ${formatRunTime(lastRun)}'
                  : formatRunTime(lastRun),
            ),
          ),
      ],
    );
  }
}

/// Download state of the selected model, with the matching actions.
class _ModelStatusCard extends ConsumerWidget {
  const new({required this.model, required this.settings});

  final LlmModelSpec model;
  final AiSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = ref.watch(modelStatusProvider(model));
    final manager = ref.read(modelManagerProvider);
    final size = formatBytes(model.sizeBytes);
    final waiting = settings.mode == AiMode.llm
        ? ' Text recognition is used until then.'
        : '';

    Future<void> remove(String what) async {
      final ok = await confirmAction(
        context,
        title: 'Remove $what?',
        message:
            'This frees up space on this device. You can download the '
            'model again later.',
        action: 'Remove',
        destructive: true,
      );
      if (ok) await manager.delete(model);
    }

    final (
      IconData icon,
      String title,
      String detail,
      List<Widget> actions,
    ) = switch (status) {
      AsyncData(value: ModelReady(:final sizeBytes)) => (
        Icons.check_circle_outline,
        'Downloaded',
        '${formatBytes(sizeBytes)} on this device.',
        [
          OutlinedButton(
            onPressed: () => remove(model.displayName),
            child: const Text('Remove'),
          ),
        ],
      ),
      AsyncData(
        value: ModelDownloading(:final receivedBytes, :final totalBytes),
      ) =>
        (
          Icons.downloading_outlined,
          'Downloading',
          '${_megabytes(receivedBytes)} MB of '
              '${_megabytes(totalBytes)} MB',
          [
            OutlinedButton(
              onPressed: () => manager.cancel(model),
              child: const Text('Cancel'),
            ),
          ],
        ),
      AsyncData(value: ModelVerifying()) => (
        Icons.verified_outlined,
        'Checking the download',
        'Making sure the file is complete and unchanged.',
        const <Widget>[],
      ),
      AsyncData(value: ModelFailed(:final message, :final partialBytes)) => (
        Icons.error_outline,
        'Download failed',
        message,
        [
          FilledButton(
            onPressed: () => manager.download(model),
            child: Text(partialBytes > 0 ? 'Resume' : 'Retry'),
          ),
        ],
      ),
      AsyncData(value: ModelMissing(:final partialBytes))
          when partialBytes > 0 =>
        (
          Icons.pause_circle_outline,
          'Download paused',
          '${_megabytes(partialBytes)} MB of '
              '${_megabytes(model.sizeBytes)} MB downloaded.$waiting',
          [
            TextButton(
              onPressed: () => remove('the partial download'),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => manager.download(model),
              child: const Text('Resume'),
            ),
          ],
        ),
      AsyncError() => (
        Icons.error_outline,
        'Model status unavailable',
        'Could not check the model files.',
        const <Widget>[],
      ),
      AsyncLoading() => (
        Icons.hourglass_empty,
        'Checking…',
        '',
        const <Widget>[],
      ),
      _ => (
        Icons.cloud_download_outlined,
        'Not downloaded',
        'The model is downloaded once and kept on this device.$waiting',
        [
          FilledButton(
            onPressed: () => confirmModelDownload(context, ref, model),
            child: Text('Download ($size)'),
          ),
        ],
      ),
    };
    final downloading = status.value;

    return Card(
      key: const ValueKey('ai-model-status'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '${model.displayName}: $title',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            if (downloading is ModelDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: downloading.progress),
            ] else if (downloading is ModelVerifying) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(detail, style: theme.textTheme.bodyMedium),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown after the LLM was too slow several times in a row.
class _FallbackCard extends ConsumerWidget {
  const new({required this.health});

  final LlmHealth health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('ai-fallback'),
      color: theme.colorScheme.errorContainer,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The local AI model was too slow on this device '
              '(${health.consecutiveSlow} runs in a row), so RxStash is '
              'using text recognition only for now.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: () => ref.read(llmHealthProvider.notifier).reset(),
                  child: const Text('Try the AI model again'),
                ),
                FilledButton(
                  onPressed: () async {
                    ref.read(llmHealthProvider.notifier).reset();
                    await ref
                        .read(aiSettingsProvider.notifier)
                        .change((c) => c.copyWith(mode: AiMode.heuristics));
                  },
                  child: const Text('Use text recognition only'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const new({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
