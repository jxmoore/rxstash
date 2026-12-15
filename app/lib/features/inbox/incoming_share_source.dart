import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// A file another app shared into RxStash (#57).
@immutable
class SharedFile {
  const new({required this.path, this.mimeType});

  /// Local path of the plugin's (possibly temporary) copy.
  final String path;

  /// MIME type the sender gave, if any.
  final String? mimeType;
}

/// Files shared into the app from other apps (Android share sheet).
/// Behind an interface so tests can fake it; a no-op on Windows.
abstract interface class IncomingShareSource {
  /// Files shared when the app was launched by a share (cold start).
  Future<List<SharedFile>> initialFiles();

  /// Files shared while the app is running.
  Stream<List<SharedFile>> get files;

  /// Marks the initial share as handled, so it isn't delivered again.
  Future<void> reset();
}

/// [IncomingShareSource] backed by `receive_sharing_intent` (Android).
class ReceiveSharingIntentSource implements IncomingShareSource {
  ReceiveSharingIntent get _plugin => ReceiveSharingIntent.instance;

  @override
  Future<List<SharedFile>> initialFiles() async =>
      _convert(await _plugin.getInitialMedia());

  @override
  Stream<List<SharedFile>> get files => _plugin.getMediaStream().map(_convert);

  @override
  Future<void> reset() async {
    await _plugin.reset();
  }

  static List<SharedFile> _convert(List<SharedMediaFile> media) => [
    for (final m in media)
      if (m.type == SharedMediaType.image || m.type == SharedMediaType.file)
        SharedFile(path: m.path, mimeType: m.mimeType),
  ];
}

/// [IncomingShareSource] for platforms without a share target.
class NoIncomingShares implements IncomingShareSource {
  const new();

  @override
  Future<List<SharedFile>> initialFiles() async => const [];

  @override
  Stream<List<SharedFile>> get files => const Stream.empty();

  @override
  Future<void> reset() async {}
}

/// The app's [IncomingShareSource]. Override in tests.
final Provider<IncomingShareSource> incomingShareSourceProvider =
    Provider<IncomingShareSource>(
      (ref) => defaultTargetPlatform == TargetPlatform.android
          ? ReceiveSharingIntentSource()
          : const NoIncomingShares(),
    );
