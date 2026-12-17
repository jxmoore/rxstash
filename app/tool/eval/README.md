# Receipt suggestion eval (#42, #45)

Measures how well a suggester (the heuristic parser, the local LLM, or both
merged as the app does) fills in receipt fields from OCR text, and how long
it takes per receipt.

## Never commit real receipts

`app/eval_data/` is **gitignored** (in both the root and `app/` `.gitignore`)
because it holds real medical receipts and this repository is public.
`test/ai/eval_data_ignored_test.dart` fails if git would track anything
there. Check before committing:

```
git check-ignore -v app/eval_data/receipts/anything.jpg   # must print a rule
git status --short app/eval_data                          # must print nothing
```

Only hand-written, **synthetic** cases go in the repo, under
`test/ai/fixtures/`.

## Adding a receipt

Put three files with the same `<name>` in `app/eval_data/receipts/`:

| File | What |
|---|---|
| `<name>.jpg` | The photo (kept for re-running OCR; the eval itself doesn't read it). |
| `<name>.ocr.json` | The cached `OcrResult`, so the eval runs without a device. |
| `<name>.expected.json` | The correct values. |

`<name>.expected.json` (any field may be left out or `null` to skip scoring
it; category ids are `medical`, `dental`, `vision`, `pharmacy`, `otc`,
`mental_health`, `other`):

```json
{
  "serviceDate": "2026-11-03",
  "provider": "CVS Pharmacy",
  "description": "Atorvastatin 20mg tablets",
  "amountCents": 1250,
  "categoryId": "pharmacy"
}
```

`<name>.ocr.json` is written by `encodeOcrResult` in `lib/ai/ocr_json.dart`
(boxes in image pixels, lines top to bottom):

```json
{
  "imageWidth": 1000,
  "imageHeight": 1400,
  "lines": [
    {"text": "CVS pharmacy", "left": 40, "top": 20, "width": 300, "height": 50, "confidence": 0.95}
  ]
}
```

To get it, run the app's OCR engine (#39 on Android, #40 on Windows) on the
photo and save `encodeOcrResult(result)`, for example from a debug dump.

## Running

`lib/ai` uses Flutter (Riverpod), so the runner is started with `flutter test`
rather than `dart run`. From `app/`:

```
flutter test tool/eval/run_eval.dart
flutter test tool/eval/run_eval.dart --dart-define=EVAL_CASES=test/ai/fixtures
flutter test tool/eval/run_eval.dart --dart-define=EVAL_SUGGESTER=heuristic
```

| Option | Default | |
|---|---|---|
| `EVAL_SUGGESTER` | `heuristic` | Comma-separated: `heuristic`, `llm`, `merged`. |
| `EVAL_MODEL` | | GGUF file; needed for `llm` and `merged`. |
| `EVAL_CASES` | `eval_data/receipts` | Folder of cases. |
| `EVAL_RESULTS` | `eval_data/results` | Where the summary JSON goes. |

Options can also be set as environment variables of the same name.

It prints per-field accuracy, latency per receipt (mean, p90, max), errors,
and each case's misses, and writes the full summary (with each case's
latency) to `eval_data/results/<timestamp>.json`, one file per suggester.

### With the local LLM (Windows)

The model runs on the CPU through llama.cpp (llamadart), in-process, on
Windows only (not Linux or macOS hosts). Download a GGUF from the catalog in
`lib/ai/llm/llm_models.dart` (or let the app download it) and point
`EVAL_MODEL` at it. In PowerShell, from `app/`:

```
flutter test tool/eval/run_eval.dart `
  --dart-define=EVAL_SUGGESTER=heuristic,llm,merged `
  --dart-define=EVAL_MODEL=C:\models\qwen2.5-1.5b-instruct-q4_k_m.gguf `
  --dart-define=EVAL_CASES=test/ai/fixtures
