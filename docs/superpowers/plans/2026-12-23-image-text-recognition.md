# Image Text Recognition Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Find copied images by the text inside them and copy that text out, without the Mac or the app feeling slower.

**Architecture:** A bundled command-line helper, `ClipwiseOCR`, reads one image on stdin, prints the recognised text as JSON and exits, so Vision's ~100 MB never stays in the app. `TextRecognitionService` runs it one image at a time and stores the result in a new optional `ClipboardItem.recognizedText`. Search, masking and the row UI read that attribute through a cached, pre-folded form.

**Tech Stack:** Swift 5.9, Vision, Foundation `Process`, SwiftData, SwiftUI/AppKit, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-23-image-text-recognition-design.md`

## Global Constraints

- Deployment target macOS 14.0, `SWIFT_VERSION` 5.9, Apple system frameworks only, nothing leaves the machine.
- The helper's product name `ClipwiseOCR` and bundle identifier `com.clipwise.app.ocr` must never change. macOS appears to cache the prepared Vision model under them; a change costs every user another 60–70 s first run.
- Recognition: `.accurate`, languages `["vi-VT", "en-US"]`, one helper at a time, `utility` quality of service (never `background`: 5–30× slower).
- Limits: 300 s until the helper first succeeds in this launch, then 30 s. The queue halts until the next launch after 1 timeout or 3 consecutive failures.
- `recognizedText`: `nil` = not done, `""` = done and nothing found, capped at 20,000 characters.
- Never log recognised text.
- Image text never triggers deletion. Secret expiry keeps today's rule.
- Setting key `recognizeImageText`, default `true`. Label "Recognize text in images". Caption "Runs on this Mac. The first image can take a minute or more."
- Use `make build` / `make test`, not bare `xcodebuild`. Code, comments and docs in English.
- Work on branch `feat/image-text-recognition`. Other sessions may share this checkout: check `git status` and the branch before each commit.

## Verified before planning

Tried in a scratch copy; use as given.

- The `project.yml` block in Task 4 builds in Release with ad-hoc signing, puts the helper in `Contents/MacOS/`, and `codesign --verify --deep --strict` passes. Without `CREATE_INFOPLIST_SECTION_IN_BINARY` the helper's signing identifier becomes `ClipwiseOCR-<hash>` instead of the bundle identifier.
- Adding an optional `String` migrates in place. The previous schema can reopen the migrated store without losing items, so going back to an older app is safe.
- `ModelContext.fetchIdentifiers` with a sort **throws** `sortingPendingChangesWithIdentifiers` unless `descriptor.includePendingChanges = false`.
- Folding text during each search costs ~93 ms per keystroke for 200 images × 2,000 bytes. Searching pre-folded text costs ~2.5 ms, a secret scan ~10 ms. Hence the cache in Task 2.

## Review Focus

Inputs the spec implies but does not list, each pinned by a test in the named task:

1. The helper dies while a 10 MB image is still being written to it: the app must survive (an unguarded pipe write raises `SIGPIPE` and kills it). Task 4.
2. The same image is copied again while queued or after failing: one recognition, no retry loop. Task 5.
3. The setting is switched off while an image is being read: that result is kept and nothing new starts. Task 5.
4. The user types `đơn hàng` with full diacritics, or the text wraps mid-phrase: still found. Task 3.
5. A result arrives while the user has arrowed to a row: the same item stays selected, so Return pastes what they were looking at. Task 6.

---

### Task 1: `recognizedText` attribute and migration proof

**Files:**
- Modify: `Clipwise/Models/ClipboardItem.swift`, `Clipwise/App/AppState.swift` (init), `Clipwise/Utilities/Constants.swift`
- Test: `Tests/SchemaMigrationTests.swift`

**Interfaces:**
- Produces: `ClipboardItem.recognizedText: String?`; `ClipboardItem.imageData: Data?`; `Constants.maxRecognizedTextLength = 20_000`; `AppState.init(storageManager: StorageManager? = nil)`

- [ ] **Step 1: Write the failing test.** Add `enum ClipwiseLegacySchemaV2: VersionedSchema`, version `(2, 0, 0)`: a copy of V1 plus `var sensitivityOverride: Bool?`. Write a store with it, item title `"Image"`, `sensitivityOverride = true`, one `public.png` content of `Data([1, 2, 3])`, then open it with the current schema:

```swift
func testStoreWrittenBeforeRecognizedTextOpensAndKeepsItsData() throws {
    // same temp-directory setup as the existing test
    XCTAssertEqual(items.count, 1)
    XCTAssertEqual(items.first?.sensitivityOverride, true)
    XCTAssertEqual(items.first?.imageData, Data([1, 2, 3]))
    XCTAssertNil(items.first?.recognizedText)
}
```

- [ ] **Step 2: Run `make test`.** Expected: compile failure, no member `recognizedText`.
- [ ] **Step 3: Implement.** Add the attribute with a doc comment giving the `nil` / `""` meanings. `imageData` returns the first image-conforming content's value; `image` now builds on it.
- [ ] **Step 4: Keep tests off the real history.** `ClipwiseApp.body` contains `appDelegate.appState ?? AppState()`, which can open the user's real store when tests host inside the app. In `AppState.init`, default to `StorageManager(inMemory: NSClassFromString("XCTestCase") != nil)` when no storage is passed.
- [ ] **Step 5: Run `make test`.** Expected: all pass, including the existing V1 migration test.
- [ ] **Step 6: Commit** `feat: add recognizedText to clipboard items`

### Task 2: Image text facts and the secret rule

**Files:**
- Create: `Clipwise/Services/ImageTextFacts.swift`
- Modify: `Clipwise/Models/ClipboardItem.swift`, `Clipwise/Services/StorageManager.swift` (`purgeExpiredSecrets`)
- Test: `Tests/ImageTextFactsTests.swift`, `Tests/SensitivityOverrideTests.swift`, `Tests/StorageManagerSecretExpiryTests.swift`

**Interfaces:**
- Consumes: `recognizedText`
- Produces:
  - `final class ImageTextFacts { let searchable: String; let containsSecret: Bool }`
  - `static func ImageTextFacts.facts(for text: String) -> ImageTextFacts`, cached in an `NSCache` keyed by the text
  - `static func ImageTextFacts.fold(_ text: String) -> String`
  - `ClipboardItem.imageTextFacts: ImageTextFacts?` (`nil` when `recognizedText` is `nil` or empty)
  - `ClipboardItem.expiresAsSecret: Bool`

- [ ] **Step 1: Write failing tests**

```swift
func testFold() {
    XCTAssertEqual(ImageTextFacts.fold("Lịch sử\nĐơn hàng"), "lich su don hang")
}
func testFactsAreCached() {
    XCTAssertTrue(ImageTextFacts.facts(for: "abc") === ImageTextFacts.facts(for: "abc"))
}
func testKeysAreCaughtBareQuotedAndAssigned() {
    let key = "sk-" + String(repeating: "a1", count: 12)
    for text in [key, "\"\(key)\"", "OPENAI_API_KEY=\(key)", "token:\(key),", "line one\n(\(key))"] {
        XCTAssertTrue(ImageTextFacts.facts(for: text).containsSecret, text)
    }
    XCTAssertTrue(ImageTextFacts.facts(for: "$ cat id\n-----BEGIN RSA PRIVATE KEY-----\nabc").containsSecret)
}
func testOrdinaryScreenshotsAreNotFlagged() {
    for text in ["let x1 = Foo_Bar(baz: 42)!", "sk-learn 1.5", "ssh-rsa AAAAB3NzaC1yc2E",
                 "-----BEGIN CERTIFICATE-----"] {
        XCTAssertFalse(ImageTextFacts.facts(for: text).containsSecret, text)
    }
}
```

In `SensitivityOverrideTests`, for an image item whose `recognizedText` holds a key: `isSensitive` is true; after `toggleSensitivityOverride()` it is false with override `false`; toggling again returns the override to `nil`.

In `StorageManagerSecretExpiryTests`, both items older than the cutoff: an image flagged only by its text survives `purgeExpiredSecrets`; the same image with `sensitivityOverride = true` is removed.

- [ ] **Step 2: Run `make test`.** Expected: compile failure, no `ImageTextFacts`.
- [ ] **Step 3: Implement.**
  - `fold`: newline → space, `đ`/`Đ` → `d`, then `folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)`.
  - Secret: contains both `-----BEGIN` and `PRIVATE KEY`, or, after splitting on whitespace and ``= : , ; " ' ` ( ) [ ] { } < >`` plus curly quotes, a token of 20+ characters starting with an entry in `ClipboardItem.secretPrefixes` (make it internal).
  - `isSensitive` = `sensitivityOverride ?? (looksLikePassword || imageTextFacts?.containsSecret == true)`. `toggleSensitivityOverride` compares with that same bracketed heuristic.
  - `expiresAsSecret` = `sensitivityOverride ?? looksLikePassword`. `purgeExpiredSecrets` filters on it; its doc comment says why image text is excluded.
