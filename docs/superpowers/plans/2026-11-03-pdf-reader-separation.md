# PDF Reader Separation Implementation Plan

> **For agentic workers:** Use executing-plans to implement this plan task-by-task in this session. The user approved the reader separation and PDFKit default with per-page text.

**Goal:** Open the confirmed 328-page PDF responsively and isolate playback UI from document rendering.

**Architecture:** Keep file-backed PDFKit for original display. Limit PDF text views to one page and map their paragraph indices to the existing speech/persistence indices. Give playback and speech-following their own SwiftUI observation boundaries.

**Tech Stack:** iOS 17+, SwiftUI Observation, PDFKit, ReaderCore, existing CPU TTS.

**Spec:** ../specs/2026-11-03-large-pdf-optimization-design.md, narrowed to phase A by the user's latest choice. Full library migration, new PDF engines and streaming TTS are deferred.

## Global Constraints

Preserve original files, document IDs, bookmarks, existing storage and CPU voices. Keep private diagnostic PDF and captures under ignored .build. Do not change signing. Default PDFKit; retain per-page selectable text and typography settings.

## Task 1: Page mapping

- [x] Add `Tests/ReaderCoreTests/PDFTextIndexTests.swift`: verify inserted page headers, blank pages, CRLF/whitespace and paragraph-to-page boundaries. Run `swift test --filter PDFTextIndexTests` and confirm failure before implementation.
- [x] Add `Sources/ReaderCore/PDFTextIndex.swift` with `init(pageTexts:)`, `paragraphRange(on:)`, `page(forParagraph:)`, `firstBodyParagraph(on:)`, and `paragraphCount`. Store integer ranges, not duplicated text. Existing imported text uses `[第N页]` before each nonempty page.
- [x] Run the tests and confirm mapping agrees with `ReaderDocument.paragraphs`.

## Task 2: Reader and player boundaries

- [x] Move player controls and voice/speed sheets into `ReaderPlaybackBar.swift`. Inputs: document and starting paragraph. Observe playback in this child only.
- [x] Move existing selectable text UI into `ReaderTextContent.swift`; use one page's paragraphs for PDFs, global IDs and LazyVStack, and preserve non-PDF scrolling/search/highlighting.
- [x] Default `ReaderView` to original before body creation, share page controls between modes, restore saved page and map manual/speech navigation. Extract PDFKit bridge and detach observers on dismantle. Add next-page navigation and failed-open state.
- [x] Remove duplicate recordOpened and automatic TXT export; prepare export only when requested.
- [x] Preserve per-page speech position in AppStore via a cached PDFTextIndex. Do not rewrite CPU synthesis/cache behavior.

## Task 3: Regression and evidence

- [x] Run `swift test` and simulator build-for-testing.
- [x] Rerun existing PDF import test, the failing three-page isolation test, actual 328-page open test, native PDF extraction/render tests and speech coordinator tests. Add mode/default, blank page, restoration and search checks.
- [x] Capture simulator UI and opening memory for the same sample. Compare against the pre-fix 60-second timeout and 2.7 GB sampled physical footprint; explicitly state simulator limits and lack of matching phone crash report.
- [x] Update sanitized research/verification report, inspect diff, leave changes on `codex/large-pdf-optimization` for review. No push or merge.

## Completion evidence

35 ReaderCore tests and 15 selected simulator native/UI tests passed with no skips. Final result: `.build/pdf-diagnostics/verified-reader.xcresult`. Actual 328-page sample opens in PDFKit, current-page text is isolated, search reveals an offscreen match, saved page survives reopen, and existing native CPU playback passes. See `docs/research/2026-11-03-pdf-reader-verification.md` for measurements and real-device limits. Changes are left in the current feature branch working tree for review; no merge/push.
