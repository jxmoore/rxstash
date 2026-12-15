# RxStash — Build Plan

**RxStash** is a personal app for capturing, organizing, and tracking
HSA-eligible receipts on phone and desktop, with OneDrive as the shared store.
You stash receipts now and reimburse yourself from the HSA later.

## Decisions (2026-12-15)

| Topic | Decision |
|---|---|
| Name | **RxStash**. Android package ID `com.jxmoore.rxstash`; GitHub repo `jxmoore/rxstash` |
| Phone | **Android only**, sideloaded as an APK (no Play Store) |
| Desktop | **Windows only** |
| OneDrive | **Personal** Microsoft account |
| AI / processing | **Entirely on-device.** No receipt data goes to any AI service; OneDrive is the only network destination |
| Patient / family field | **Not now** (the schema can add it later without breaking anything) |

---

## 1. Goals

| Must have (v1) | Nice to have (v1.x) | Later |
|---|---|---|
| Take a photo or import an image or PDF of a receipt | AI-suggested metadata from the image | Login and multi-user (Supabase) |
| Enter metadata: date, provider, what it was, amount, category | Edge detection and auto-crop when scanning | Sharing with a spouse or partner |
| List, search, and filter past receipts | Running "unreimbursed balance" dashboard | Reminders ("10 unpaid receipts older than 1 yr") |
| Edit metadata, notes, and tags | Bulk export (ZIP + CSV) for a tax year | |
| Mark paid / reimbursed, with date and amount | Multiple images per receipt (EOB + receipt) | |
| Capture quality check (blur and darkness warning) | Reimbursement batches with a PDF packet to submit | |
| | Duplicate detection | |
| | Share-to-app import (Android) and a watched folder (Windows) | |
| Download / share the original image | | |
| Same data on phone and desktop (OneDrive) | | |
| Works offline, syncs when back online | | |

---

## 2. Technology choice

### Recommendation: **Flutter (Dart)**

One codebase builds native apps for **Android and Windows**, our two targets
(iOS and macOS stay possible later if ever needed). Reasons it fits:

- **Reactive UI**: declarative widgets plus Riverpod state management; the UI
  updates automatically as data changes (for example, when a sync pulls in a
  receipt added on the phone).
- **Looks good everywhere**: Material 3 with adaptive layouts (bottom nav on
  phone, navigation rail plus a list/detail split view on desktop). Consistent
  theming and dark mode come built in.
- **Camera and scanning**: mature plugins (`camera`, `image_picker`, and the
  ML Kit document scanner on Android for edge detection and auto-crop).
- **Local database**: `drift` (typed SQLite) runs on all targets and supports
  reactive queries, so lists update by themselves.
- **On-device ML**: ML Kit OCR on Android, the built-in Windows OCR engine on
  desktop, and llama.cpp bindings for a small local LLM, so all AI stays local.

### Alternatives considered

| Option | Pros | Cons |
|---|---|---|
| **PWA (React + Vite + MSAL.js)** | Fastest to build, one deploy, OneDrive auth is easiest (MSAL.js) | Camera and scanning UX weaker; local AI limited to WebGPU; feels less native |
| **React Native / Expo** | Great on mobile | Desktop (Windows) support is second-class |
| **Tauri 2 + web UI** | Small binaries, web skills | Mobile support is young; OAuth in webviews is fiddly |
| **.NET MAUI** | Good OneDrive/MSAL story | Less polished UI; slower iteration |

> If you'd rather get something usable in a weekend and accept a less native
> feel, the PWA route is the fallback. The architecture below applies to both.

---

## 3. Architecture