- [ ] **Step 4: Run `make test`.** Expected: all pass, existing password tests unchanged.
- [ ] **Step 5: Commit** `feat: treat keys found in image text as sensitive, without expiring the image`

### Task 3: Search image text

**Files:**
- Modify: `Clipwise/Services/SearchEngine.swift`, `Clipwise/App/AppState.swift` (`applySearch`)
- Test: `Tests/SearchEngineImageTextTests.swift`, `Tests/AppStateSearchTests.swift`

**Interfaces:**
- Consumes: `ClipboardItem.imageTextFacts`, `ImageTextFacts.fold`
- Produces: `SearchResult.snippet: String?` (non-nil only for image-text matches); `AppState.matchSnippets: [UUID: String]`

- [ ] **Step 1: Write failing tests** with `StorageManager(inMemory: true)` items:

```swift
// image.recognizedText = "Lịch sử\nđơn hàng #1042"
// each of these, in .exact, .fuzzy and .mixed, returns the image:
["lich su", "Lịch sử", "don hang", "đơn hàng", "su don"]
// "lsdh" (letters in order only) does not return it in any mode
```

  Then the order rules:
  - `.exact`, `.regex`: `[titleMatch, imageMatch]`, even when the image is newer.
  - `.mixed`, exact title match present: `[exactTitle, image]`, no fuzzy-only titles.
  - `.mixed`, no exact title match: `[image, fuzzyTitle]`.
  - `.fuzzy`: `[fuzzyTitle, image]`.
  - An item matching by title and image text appears once, with `snippet == nil`.
  - `.regex` with `#\d{4}` matches the image; a pattern whose only match lies beyond character 200 of a line does not.
  - The snippet for `don hang` contains the original `đơn hàng`, has no newline and is at most 60 characters.
  - In `AppStateSearchTests`: a sensitive image is absent from `searchableItems` with hiding on.

