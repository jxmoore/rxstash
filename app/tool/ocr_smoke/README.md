# OCR smoke checks

OCR runs on the device: ML Kit's bundled Latin model on Android (#39) and
Windows.Media.Ocr on Windows (#40). Nothing is sent over the network. These two
entry points check it on real hardware without going through the app UI. Run
them from `app/`.

## Look at OCR on any image (Android or Windows)

`lib/ai/ocr_debug_main.dart` is a tiny app: pick an image, it runs the
platform `OcrEngine`, draws each line's box in red over the image, and lists
the text. It also prints every line and box to the console with an `OCR`
prefix.

```sh
flutter run -t lib/ai/ocr_debug_main.dart              # pick with the button
flutter run -d windows -t lib/ai/ocr_debug_main.dart \
  --dart-define=OCR_IMAGE=C:\path\to\receipt.jpg      # run on a file at start
```

On Android, `OCR_IMAGE` must be a path the app can read, such as a file you
pushed to its storage. Using the picker is easier.

## Automated Windows check

`ocr_windows_smoke.dart` draws a receipt-like PNG with the `image` package,
runs `WindowsOcrEngine` on it through the real `rxstash/ocr` channel, checks
the words and boxes, an oversized image (the downscale path), and the
`not_found` and `decode_failed` errors. Then it exits.

```sh
flutter run -d windows -t tool/ocr_smoke/ocr_windows_smoke.dart
```

It prints `OCR SMOKE PASS` (exit code 0) or `OCR SMOKE FAIL: ...` (exit code 1).
It is a plain `main()` because the project doesn't depend on
`integration_test`.

If it reports `no_ocr_language`, add a language with OCR support in Windows
Settings > Time & language > Language & region.
