import 'package:flutter_riverpod/flutter_riverpod.dart';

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

final Provider<DeviceMemory> deviceMemoryProvider = Provider<DeviceMemory>(
  (ref) => const UnknownDeviceMemory(),
);