- [ ] **Step 2: Run `make test`.** Expected: the new tests fail.
- [ ] **Step 3: Implement.** Leave the title matchers alone and add `imageTextSearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult]`, a literal search for `fold(query)` in `searchable`, plus a per-line regex variant using the first 200 characters of each line. Combine per mode as in the spec's table. Folding keeps character counts in the tested cases, so take the snippet from the original by character offset; if the counts differ, take it from the folded text. `applySearch` fills `matchSnippets`, empty when there is no query.
- [ ] **Step 4: Run `make test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat: search the text inside images`

### Task 4: The helper and its process wrapper

**Files:**
- Create: `ClipwiseOCR/main.swift`, `Shared/OCRWireFormat.swift`, `Clipwise/Services/ImageTextRecognizer.swift`
- Modify: `project.yml`
- Test: `Tests/ImageTextRecognizerTests.swift`

**Interfaces:**
- Produces:

```swift
// Shared/OCRWireFormat.swift, compiled into both targets
struct OCRResponse: Codable { let text: String }
enum OCRExitCode { static let unreadableImage: Int32 = 2 }

// Clipwise/Services/ImageTextRecognizer.swift
enum RecognitionOutcome: Equatable { case text(String), unreadableImage, failed, timedOut }
protocol ImageTextRecognizing: AnyObject, Sendable {
    func recognize(_ imageData: Data, timeout: TimeInterval) async -> RecognitionOutcome
    func cancel()   // terminates a running helper; no-op when idle
}
final class HelperImageTextRecognizer: ImageTextRecognizing {
    init(executableURL: URL? = Bundle.main.url(forAuxiliaryExecutable: "ClipwiseOCR"), arguments: [String] = [])
}
```

