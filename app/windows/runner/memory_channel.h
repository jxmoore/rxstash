#ifndef RUNNER_MEMORY_CHANNEL_H_
#define RUNNER_MEMORY_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// The "rxstash/memory" method channel (#47): how much physical memory is
// free, so the local AI model isn't loaded when it can't fit.
//
// Methods:
//   availableBytes() -> int (GlobalMemoryStatusEx ullAvailPhys) or null
class MemoryChannel {
 public:
  explicit MemoryChannel(flutter::BinaryMessenger* messenger);

  MemoryChannel(const MemoryChannel&) = delete;
  MemoryChannel& operator=(const MemoryChannel&) = delete;

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_MEMORY_CHANNEL_H_
