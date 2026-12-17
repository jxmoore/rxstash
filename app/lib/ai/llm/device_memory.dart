import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/llm/llm_models.dart';

/// Reports how much memory is free, so the LLM isn't loaded on a device
/// that can't hold it (#47).
abstract interface class DeviceMemory {
  /// Bytes of memory available right now, or null when unknown.
  Future<int?> availableBytes();
}

class UnknownDeviceMemory implements DeviceMemory {
  const new();

  @override
  Future<int?> availableBytes() async => null;
}

/// Asks the native side over the `rxstash/memory` channel: Android's
/// `ActivityManager.MemoryInfo.availMem`, Windows' `GlobalMemoryStatusEx`
/// `ullAvailPhys`.
class PlatformDeviceMemory implements DeviceMemory {
  const new([this._channel = const MethodChannel('rxstash/memory')]);

  final MethodChannel _channel;

  @override
  Future<int?> availableBytes() async {
    try {
      final bytes = await _channel.invokeMethod<int>('availableBytes');
      return bytes != null && bytes > 0 ? bytes : null;
    } on Object catch (e) {
      debugPrint('PlatformDeviceMemory: $e');
      return null;
    }
  }
}

/// How much free memory a model needs, as a multiple of its file size
/// (weights plus context and working buffers).
const double modelMemoryFactor = 1.5;

extension DeviceMemoryCheck on DeviceMemory {
  /// Whether there seems to be enough free memory to load [model]: at least
  /// [modelMemoryFactor] times its size. True when unknown; never throws.
  Future<bool> hasMemoryFor(LlmModelSpec model) async {
    final int? available;
    try {
      available = await availableBytes();
    } on Object {
      return true;
    }
    if (available == null) return true;
    return available >= model.sizeBytes * modelMemoryFactor;
  }
}

final Provider<DeviceMemory> deviceMemoryProvider = Provider<DeviceMemory>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.windows when !kIsWeb => const PlatformDeviceMemory(),
    _ => const UnknownDeviceMemory(),
  },
);