- [ ] **Step 1: Add the target to `project.yml`**, add `Shared` to the `Clipwise` sources, and give `Clipwise` the dependency:

```yaml
  ClipwiseOCR:
    type: tool
    platform: macOS
    sources: [ClipwiseOCR, Shared]
    settings:
      base:
        PRODUCT_NAME: ClipwiseOCR
        # Never rename either: see CLAUDE.md, "Image Text Recognition".
        PRODUCT_BUNDLE_IDENTIFIER: com.clipwise.app.ocr
        CREATE_INFOPLIST_SECTION_IN_BINARY: true
        CODE_SIGN_STYLE: Automatic
        ENABLE_HARDENED_RUNTIME: true
# under targets.Clipwise:
    dependencies:
      - target: ClipwiseOCR
        embed: true
        codeSign: true
        copy:
          destination: executables
```

- [ ] **Step 2: Write failing tests**
  - Real helper, 1200×800 PNG drawn with `Lịch sử clipboard invoice 1042`, timeout 300: `.text` containing `Lịch sử` and `invoice`. The first run on a machine can take over a minute; set `executionTimeAllowance = 330`.
  - Real helper, blank white PNG: `.text("")`.
  - Real helper, `Data("garbage".utf8)`: `.unreadableImage`.
  - `executableURL: nil`: `.failed`.
  - `/usr/bin/false` with 10,000,000 bytes of input: `.failed`, and the test process survives.
  - `/usr/bin/true` (exit 0, no JSON): `.failed`.
  - `/bin/sleep`, arguments `["30"]`, timeout 0.5: `.timedOut` in under 5 s.
  - `/bin/sleep`, `cancel()` after 0.2 s: returns `.failed` in under 5 s.
- [ ] **Step 3: Run `make test`.** Expected: compile failure, no `HelperImageTextRecognizer`.
- [ ] **Step 4: Implement the helper.** Read stdin to the end. If `CGImageSource` cannot produce an image, exit `OCRExitCode.unreadableImage`. Run `VNRecognizeTextRequest`, join top candidates with `\n`, print `OCRResponse` as JSON, exit 0. Any Vision error exits 1.
- [ ] **Step 5: Implement the wrapper.** `Process` with `qualityOfService = .utility`. Write stdin and read stdout concurrently off the main thread; the pipe buffer is far smaller than an image, so doing them in turn can deadlock. Set `F_SETNOSIGPIPE` on the stdin write descriptor and use the throwing `write(contentsOf:)`. On timeout or cancel send `terminate()`, then `SIGKILL` after 2 s. Resume the continuation exactly once.
- [ ] **Step 6: Run `make test`.** Expected: all pass.
- [ ] **Step 7: Verify packaging.** Run `make release`, then:

```bash
codesign --verify --deep --strict build/Build/Products/Release/Clipwise.app && codesign -dv build/Build/Products/Release/Clipwise.app/Contents/MacOS/ClipwiseOCR 2>&1 | grep Identifier=
```

  Expected: `Identifier=com.clipwise.app.ocr`.
