# Image Text Recognition (OCR) — Design

Status: approved 2026-12-23

## 1. Intent

Screenshots in the history all read "Image" and cannot be found by search.
Clipwise should read the text inside copied images so the user can:

1. find a screenshot by typing words that appear in it, and
2. copy that text out.

The user's stated concern is that OCR must not make the Mac lag. That ranks above
recognition speed and above any extra OCR feature.

### Goals

- Copying and pasting feel exactly as they do today.
- Vietnamese and English are both recognised, with Vietnamese diacritics.
- Everything stays on the machine, using Apple's Vision framework only.
- Text read from an image gets the same secret protection as copied text.

### Non-goals

- Selecting text on top of the image (Live Text style).
- Recognising text in image *files* copied from Finder, or in PDFs.
- Translation, summarising, QR codes, tables.
- A language picker.
- Fixing search over the full body of *text* items. Related, but a separate change.

### Anti-goals

It has failed, even if it works, if the main app holds OCR memory permanently, if a
capture waits for OCR, if a secret the user redacted stays searchable, or if OCR causes
a screenshot to be deleted.

## 2. Measurements

Throwaway benchmark, M1 Pro / 32 GB, on battery, synthetic images of Vietnamese and
English text, `.accurate`, languages `vi-VT` + `en-US`.

| What | Result |
|---|---|
| 1200×800 image, warm | 0.2–0.5 s wall, ~0.2 s CPU |
| 2880×1800 image, warm | 0.3–0.6 s wall, 0.4–0.5 s CPU |
| First image in a fresh process, model already prepared | 0.3–0.6 s wall |
| **First ever run under a new executable name** | **66–72 s wall**, 7–9 s CPU in-process, plus system `ANECompilerService` near one full core when sampled |
| Memory kept after OCR | 100–115 MB, not released after 5 s idle (baseline 4 MB) |
| `utility` priority | 0.2–0.3 s, no penalty |
| `background` priority | 1.2–7.8 s |
| `.fast` level | No faster, and it garbles Vietnamese |

What decided whether the slow first run came back:

- same binary at another path: fast
- **same name, changed code: fast**
- new name, new signing identifier: slow, even when pinned to the CPU

So the prepared model appears to be cached per executable name or signing identifier
(they changed together in these tests), not per build. **The helper's product name and
bundle identifier must never change between releases.** An app update should then not
repeat the slow run. A macOS update might; that is untested.

Not measured: battery drain, real screenshots, Intel Macs, low-memory Macs.

## 3. Approaches

**A. Inside the app.** Least code, but the menu bar app keeps ~100 MB from the first
image until it quits, and a Vision crash takes the clipboard manager down.

**B. A short-lived helper executable (chosen).** The app starts `ClipwiseOCR` for one
image, sends the bytes on stdin, reads the text on stdout, and the helper exits. All
memory is returned every time and a crash loses one result. Loading in a fresh process
costs roughly 0.1–0.3 s extra, which nobody waits for. `PasteService` already uses
`Process` for `osascript`, so the pattern is familiar here.

**C. An XPC service.** Same isolation as B, but adds a protocol, connection handling
and an idle-exit policy, and only pays off if images arrive in rapid bursts.

B was proposed as "a separate process that shuts down to return memory" and the user
asked for the design on that basis. Choosing B over C is the author's call.

## 4. What the user sees

Searching `invoice`, where a screenshot contains that word:

```
┌──────────────────────────────────────┐
│ 🔍 invoice                        ⚙︎ │
├──────────────────────────────────────┤
│ [doc]    invoice-template.md         │
│          Finder                      │
│ [thumb]  Image                       │
│          "…invoice #1042 total 42.5…"│
└──────────────────────────────────────┘
```

- The snippet replaces the app name only while a search matches through image text.
  With no search, rows look as they do today.
- Right-clicking an image with recognised text offers **Copy Text from Image**. Like
  the existing "Copy", it does not create a history entry.
- Settings → General → Behavior gains **Recognize text in images**, on by default.
  Caption: "Runs on this Mac. The first image can take a minute or more."
- No spinner, badge or notification. An image without text simply has no menu entry.

## 5. Behaviour

### When recognition runs

- Applies to items whose `primaryType` is `.image`.
- The capture is saved and shown first; recognition is queued afterwards.
- One helper at a time, at `utility` priority. Newest capture first.
- At launch, existing images with no result are queued, newest first, behind any new
  capture. The scan must not load image data for the whole history into memory; how is
  left to the builder.
- Paused while the setting is off or Low Power Mode is on. The queue resumes when both
  clear. A helper already running is allowed to finish.
- Turning the setting off keeps text already recognised. Clearing it would also remove
  the secret masking that depends on it.

### Results

`ClipboardItem` gains `recognizedText: String?`: `nil` means not done yet, `""` means
done with no text found. Stored text is capped at 20,000 characters.

An optional attribute is a lightweight migration, but `SchemaMigrationTests` must first
gain the current schema (with `sensitivityOverride`) as a second legacy version and
prove that a store written with it survives. If it does not, users lose their history.

### Stale results

Recognition starts from a snapshot of `contentHash`. The result is written only if the
item still exists and the hash is unchanged.

**Overwriting an image in the editor sets `recognizedText` to `nil` in the same save,
then queues the item again.** Without this, pixelating a password would leave it
searchable. Saving as a copy creates an item with `nil`, which is queued normally.