```
┌──────────────────────────── Flutter app (all platforms) ────────────────────────────┐
│                                                                                     │
│  UI (screens, widgets)  ──►  State (Riverpod providers)                             │
│                                   │                                                 │
│                                   ▼                                                 │
│                        ReceiptRepository (interface)                                │
│                         │                    │                                      │
│              LocalStore (drift/SQLite   SyncEngine ──► RemoteStore (interface)      │
│              + image cache on disk)          │           ├── OneDriveRemoteStore    │
│                                              │           └── SupabaseRemoteStore    │
│                                              │                (future)              │
│                        SuggestionService (interface, all on-device)                 │
│                           ├── OcrEngine: ML Kit (Android) / Windows.Media.Ocr       │
│                           ├── HeuristicParser (regex + known providers)             │
│                           └── LocalLlmParser (llama.cpp, small text model)          │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

Key principles:

1. **Local-first.** The UI only talks to the local SQLite database. Saving is
   instant and works offline. A background `SyncEngine` pushes and pulls
   changes to and from the remote.
2. **Backend behind an interface.** `RemoteStore` hides OneDrive, so moving to
   Supabase later means adding one implementation, not rewriting the app.
3. **AI behind an interface, and always local.** `SuggestionService` runs OCR
   and then the heuristic or local-LLM parser. Nothing leaves the device except
   the OneDrive sync.

---

## 4. Data model

```jsonc
// receipt.json (one per receipt, stored in OneDrive)
{
  "id": "01JF3K…",                 // ULID: sortable, generated on device
  "schemaVersion": 1,
  "serviceDate": "2026-11-03",      // when the care or purchase happened
  "provider": "Walgreens",          // where
  "description": "Amoxicillin 500mg", // what
  "category": "pharmacy",           // medical | dental | vision | pharmacy | otc | mental_health | other
  "amountCents": 2347,              // patient responsibility, in cents (no float rounding)
  "currency": "USD",
  "paymentMethod": "personal_card", // hsa_card | personal_card | cash | …
  "status": "unreimbursed",         // unreimbursed | submitted | reimbursed | paid_with_hsa
  "reimbursedDate": null,
  "reimbursedAmountCents": null,
  "reimbursementBatchId": null,     // set when included in a reimbursement batch
  "tags": ["prescription", "2026"],
  "notes": "",
  "attachments": [
    { "file": "img_1.jpg", "kind": "receipt", "mime": "image/jpeg", "phash": "c3a1e0f09b7d4421" },
    { "file": "eob.pdf", "kind": "eob", "mime": "application/pdf" }
  ],
  "ai": { "suggestedBy": "ocr+qwen2.5-1.5b", "acceptedFields": ["provider", "amount"] },
  "createdAt": "2026-11-03T18:22:10Z",
  "updatedAt": "2026-11-05T09:01:44Z",
  "updatedByDevice": "pixel-9",
  "deleted": false                  // soft delete (tombstone) so deletes sync
}
```

`phash` is a 64-bit perceptual hash of the image, used for duplicate detection.

```jsonc
// batches/<id>.json (one per reimbursement batch)
{
  "id": "01JG7Q…",
  "createdAt": "2026-12-20T15:00:00Z",
  "submittedDate": "2026-12-20",
  "reference": "HSA claim #A-12345",   // optional, from your HSA provider
  "receiptIds": ["01JF3K…", "01JF3M…"],
  "totalCents": 81240,
  "status": "submitted",               // draft | submitted | reimbursed
  "packet": "rxstash-batch-2026-12-20.pdf"
}
```

The local SQLite database mirrors this, plus sync bookkeeping (`etag`,
`dirty`, `lastSyncedAt`) and a full-text index on provider, description,
notes, and tags.

---

## 5. OneDrive storage and sync

### Auth (no app login, but OneDrive needs Microsoft sign-in)

- Register an app in **Microsoft Entra (Azure portal) → App registrations**
  (free). Supported accounts: *Personal Microsoft accounts only*
  (authority `https://login.microsoftonline.com/consumers`).
- Public client (no secret). Redirect URIs:
  - Android: `msauth://com.jxmoore.rxstash/<signature-hash>` (the hash comes from the
    keystore we sign the sideloaded APK with, so keep that keystore safe)
  - Desktop: `http://localhost` (loopback, any port)
- Scopes: **`Files.ReadWrite.AppFolder`** plus `offline_access`. The app can
  only see its own folder, not the rest of your OneDrive.
- Libraries: `msal_auth` on Android; on Windows, an OAuth2 PKCE
  loopback flow (`oauth2` package plus a local listener). Tokens are kept in
  secure storage (`flutter_secure_storage`), with silent refresh.

This is a one-time "Connect OneDrive" in Settings, not a login screen.

### Folder layout (inside `OneDrive/Apps/RxStash/`)

```
receipts/
  2026/
    01JF3K…/
      receipt.json
      img_1.jpg
      eob.pdf
    01JF3M…/
      …
batches/
  01JG7Q….json
  01JG7Q….pdf     (the generated submission packet)
settings/
  tags.json, categories.json
exports/
  hsa-2026.zip   (generated on demand)
```

