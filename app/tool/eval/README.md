# Receipt suggestion eval (#42)

Measures how well a suggester (the heuristic parser today, the local LLM
from #45 later) fills in receipt fields from OCR text.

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
| `EVAL_SUGGESTER` | `heuristic` | Which suggester to run. |
| `EVAL_CASES` | `eval_data/receipts` | Folder of cases. |
| `EVAL_RESULTS` | `eval_data/results` | Where the summary JSON goes. |

Options can also be set as environment variables of the same name.

It prints per-field accuracy and each case's misses, and writes the full
summary to `eval_data/results/<timestamp>.json`.

## Scoring

| Field | Correct when |
|---|---|
| `serviceDate` | Same calendar day. |
| `amountCents` | Exactly equal. |
| `provider` | Equal ignoring case, or either contains the other. |
| `categoryId` | Exactly equal. |
| `description` | At least half of the expected words (minus "and", "the"...) appear. |