**An image edited while masked stays masked until its new text has been read**, as an
overwrite or a copy, because it may still show the key. `maskedUntilRead: Bool?` records
this in the same save; only a successful read clears it, so the image stays masked if
recognition is off, halted or fails. It does not make the image expire, and "Mark as Not
Sensitive" still lifts it. A "Mark as Sensitive" set by hand carries over to a copy.

An image just saved from the editor is recognised even in Low Power Mode, so it does not
stay masked, or unmasked, longer than it has to.

### Failure

- An image Vision cannot decode is stored as `""`, so it is not tried again.
- A crash, non-zero exit, malformed output or timeout leaves `nil` and is not retried
  for that image until the next app launch. Logs never include recognised content.
- The time limit is 15 minutes. The first run takes over a minute on a fast Mac and took
  over 5 on one at a load of 200, where later images also took ten times the usual. (This
  was 300 s for the first run and 30 s after it, which such a Mac exceeded.)
- The helper stops reading a gigantic image after 30 s of CPU time and returns what it has.
- **The whole queue stops until the next launch after one timeout, or after three
  failures in a row.** Otherwise a broken helper would burn CPU on up to 1,000 images.
- Quitting the app terminates a running helper.

## 6. Search

Title matching does not change. Image-text matches are added around it:

| Mode | Order of results |
|---|---|
| Exact, regex | title matches, then image-text matches |
| Fuzzy | fuzzy title matches, then *exact* image-text matches |
| Mixed (default) | exact title matches, then exact image-text matches, then fuzzy title matches if there was no exact title match |

- Title matches come first because Return pastes the first row.
- An item matching both ways appears once, as a title match. Image-text matches are in
  history order.
- Image text is never matched fuzzily: fuzzy only needs the letters in order, so a page
  of text would match nearly anything.
- Exact matching on image text ignores case, line breaks and Vietnamese diacritics, so
  `lich su` finds `Lịch sử`. Foundation does not fold `đ` to `d` (verified), so that
  pair needs explicit handling.
- Regex runs on image text one line at a time, using at most 200 characters of each
  line, the same bound titles have. `SearchEngine` runs on the main thread at every
  keystroke, and a backtracking pattern over a whole page could freeze the panel.

## 7. Secrets

- An image counts as sensitive when its recognised text contains a PEM private key, or
  a token of 20+ characters starting with an entry in `secretPrefixes`. Tokens are split
  on whitespace and on `=`, `:`, `,`, `;`, quotes, backticks and brackets, so
  `OPENAI_API_KEY=sk-…` and `"ghp_…"` are caught.
- The general "3+ character classes" rule is **not** applied to image text. It was
  written for a single copied token and would flag most screenshots of code.
- This feeds `isSensitive`, so the image is masked and excluded from search.
  `toggleSensitivityOverride` must compare against this combined heuristic, not
  `looksLikePassword` alone, or unmarking an image would not stick.
- **Image text never triggers deletion.** Secret expiry (off by default) keeps today's
  rule: the manual mark, otherwise `looksLikePassword`. If it followed image text, the
  launch scan would delete old screenshots within a minute of reading them, before the
  user had seen them flagged. An image marked sensitive by hand still expires.
  `purgeExpiredSecrets` therefore needs its own property instead of `isSensitive`, and
  the "Password Detection" section of `CLAUDE.md` must be updated to say so.
- Until recognition finishes, such a screenshot is visible, as it is today.
- An ordinary password visible in a screenshot is not detected.

## 8. Parts

| Part | Responsibility |
|---|---|
| `ClipwiseOCR` (new `tool` target in `project.yml`, embedded in the app bundle and signed) | stdin image → stdout JSON → exit. Vision lives only here. |
| `TextRecognitionService` (new, `@MainActor`) | Queue, pause rules, helper lifetime, timeout, writing results. The process launch sits behind a protocol so tests can fake it. Pipe I/O stays off the main thread. |
| `ClipboardItem` | `recognizedText`, combined secret heuristic |
| `ItemEditService` | Reset on image overwrite |
| `SearchEngine`, `AppState` | Matching rules, snippet for each match, wiring |
| `ClipboardRowView`, `ClipboardListView`, `GeneralSettingsView` | Snippet, menu entry, toggle |

When a result arrives while the panel is open, the current selection must not jump.
`applySearch` resets `selectedIndex` to 0, so it cannot simply be called.

`make release` and `make dmg` must produce an app containing a correctly signed helper.

## 9. Testing

Unit tests, with a fake helper:

- migration from the `sensitivityOverride` schema
- one at a time, newest first, pause and resume, no retry within a launch
- result dropped when the item was deleted or its hash changed
- image overwrite clears the text and queues the item again
- queue stops after one timeout or three failures in a row; undecodable image stored `""`
- result order in each search mode, `lich su` → `Lịch sử`, `don hang` → `đơn hàng`
- secret rules: bare, quoted and `NAME=` keys flagged, screenshot of code not flagged,
  a sensitive image excluded from search, override sticks
- secret expiry leaves an image flagged only by its text, and still removes one marked
  by hand

One integration test runs the real helper on a drawn image. It may take over a minute
the first time on a machine, so its timeout must allow for that.

By hand: copy a real screenshot and confirm copy, paste and typing stay smooth during
the very first run, then that no `ClipwiseOCR` process remains and the app's memory is
back near its starting point.

## 10. Left to the builder

JSON shape, snippet length, exact menu order, log wording, and how the launch scan
avoids loading image data.
