#include "memory_channel.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <cstdint>

MemoryChannel::MemoryChannel(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "rxstash/memory",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() != "availableBytes") {
          result->NotImplemented();
          return;
        }
        MEMORYSTATUSEX status = {};
        status.dwLength = sizeof(status);
        if (!GlobalMemoryStatusEx(&status)) {
          result->Success();
          return;
        }
        result->Success(
            flutter::EncodableValue(static_cast<int64_t>(status.ullAvailPhys)));
      });
}