Why one folder per receipt rather than one big database file:

- Two devices editing different receipts never conflict.
- Files are human-readable and browsable in OneDrive even without the app.
  That serves as your backup and audit trail, and protects against lock-in.

### Sync algorithm

1. **Push**: for each local row with `dirty = true`, upload its attachments
   first, then `receipt.json`, with `If-Match: <etag>` for optimistic
   concurrency. A 412 Precondition Failed means a conflict.
2. **Pull**: Microsoft Graph **delta query** on the app folder returns only
   what changed since the last sync token. Download changed `receipt.json`
   files and upsert them locally. Images download lazily, using Graph
   thumbnails for list views.
3. **Conflicts**: merge per field using `updatedAt`, and keep both note texts
   if they diverge. With one user this will be rare.
4. **Triggers**: on app start and resume, after a local save (debounced), on
   pull-to-refresh, and periodically in the foreground.
5. **Large files**: Graph upload sessions for anything over 4 MB.
   Images are compressed on capture (around 2000 px on the long edge, JPEG
   quality 85), keeping the original only if you choose to.

---

## 6. AI metadata suggestions (all on-device)

No receipt image or text is ever sent to an AI service. The pipeline has three
steps, each useful on its own:

```
image ──► OCR (text + line boxes) ──► HeuristicParser ──► suggestions
                                  └─► LocalLlmParser ───┘   (merged, with confidence)
```

| Step | Android | Windows | Notes |
|---|---|---|---|
| **1. OCR** | Google ML Kit text recognition, **bundled model** variant (runs offline and never calls Google services) | **Windows.Media.Ocr**, built into Windows 10/11 and called through a small C++/WinRT platform channel | Free, fast (under 1 s), good on printed receipts |
| **2. Heuristics** | Shared Dart code | Shared Dart code | Regexes for dates, `TOTAL`/`AMOUNT DUE`/`PATIENT RESPONSIBILITY`, and a list of known pharmacies, providers, and keywords → category |
| **3. Local LLM** (optional toggle) | llama.cpp via Dart FFI (for example `llama_cpp_dart`) running a small instruct model on the OCR text | Same | The model turns messy OCR text into structured JSON |

Local LLM details:
- **Model:** start with **Qwen2.5-1.5B-Instruct** (Q4_K_M, about 1 GB) and
  compare it with Gemma 3 1B and Llama 3.2 1B on our receipt test set. A text
  model on OCR output is far lighter than a vision model and works well for
  receipts.
- **Structured output:** llama.cpp grammar (GBNF / JSON schema) constraints
  force valid JSON with our fields.
- **Delivery:** the model is **not bundled** in the APK or installer. Turning
  AI on in Settings downloads it once to app storage, with a size warning and a
  checksum check. This is the only non-OneDrive download, and it fetches
  weights only; no data is uploaded.
- **Performance target:** under about 5 s on a modern Android phone and under
  about 2 s on a Windows PC (CPU). If the phone is too slow, Android falls
  back to heuristics only.
- **Later (optional):** a small vision model (for example Qwen2.5-VL-3B) on
  Windows only, for receipts where OCR struggles, such as handwriting or
  crumpled paper.

UX: after capture, the form pre-fills with suggestions shown in a subtle
"suggested" style. You confirm or edit, and nothing saves without your review.

---

## 7. Screens and UX

**Phone (bottom nav)** and **desktop (nav rail + list/detail split)**:

1. **Home / Dashboard**: unreimbursed total (the "HSA shoebox" balance), count
   by status, recent receipts, and a large **+ Capture** button (FAB).
2. **Capture**: camera with document-edge detection → crop → quality check →
   "add another page?" → metadata form (AI suggestions if enabled) →
   duplicate warning if it matches an existing receipt. On desktop, drag and
   drop a file, pick one, or let the watched folder pick it up. On Android,
   share a file or image into RxStash from any app.
3. **Receipts list**: search bar, filter chips (year, status, category,
   tag), sort, thumbnails. Swipe to mark reimbursed (mobile);
   multi-select plus bulk actions (desktop).
4. **Receipt detail**: zoomable image(s), editable fields, tags, notes, a
   status timeline, and **Download / Share / Open original**.
5. **Reimburse**: build a batch of unreimbursed receipts, either picked by hand
   or auto-picked to reach a target amount, and generate the PDF packet to
   upload to your HSA provider. Then mark the batch submitted, and later
   reimbursed.