- [ ] **Step 8: Commit** `feat: add the ClipwiseOCR helper and its process wrapper`

### Task 5: The recognition queue

**Files:**
- Create: `Clipwise/Services/TextRecognitionService.swift`
- Modify: `Clipwise/Services/StorageManager.swift`
- Test: `Tests/TextRecognitionServiceTests.swift`

**Interfaces:**
- Consumes: `ImageTextRecognizing`, `RecognitionOutcome`, `imageData`, `recognizedText`
- Produces:

```swift
// StorageManager
func item(withID id: PersistentIdentifier) -> ClipboardItem?      // nil when deleted
func identifiersAwaitingRecognition() -> [PersistentIdentifier]   // recognizedText == nil, newest first

@MainActor final class TextRecognitionService {
    init(storageManager: StorageManager, recognizer: ImageTextRecognizing,
         isEnabled: @escaping () -> Bool, isLowPowerMode: @escaping () -> Bool)
    var onRecognized: (() -> Void)?
    func start()              // queues the backlog behind anything already queued
    func enqueue(_ item: ClipboardItem, evenInLowPowerMode: Bool = false)
    func resumeIfPossible()   // call when the setting or power state changes
    func stop()               // cancels the running helper and starts nothing more
    func waitUntilIdle() async
}
```

- [ ] **Step 1: Write failing tests** with a fake recognizer that records calls and returns scripted outcomes, holding each until released:
  - never more than one call in flight; with A running, B then C queued, the order is A, C, B
  - `start()` processes existing images newest first, after an already queued capture, and never calls the recognizer for text or file items
  - `.text("x")` stores `"x"`; 25,000 characters store 20,000; `.unreadableImage` stores `""`; `.failed` leaves `nil`
  - item deleted, or its `contentHash` changed, during the call: nothing written, no crash
  - disabled or Low Power Mode: no calls until `resumeIfPossible()` after it clears
  - `evenInLowPowerMode: true` runs in Low Power Mode, but not when disabled
  - disabled during a call: that result is stored, the next item does not start
  - the same item enqueued twice while pending: one call; enqueued again after `.failed`: no second call; enqueued again after its `contentHash` changes: a call
  - timeouts passed are 300, then 30 after the first `.text` or `.unreadableImage`
  - one `.timedOut` halts the queue; three consecutive `.failed` halt it; two `.failed`, one `.text`, two `.failed` do not
  - `stop()` calls `cancel()` and nothing further starts
- [ ] **Step 2: Run `make test`.** Expected: compile failure, no `TextRecognitionService`.
- [ ] **Step 3: Implement.** Keep only identifiers in the queue, never image data; load one item when its turn comes and skip it unless `primaryType == .image` and `recognizedText == nil`. The backlog also holds text items, so `await Task.yield()` after each skip to keep the main thread responsive. Set `includePendingChanges = false` in the identifier fetch. `item(withID:)` must fetch with a predicate, because `context.model(for:)` returns an unusable object for a deleted row. Remember failures by `contentHash`.
- [ ] **Step 4: Run `make test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat: queue image text recognition one image at a time`

### Task 6: Wire it into capture, editing and settings

**Files:**
- Modify: `Clipwise/Services/ItemEditService.swift`, `Clipwise/App/AppState.swift`, `Clipwise/App/AppDelegate.swift`, `Clipwise/Utilities/Constants.swift`, `Clipwise/Views/Settings/GeneralSettingsView.swift`
- Test: `Tests/ItemEditServiceTests.swift`, `Tests/AppStateRecognitionTests.swift`

**Interfaces:**
- Consumes: everything `TextRecognitionService` produces
- Produces: `Constants.recognizeImageTextKey = "recognizeImageText"`; `ItemEditService.onImageSaved: ((ClipboardItem) -> Void)?`; `AppState.textRecognitionService`; `AppState.refreshAfterRecognition()`; `AppState.init(storageManager: StorageManager? = nil, recognizer: ImageTextRecognizing? = nil)`

