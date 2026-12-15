#include "ocr_channel.h"

#include <flutter/standard_method_codec.h>

// C++/WinRT (headers from the Windows SDK; link windowsapp.lib).
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <thread>
#include <utility>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Foundation::Rect;
using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
using winrt::Windows::Graphics::Imaging::BitmapDecoder;
using winrt::Windows::Graphics::Imaging::BitmapInterpolationMode;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Graphics::Imaging::BitmapTransform;
using winrt::Windows::Graphics::Imaging::ColorManagementMode;
using winrt::Windows::Graphics::Imaging::ExifOrientationMode;
using winrt::Windows::Graphics::Imaging::SoftwareBitmap;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Storage::FileAccessMode;
using winrt::Windows::Storage::StorageFile;

using MethodResultPtr =
    std::unique_ptr<flutter::MethodResult<EncodableValue>>;

// The outcome of one recognize call, built on the worker thread.
struct Outcome {
  bool ok = false;
  EncodableValue value;
  std::string code;
  std::string message;
};

// Heap-allocated and passed through PostMessage to the platform thread.
struct Completion {
  MethodResultPtr result;
  Outcome outcome;
};

Outcome Failure(std::string code, std::string message) {
  Outcome o;
  o.code = std::move(code);
  o.message = std::move(message);
  return o;
}

std::string HresultMessage(const winrt::hresult_error& e) {
  return winrt::to_string(e.message()) + " (0x" + [&] {
    char buf[16];
    snprintf(buf, sizeof(buf), "%08X", static_cast<uint32_t>(e.code().value));
    return std::string(buf);
  }() + ")";
}

// OCR engine for the user's languages, else en-US, else any installed one.
OcrEngine CreateEngine() {
  OcrEngine engine = OcrEngine::TryCreateFromUserProfileLanguages();
  if (!engine) {
    engine = OcrEngine::TryCreateFromLanguage(
        winrt::Windows::Globalization::Language(L"en-US"));
  }
  if (!engine) {
    auto languages = OcrEngine::AvailableRecognizerLanguages();
    if (languages.Size() > 0) {
      engine = OcrEngine::TryCreateFromLanguage(languages.GetAt(0));
    }
  }
  return engine;
}

bool IsOcrAvailable() {
  try {
    return OcrEngine::AvailableRecognizerLanguages().Size() > 0;
  } catch (...) {
    return false;
  }
}

