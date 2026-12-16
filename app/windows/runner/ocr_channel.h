#ifndef RUNNER_OCR_CHANNEL_H_
#define RUNNER_OCR_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// The "rxstash/ocr" method channel (#40): on-device text recognition with
// Windows.Media.Ocr. Nothing leaves the machine.
//
// Methods:
//   isAvailable() -> bool
//   recognize({path}) -> {lines: [{text, left, top, width, height}],
//                         width, height}
//     Boxes are in pixels of the EXIF-oriented image. Errors: not_found,
//     decode_failed, no_ocr_language, ocr_failed.
//
// Recognition runs on a worker thread; the result is posted back to |window|
// as kCompleteMessage and replied to on the platform thread from
// HandleWindowMessage.
class OcrChannel {
 public:
  static constexpr UINT kCompleteMessage = WM_APP + 0x4f43;  // "OC"

  OcrChannel(flutter::BinaryMessenger* messenger, HWND window);
  ~OcrChannel();

  OcrChannel(const OcrChannel&) = delete;
  OcrChannel& operator=(const OcrChannel&) = delete;

  // Delivers a finished recognition. Returns true if |message| was ours.
  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_OCR_CHANNEL_H_