- [ ] **Step 1: Write failing tests**
  - Overwriting an image whose `recognizedText` is `"secret"` leaves it `nil`, and `onImageSaved` fires once with that item. `.copy` leaves the original's text alone, gives the copy `nil` and fires with the copy. A text save does not fire it.
  - With `selectedIndex` on item B, `refreshAfterRecognition()` keeps B selected even when a new match appears above it. If B dropped out of the results, the index stays in range.
- [ ] **Step 2: Run `make test`.** Expected: the new tests fail.
- [ ] **Step 3: Implement.**
  - `ItemEditService.apply` clears `recognizedText` in the same save as an overwrite; `save(image:)` fires `onImageSaved` after success.
  - `AppState`: register the default; `clipboardMonitor.onNewItem` calls `loadItems()` then `enqueue`; `onImageSaved` calls `enqueue(_, evenInLowPowerMode: true)`; `onRecognized` calls `refreshAfterRecognition()`, which re-runs the search and restores the selection by item ID.
  - `AppDelegate`: call `start()` after the clipboard monitor starts, `resumeIfPossible()` on `UserDefaults.didChangeNotification` and `.NSProcessInfoPowerStateDidChange` (both hopped to the main actor), and `stop()` in `applicationWillTerminate`.
  - `GeneralSettingsView`: the toggle and caption in "Behavior", exact copy from Global Constraints.
- [ ] **Step 4: Run `make test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat: recognize text in copied and edited images`

### Task 7: Row snippet, Copy Text from Image, docs and hands-on check

**Files:**
- Modify: `Clipwise/Views/Panel/ClipboardRowView.swift`, `Clipwise/Views/Panel/ClipboardListView.swift`, `Clipwise/Services/PasteService.swift`, `README.md`, `CLAUDE.md`
- Test: `Tests/PasteServiceTextTests.swift`

**Interfaces:**
- Consumes: `AppState.matchSnippets`, `recognizedText`
- Produces: `PasteService.writeToPasteboard(text: String, to pasteboard: NSPasteboard = .general) -> Bool`; `ClipboardRowView.matchSnippet: String?`

- [ ] **Step 1: Write the failing test** against `NSPasteboard.withUniqueName()`: afterwards `string(forType: .string)` equals the text and `types` contains `ClipboardMonitor.internalMarker`, so it is not re-captured.
- [ ] **Step 2: Run `make test`.** Expected: compile failure.
- [ ] **Step 3: Implement.** The row shows `matchSnippet` in place of the app name when non-nil and the row is not masked, one line, tail-truncated. The context menu adds "Copy Text from Image" directly after "Copy" when `recognizedText` is non-empty.
- [ ] **Step 4: Update the docs.** `README.md`: one feature line. `CLAUDE.md`: a short "Image Text Recognition" section (why a helper, why its name and identifier are frozen, stale-result rule, halt rule, `includePendingChanges`), and correct "Password Detection": `isSensitive` includes image text, secret expiry uses `expiresAsSecret` and does not.
- [ ] **Step 5: Run `make test`.** Expected: all pass.
- [ ] **Step 6: Check by hand.** Ask the user before this step: `make run` quits their running Clipwise, and the new build opens their real history. Back up `~/Library/Application Support/Clipwise.store*` first. Then confirm:
  - copy, paste and typing stay smooth during the very first recognition
  - a real screenshot is found by a word in it, with and without diacritics
  - Copy Text from Image pastes the text
  - pixelating a word in the editor makes it unfindable
  - with the setting off, a new screenshot starts no helper
  - once idle, `pgrep ClipwiseOCR` prints nothing and the app's memory is near its starting point
- [ ] **Step 7: Commit** `feat: show image text matches and copy text from images`