// Runs on a worker thread (multithreaded apartment), so blocking .get() on
// WinRT async operations is allowed here.
Outcome Recognize(const std::wstring& raw_path) {
  // StorageFile wants an absolute path with backslashes.
  std::wstring path = raw_path;
  std::replace(path.begin(), path.end(), L'/', L'\\');
  wchar_t full[MAX_PATH * 4];
  DWORD n = GetFullPathNameW(path.c_str(), static_cast<DWORD>(std::size(full)),
                             full, nullptr);
  if (n > 0 && n < std::size(full)) path.assign(full, n);
  DWORD attributes = GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
    return Failure("not_found", "No image file at " + winrt::to_string(path));
  }

  SoftwareBitmap bitmap{nullptr};
  uint32_t image_width = 0;
  uint32_t image_height = 0;
  try {
    StorageFile file = StorageFile::GetFileFromPathAsync(path).get();
    auto stream = file.OpenAsync(FileAccessMode::Read).get();
    BitmapDecoder decoder = BitmapDecoder::CreateAsync(stream).get();
    image_width = decoder.OrientedPixelWidth();
    image_height = decoder.OrientedPixelHeight();

    // Windows.Media.Ocr rejects images larger than MaxImageDimension on
    // either side; scale uniformly (so EXIF rotation doesn't matter) and map
    // the boxes back afterwards.
    BitmapTransform transform;
    const uint32_t max_dim = OcrEngine::MaxImageDimension();
    const uint32_t longest = (std::max)(decoder.PixelWidth(),
                                        decoder.PixelHeight());
    if (longest > max_dim) {
      const double scale = static_cast<double>(max_dim) / longest;
      transform.ScaledWidth((std::max)(
          1u, static_cast<uint32_t>(decoder.PixelWidth() * scale)));
      transform.ScaledHeight((std::max)(
          1u, static_cast<uint32_t>(decoder.PixelHeight() * scale)));
      transform.InterpolationMode(BitmapInterpolationMode::Fant);
    }
    bitmap = decoder
                 .GetSoftwareBitmapAsync(
                     BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied,
                     transform, ExifOrientationMode::RespectExifOrientation,
                     ColorManagementMode::DoNotColorManage)
                 .get();
  } catch (const winrt::hresult_error& e) {
    if (e.code() == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) ||
        e.code() == HRESULT_FROM_WIN32(ERROR_PATH_NOT_FOUND)) {
      return Failure("not_found", HresultMessage(e));
    }
    return Failure("decode_failed",
                   "Could not decode the image: " + HresultMessage(e));
  }
  if (!bitmap || bitmap.PixelWidth() <= 0 || bitmap.PixelHeight() <= 0) {
    return Failure("decode_failed", "The image has no pixels");
  }

  OcrEngine engine{nullptr};
  try {
    engine = CreateEngine();
  } catch (const winrt::hresult_error& e) {
    return Failure("no_ocr_language", HresultMessage(e));
  }
  if (!engine) {
    return Failure("no_ocr_language",
                   "No Windows OCR language is installed. Add one in "
                   "Settings > Time & language > Language & region.");
  }

  try {
    auto ocr = engine.RecognizeAsync(bitmap).get();
    const double sx = static_cast<double>(image_width) / bitmap.PixelWidth();
    const double sy = static_cast<double>(image_height) / bitmap.PixelHeight();

    EncodableList lines;
    for (const auto& line : ocr.Lines()) {
      double left = INFINITY, top = INFINITY, right = -INFINITY,
             bottom = -INFINITY;
      for (const auto& word : line.Words()) {
        const Rect r = word.BoundingRect();
        left = (std::min)(left, static_cast<double>(r.X));
        top = (std::min)(top, static_cast<double>(r.Y));
        right = (std::max)(right, static_cast<double>(r.X + r.Width));
        bottom = (std::max)(bottom, static_cast<double>(r.Y + r.Height));
      }
      if (!(right >= left && bottom >= top)) continue;  // A line with no words.
      lines.push_back(EncodableValue(EncodableMap{
          {EncodableValue("text"),
           EncodableValue(winrt::to_string(line.Text()))},
          {EncodableValue("left"), EncodableValue(left * sx)},
          {EncodableValue("top"), EncodableValue(top * sy)},
          {EncodableValue("width"), EncodableValue((right - left) * sx)},
          {EncodableValue("height"), EncodableValue((bottom - top) * sy)},
      }));
    }

    Outcome o;
    o.ok = true;
    o.value = EncodableValue(EncodableMap{
        {EncodableValue("lines"), EncodableValue(std::move(lines))},
        {EncodableValue("width"),
         EncodableValue(static_cast<int32_t>(image_width))},
        {EncodableValue("height"),
         EncodableValue(static_cast<int32_t>(image_height))},
    });
    return o;
  } catch (const winrt::hresult_error& e) {
    return Failure("ocr_failed", HresultMessage(e));
  }
}

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return {};
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                              nullptr, 0);
  std::wstring out(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n);
  return out;
}

}  // namespace

OcrChannel::OcrChannel(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "rxstash/ocr",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
}

OcrChannel::~OcrChannel() { channel_->SetMethodCallHandler(nullptr); }

void OcrChannel::HandleMethodCall(
    const flutter::MethodCall<EncodableValue>& call, MethodResultPtr result) {
  if (call.method_name() == "isAvailable") {
    result->Success(EncodableValue(IsOcrAvailable()));
    return;
  }
  if (call.method_name() != "recognize") {
    result->NotImplemented();
    return;
  }

  const auto* args = std::get_if<EncodableMap>(call.arguments());
  const std::string* path = nullptr;
  if (args) {
    auto it = args->find(EncodableValue("path"));
    if (it != args->end()) path = std::get_if<std::string>(&it->second);
  }
  if (!path || path->empty()) {
    result->Error("bad_args", "recognize needs a 'path' string");
    return;
  }

  std::wstring wide_path = Utf8ToWide(*path);
  HWND window = window_;
  std::thread([window, wide_path = std::move(wide_path),
               result = std::move(result)]() mutable {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    Outcome outcome;
    try {
      outcome = Recognize(wide_path);
    } catch (const winrt::hresult_error& e) {
      outcome = Failure("ocr_failed", HresultMessage(e));
    } catch (...) {
      outcome = Failure("ocr_failed", "Unexpected error during OCR");
    }
    winrt::uninit_apartment();

    auto* done = new Completion{std::move(result), std::move(outcome)};
    if (!PostMessage(window, OcrChannel::kCompleteMessage, 0,
                     reinterpret_cast<LPARAM>(done))) {
      // The window is gone; nobody is listening for the reply.
      delete done;
    }
  }).detach();
}

bool OcrChannel::HandleWindowMessage(UINT message, WPARAM, LPARAM lparam) {
  if (message != kCompleteMessage) return false;
  std::unique_ptr<Completion> done(reinterpret_cast<Completion*>(lparam));
  if (done && done->result) {
    if (done->outcome.ok) {
      done->result->Success(done->outcome.value);
    } else {
      done->result->Error(done->outcome.code, done->outcome.message);
    }
  }
  return true;
}