6. **Export**: choose a year or filter → ZIP of images plus CSV summary, or
   PDF bundle. Useful for tax time or an HSA audit.
7. **Settings**: OneDrive connection, sync status, local AI (on/off, model
   download and size, heuristics-only mode), manage tags and categories, theme.

### Feature details

**Reimbursement batches**
- Picking by target amount: choose unreimbursed receipts whose total is as
  close as possible to the target without going over, preferring the oldest
  first. You can adjust the selection by hand before confirming.
- The packet is one PDF: a cover summary (date, receipt count, total, a line
  per receipt) followed by every attachment, one page each.
- Status flow: batch *draft* → *submitted* (all receipts become `submitted`,
  with an optional reference) → *reimbursed* (all receipts become
  `reimbursed`, with the reimbursed date and amount). Removing a receipt from
  a draft batch is allowed; a submitted batch is locked except for its status.

**Duplicate detection**
- Checked when saving a new receipt, and available as a "find duplicates"
  scan.
- Signals: same service date and amount, a similar provider name (fuzzy
  match), or near-identical images (perceptual-hash Hamming distance ≤ 6).
- Shows a warning with a side-by-side comparison. You choose to save anyway,
  merge as an extra attachment, or discard. It never blocks silently.

**Share-to-app and watched-folder import**
- Android: RxStash registers as a share target for images and PDFs (single
  or multiple). Shared files open the capture flow with the files attached.
- Windows: an optional watched folder in Settings (for example a scanner's
  output folder). New image or PDF files show up in an "Inbox" to review and
  turn into receipts. The original files are never deleted automatically.

**Capture quality check**
- Runs on-device after crop: a blur score (variance of the Laplacian on a
  downscaled grayscale copy) and a brightness and contrast check.
- Below the threshold, it shows "This looks blurry or dark: retake?" with
  Retake or Keep anyway. Thresholds are tuned on the eval receipts and never
  block saving.

Design: Material 3, a calm teal/green "health finance" seed color, light and
dark themes, large touch targets, amounts in tabular figures.

---

## 8. Project structure

```
rxstash/                       # repo (local folder may still be hsa_helper)
  app/                         # Flutter project (package com.jxmoore.rxstash)
    lib/
      main.dart
      app/                     # router (go_router), theme, adaptive scaffold
      features/
        capture/
        receipts/              # list, detail, edit
        dashboard/
        reimburse/             # batches + packet PDF
        inbox/                 # share target + watched-folder imports
        export/
        settings/
      data/
        local/                 # drift database, DAOs, image cache
        remote/                # RemoteStore interface, onedrive/, (supabase/)
        sync/                  # SyncEngine
        auth/                  # MSAL / OAuth wrappers
      ai/                      # SuggestionService, OCR engines, heuristic + local LLM parsers
      domain/                  # Receipt model (freezed), enums, validation
    windows/runner/            # C++/WinRT platform channel for Windows.Media.Ocr
    test/
    integration_test/
  docs/
    PLAN.md
  .github/workflows/ci.yml     # analyze + test + build Windows exe + Android APK
```

Key packages: `flutter_riverpod`, `go_router`, `drift`, `freezed` +
`json_serializable`, `camera` / `image_picker`, a document-scanner plugin,
`msal_auth`, `oauth2`, `http`/`dio`, `flutter_secure_storage`, `share_plus`,
`file_picker`, `archive`, `pdf`, `google_mlkit_text_recognition`,
`google_mlkit_document_scanner`, `llama_cpp_dart` (or equivalent FFI binding),
`receive_sharing_intent` (Android share target), `watcher` (Windows folder),
`image` (blur check and perceptual hash).

---

## 9. Milestones

OneDrive sync is deliberately **second to last**. Everything before it is
built and used on one device at a time, so the app is useful early without
any Microsoft setup. To keep sync from becoming a rewrite later, the earlier
milestones already:

- store sync bookkeeping in the local database from day one (`updatedAt`,
  `dirty`, soft-delete tombstones; see #9), and
- keep every entity (receipts, tags, categories, batches) in the same JSON
  shape the OneDrive layout uses.

Until M4, the ZIP + CSV export (M2) is your backup.

### M0: Setup (½ day)
- Install the Flutter SDK, Android Studio (SDK + emulator), and Visual Studio
  2022 with the "Desktop development with C++" workload (needed for Windows
  builds).
- Create the Android release keystore (used for sideloading, and later for
  the MSAL redirect hash).
- `flutter create`, lints, folder structure, CI (analyze + unit tests).

### M1: Local-only MVP (2–4 days)
- Receipt model, drift DB (with sync bookkeeping columns), image storage in
  the app documents folder.
- Capture/import → form → save. List with search and filters. Detail and edit.
- Mark reimbursed. Download/share an image.
- Capture quality check (blur and darkness warning with Retake).
- Adaptive layout working on Windows and the Android phone.
- **Exit check:** usable daily on a single device.

### M2: Organizing and export (4–6 days)
- Tags manager, categories (stored locally; they sync in M4).
- Dashboard totals; bulk actions on desktop.
- Year export (ZIP + CSV, optional PDF). This is also the backup until M4.
- Multi-page and PDF attachments.
- Reimbursement batches: selection (including by target amount), PDF
  packet, and the batch status flow.
- Duplicate detection (fields plus perceptual hash) with a comparison UI.
- Android share target and Windows watched-folder Inbox.

### M3: Local AI suggestions (3–5 days)
- `SuggestionService` interface; ML Kit OCR on Android; Windows.Media.Ocr
  platform channel.
- Heuristic parser (dates, totals, providers, categories).
- llama.cpp integration, one-time model download, JSON-grammar prompt.
- Suggestion UX (pre-fill, accept/reject) and Settings toggles.
- Small eval set: about 20 of your real receipts with expected fields, kept
  locally and out of git, to measure accuracy and pick the model.

### M4: OneDrive sync (4–6 days)
- Register the Entra app (personal accounts) for OneDrive.
- Auth flow on each platform, token storage, "Connect OneDrive" in Settings.
- `OneDriveRemoteStore`: upload/download JSON and attachments, delta query,
  etags, for receipts, `batches/` and `settings/`.
- `SyncEngine`: dirty tracking, push and pull, conflict merge, tombstones,
  sync status UI.
- **First-connect seeding:** each device uploads what it has locally; the
  merge rules dedupe by ID. If you used both devices separately before M4,
  the duplicate detection from M2 catches the same receipt captured twice.
- **Exit check:** a receipt captured on the phone shows up on the desktop
  within seconds of a refresh, and edits round-trip both ways, including
  offline edits.

### M5: Polish and distribution (1–3 days)
- App icon, splash, empty states, error handling, accessibility.
- **Windows:** MSIX installer (or a plain zip).
- **Android:** a signed release APK, sideloaded (allow "install unknown apps"
  for your file manager, or use `adb install`). Updates install over the
  previous version as long as the same keystore signs them.

### Future: Supabase
- Add `SupabaseRemoteStore` (Postgres table for receipts, Storage bucket for
  images, row-level security per user) and Supabase Auth.
- Migration tool: read all OneDrive receipt folders and write them to
  Supabase. The per-receipt JSON format makes this straightforward.

---

## 10. Testing

- **Unit:** model serialization, heuristic parsers, conflict merge, sync state
  machine (with a fake `RemoteStore`), batch target selection, duplicate
  matching, and the blur score.
- **Widget:** form validation, list filtering.
- **Integration:** end-to-end capture → save → sync against a test OneDrive
  folder.
- **Manual matrix:** Windows + Android phone, offline/online transitions.

---

## 11. Risks and mitigations

| Risk | Mitigation |
|---|---|
| OneDrive auth differs per platform (especially Windows desktop) | Isolate it in `auth/`; build and verify it first within M4 |
| Sync added late forces a data-model rewrite | Sync bookkeeping columns, ULIDs, tombstones and the OneDrive JSON shape are used from M1; sync tests use a fake `RemoteStore` |
| Sync bugs causing data loss | Soft deletes, never overwrite without an etag, and OneDrive's own version history as a backstop |
| Local LLM too slow or memory-hungry on the phone | Text model on OCR output (not a vision model), 1–1.5B params, Q4; heuristics-only fallback; the LLM stays optional |
| Losing the Android signing keystore | Back it up outside the repo; losing it breaks updates and the MSAL redirect |
| Large images bloating storage | Compress on capture; thumbnails for lists |

---

## 12. Open questions

None blocking. Decided items are in the table at the top. To revisit later:
family members / patient field, and Supabase timing.