```

* `llm` is the model alone; `merged` is what the app shows: the parser's
  result merged with the model's, field by field by confidence (the parser
  stands when the model fails). They share one model run per receipt, and
  `merged` reports the model's latency.
* The model is loaded once before the cases (the load time is printed), so
  latencies are per receipt with a warm model.
* The app gives up on the model after `SuggestionService.llmTimeout` (30 s
  on Windows, 45 s on Android); compare it with the p90.
* Under `flutter test`, llama.cpp's CPU module isn't next to the test
  executable, so `tool/eval/llama_cpp_host.dart` copies the build hook's DLLs
  into `.dart_tool/lib` first (or set `LLAMADART_NATIVE_LIB_DIR`).

A single-receipt check with a real model:

```
$env:LLM_MODEL = 'C:\models\qwen2.5-1.5b-instruct-q4_k_m.gguf'
flutter test test/ai/llm/llamadart_smoke_test.dart
```

### On-device benchmark (Android)

`lib/ai/llm/llm_debug_main.dart` is a debug app that loads a model and
times the receipt prompt on three synthetic receipts, printing each latency
(on screen and in the log, prefixed `LLM`). Copy the model into the app's
external files folder, which the app can read without permissions, then run
it in release mode (debug mode is much slower):

```
adb push qwen2.5-1.5b-instruct-q4_k_m.gguf /sdcard/Android/data/com.jxmoore.rxstash/files/
flutter run --release -t lib/ai/llm/llm_debug_main.dart
```

(Install the app once first so that folder exists.) It also finds a model
the app's model manager downloaded, takes `--dart-define=LLM_MODEL=<path>`,
and `--dart-define=LLM_ROUNDS=<n>` (default 2). On Windows:
`flutter run --release -d windows -t lib/ai/llm/llm_debug_main.dart --dart-define=LLM_MODEL=C:\models\model.gguf`.

## Scoring

| Field | Correct when |
|---|---|
| `serviceDate` | Same calendar day. |
| `amountCents` | Exactly equal. |
| `provider` | Equal ignoring case, or either contains the other. |
| `categoryId` | Exactly equal. |
| `description` | At least half of the expected words (minus "and", "the"...) appear. |

## Model choice (#45), 2026-12-17

Scored on 20 synthetic receipts: the 6 in `test/ai/fixtures/` plus the 14 in
`tool/eval/cases/` (copy both into one folder and point `EVAL_CASES` at it).
Windows times are on a 20-thread desktop CPU with 8 threads, Q4_K_M
weights, greedy decoding.

On their own, every model was worse than the rule-based parser at amounts
(they picked total charges instead of what the patient paid) and categories
(they leaned towards "pharmacy"). So `LlmSuggester.llmTrust` (0.5) scales
the model's confidences below the parser's. The model now fills fields the
parser left empty or only guessed, and its clean-ups win only there.

| Suggester | Date | Provider | Description | Amount | Category | Windows mean / p90 |
|---|---|---|---|---|---|---|
| Rules only | 95% | 85% | 80% | 90% | 95% | 2 ms |
| + Qwen2.5 1.5B Instruct | **100%** | **90%** | **95%** | **90%** | **100%** | 3.4 s / 4.0 s |
| + Qwen3 1.7B | 100% | 90% | 95% | 90% | 100% | 3.5 s / 3.9 s |
| + Llama 3.2 1B Instruct | 90% | 90% | 95% | 90% | 100% | 2.2 s / 2.7 s |
| + Gemma 3 1B | 90% | 90% | 90% | 90% | 95% | 2.6 s / 3.1 s |

The default is **Qwen2.5 1.5B Instruct**: the most accurate (tied with
Qwen3, which is slower and larger), Apache 2.0. Llama 3.2 1B is the
faster alternative. Neither meets the original 2 s Windows target. That is
acceptable because the form fills from the parser at once and the model
refines in the background. More threads (12, 16) were slower than 8.

20 synthetic receipts written for this purpose are a small sample: rerun
with real receipts in `eval_data/receipts` before changing the defaults.
`EVAL_THREADS` overrides the thread count.

On a Pixel 9 (8 cores, 4 threads by default), with `llm_debug_main.dart`
on the 3 fixture receipts, 2 rounds each:

| Model | Load | Mean | p90 / first run |
|---|---|---|---|
| Qwen2.5 1.5B Instruct | 4.0 s | 5.2 s | 6.9 s |
| Llama 3.2 1B Instruct | 3.3 s | 3.2 s | 4.4 s |

Both are well inside the 45 s phone timeout and the 12 s slow-run limit.
Llama 3.2 missed the amount on 2 of the 3 receipts, so Qwen2.5 stays the
default on the phone too. The native libraries loaded from the release
APK without `useLegacyPackaging`.
