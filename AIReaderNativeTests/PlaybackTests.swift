import XCTest
import ReaderCore
@testable import AIReader

@MainActor
final class PlaybackTests: XCTestCase {
    func testSentenceHighlightMovesWithinParagraphAndClearsOnStop() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(coordinator.highlightedSentence)
        XCTAssertTrue(coordinator.canChangeVoice)
        coordinator.start(document: ReaderDocument(title: "Test", text: "同じ文。同じ文。\n次の段落。"), paragraph: 0, voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        coordinator.pause()
        XCTAssertNil(coordinator.highlightedSentence)
        runtime.proceed.signal()
        try await waitUntil { coordinator.state == .paused }
        coordinator.resume()
        try await waitUntil { coordinator.state == .playing && coordinator.highlightedSentence != nil }
        XCTAssertEqual(coordinator.highlightedSentence?.sentenceRange, 0..<4)
        XCTAssertFalse(coordinator.canChangeVoice)
        coordinator.pause()
        XCTAssertTrue(coordinator.canChangeVoice)
        XCTAssertEqual(coordinator.highlightedSentence?.sentenceRange, 0..<4)
        runtime.proceed.signal()
        coordinator.skip(1)
        XCTAssertEqual(coordinator.highlightedSentence?.sentenceRange, 0..<4)
        try await waitUntil { coordinator.state == .playing && coordinator.highlightedSentence?.sentenceRange == 4..<8 }
        XCTAssertEqual(coordinator.highlightedSentence?.paragraphIndex, 0)
        XCTAssertEqual(coordinator.highlightedSentence?.sentenceRange, 4..<8)
        coordinator.stop()
        XCTAssertNil(coordinator.highlightedSentence)
        XCTAssertTrue(coordinator.canChangeVoice)
    }

    func testPauseWhilePreparingKeepsLateAudioPausedThenResumes() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        coordinator.start(document: ReaderDocument(title: "Test", text: "日本語を読みます。"), paragraph: 0, voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        coordinator.pause()
        runtime.proceed.signal()
        try await waitUntil { runtime.finished }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(coordinator.state, .paused)
        coordinator.resume()
        try await waitUntil { coordinator.state == .playing }
        coordinator.stop()
        XCTAssertEqual(coordinator.state, .idle)
    }

    func testPlaybackPrefetchesTwoSegmentsAndConsumesThemInOrder() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        coordinator.start(document: ReaderDocument(title: "Test", text: "第一句。第二句。第三句。第四句。"), paragraph: 0, voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        runtime.proceed.signal()
        try await waitUntil { runtime.requests.count >= 3 && coordinator.state == .playing }
        XCTAssertEqual(runtime.requests.prefix(3).map(\.text), ["第一句。", "第二句。", "第三句。"])
        XCTAssertEqual(coordinator.segmentIndex, 0)
        // The state stays "playing" between sentences, so wait for the audio itself.
        try await waitUntil { coordinator.segmentIndex == 1 && coordinator.highlightedSentence?.sentenceRange == 4..<8 }
        XCTAssertEqual(coordinator.state, .playing)
        try await waitUntil { runtime.requests.count >= 4 }
        XCTAssertEqual(runtime.requests.prefix(4).map(\.text), ["第一句。", "第二句。", "第三句。", "第四句。"])
    }

    func testRevisionAndDeletionDiscardInFlightAudio() async throws {
        for delete in [false, true] {
            let (coordinator, runtime, root) = makeCoordinator()
            defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
            var document = ReaderDocument(title: "Test", text: "日本語を読みます。")
            coordinator.start(document: document, paragraph: 0, voice: .cn0202, rate: 1)
            try await waitUntil { runtime.started }
            document.contentRevision += 1
            coordinator.reconcile(documents: delete ? [] : [document], preferences: ReaderPreferences())
            runtime.proceed.signal()
            try await waitUntil { runtime.finished }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(coordinator.state, .idle)
            XCTAssertNil(coordinator.documentID)
        }
    }

    func testChangingRateReplacesRequestWithoutAutoplayWhenPaused() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        let document = ReaderDocument(title: "Test", text: "日本語を読みます。")
        coordinator.start(document: document, paragraph: 0, voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        coordinator.pause()
        var preferences = ReaderPreferences(); preferences.defaultRate = 1.5
        coordinator.reconcile(documents: [document], preferences: preferences)
        runtime.proceed.signal()
        try await waitUntil { runtime.requests.count >= 2 }
        XCTAssertEqual(runtime.requests.last?.voice, .cn0202)
        XCTAssertEqual(runtime.requests.last?.rate, 1.5)
        XCTAssertEqual(coordinator.state, .paused)
    }

    func testParagraphProgressIsSavedOnceAcrossSentences() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        var reported: [Int] = []
        coordinator.onParagraph = { _, paragraph in reported.append(paragraph) }
        coordinator.start(document: ReaderDocument(title: "Test", text: "最初の文。次の文。\n次の段落。"), paragraph: 0, voice: .cn0202, rate: 1)
        runtime.proceed.signal()
        try await waitUntil { coordinator.segmentIndex == 1 }
        XCTAssertEqual(reported, [0], "Do not rewrite the entire document for each sentence in one paragraph")
        coordinator.skip(1)
        try await waitUntil { coordinator.paragraphIndex == 1 }
        XCTAssertEqual(reported, [0, 1])
    }

    func testUnsupportedLanguageDoesNotEnterNativeRuntime() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); try? FileManager.default.removeItem(at: root) }
        coordinator.start(document: ReaderDocument(title: "Test", text: "Hello", language: "en-US"), paragraph: 0, voice: .cn0202, rate: 1)
        XCTAssertEqual(coordinator.state, .failed)
        XCTAssertFalse(runtime.started)
    }

    func testPDFPlaybackStartsOnSelectedPageAndMapsAcrossBlankPages() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        let pages = ["前のページ。", "", "選んだページ。", "次のページ。"]
        var document = ReaderDocument(title: "PDF", text: "[第1页]\n前のページ。\n\n[第3页]\n選んだページ。\n\n[第4页]\n次のページ。", kind: .pdf)
        document.pageTexts = pages
        let index = PDFTextIndex(pageTexts: pages)
        var reportedPages: [Int] = []
        coordinator.onParagraph = { _, paragraph in
            if let page = index.page(forParagraph: paragraph) { reportedPages.append(page) }
        }
        coordinator.start(document: document, paragraph: try XCTUnwrap(index.firstBodyParagraph(on: 1)), voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        XCTAssertEqual(runtime.requests.first?.text, "選んだページ。")
        XCTAssertEqual(coordinator.paragraphIndex, 3)
        coordinator.pause()
        runtime.proceed.signal()
        coordinator.skip(1)
        try await waitUntil { coordinator.paragraphIndex == 5 }
        XCTAssertEqual(index.page(forParagraph: coordinator.paragraphIndex), 3)
        XCTAssertEqual(reportedPages.first, 2)
        XCTAssertEqual(reportedPages.last, 3)
    }

    func testUnpronounceableSentenceIsSkippedInsteadOfStoppingPlayback() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        runtime.unpronounceable = ["……！"]
        coordinator.start(document: ReaderDocument(title: "Test", text: "第一句。……！第三句。"), paragraph: 0, voice: .cn0202, rate: 1)
        runtime.proceed.signal()
        try await waitUntil { coordinator.segmentIndex == 2 && coordinator.state == .playing }
        XCTAssertEqual(coordinator.highlightedSentence?.text, "第三句。")
        XCTAssertNil(coordinator.errorMessage)
    }

    func testFirstLongSentenceStartsWithAShortPartAndKeepsOneHighlight() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        let first = "今天的天气非常好，我们一起去公园里散步吧，路上可以看到很多美丽的花朵和树木，还有小鸟在天空中自由地飞翔。"
        coordinator.start(document: ReaderDocument(title: "Test", text: first + "第二句。"), paragraph: 0, voice: .cn0202, rate: 1)
        runtime.proceed.signal()
        try await waitUntil { coordinator.state == .playing }
        let lead = try XCTUnwrap(runtime.requests.first?.text)
        XCTAssertLessThan(lead.count, first.count / 2)
        XCTAssertTrue(first.hasPrefix(lead))
        XCTAssertEqual(coordinator.highlightedSentence?.text, first)
        try await waitUntil { runtime.requests.count >= 3 }
        // Every part of the first sentence is requested before the next sentence.
        let parts = runtime.requests.map(\.text).prefix { $0 != "第二句。" }
        XCTAssertEqual(parts.joined(), first)
    }

    func testSlowerRateResegmentsAndContinuesFromTheSameText() async throws {
        let (coordinator, runtime, root) = makeCoordinator()
        defer { coordinator.stop(); runtime.proceed.signal(); try? FileManager.default.removeItem(at: root) }
        let long = String(repeating: "这是一段没有句号的长文字，", count: 12)
        let document = ReaderDocument(title: "Test", text: "第一句。" + long)
        coordinator.start(document: document, paragraph: 0, voice: .cn0202, rate: 1)
        try await waitUntil { runtime.started }
        coordinator.pause()
        coordinator.skip(1)
        runtime.proceed.signal()
        try await waitUntil { coordinator.segmentIndex == 1 }
        let before = coordinator.segmentCount
        var preferences = ReaderPreferences(); preferences.defaultRate = 0.5
        coordinator.reconcile(documents: [document], preferences: preferences)
        try await waitUntil { coordinator.segmentCount > before }
        XCTAssertEqual(coordinator.segmentIndex, 1)
        try await waitUntil { runtime.requests.last?.rate == 0.5 }
        XCTAssertLessThanOrEqual(runtime.requests.last?.text.count ?? .max, SpeechSegmenter.maximumCharacters(forRate: 0.5))
    }

    private func makeCoordinator() -> (SpeechPlaybackCoordinator, ControlledRuntime, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Playback-\(UUID())")
        let runtime = ControlledRuntime()
        return (SpeechPlaybackCoordinator(service: LocalSpeechService(runtime: runtime, cacheDirectory: root)), runtime, root)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "Timed out waiting for playback state")
    }
}

private final class ControlledRuntime: SpeechRuntime, @unchecked Sendable {
    let cacheIdentity = "playback-fixture"
    let proceed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var didStart = false, didFinish = false
    private var recorded: [SpeechRequest] = []
    var unpronounceable: Set<String> = []
    var started: Bool { lock.lock(); defer { lock.unlock() }; return didStart }
    var finished: Bool { lock.lock(); defer { lock.unlock() }; return didFinish }
    var requests: [SpeechRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
    func prepare() throws {}
    func releaseResources() {}
    func synthesize(_ request: SpeechRequest) throws -> Data {
        lock.lock(); recorded.append(request); let first = !didStart; didStart = true; lock.unlock()
        if first { _ = proceed.wait(timeout: .now() + 10) }
        if unpronounceable.contains(request.text) { throw SpeechError.invalidText }
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { var little = value.littleEndian; withUnsafeBytes(of: &little) { data.append(contentsOf: $0) } }
        let count = 48_000
        text("RIFF"); number(UInt32(36 + count * 2)); text("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(UInt32(24_000)); number(UInt32(48_000)); number(UInt16(2)); number(UInt16(16))
        text("data"); number(UInt32(count * 2))
        for index in 0..<count { number(Int16(sin(Double(index) * 2 * .pi * 440 / 24_000) * 1_000)) }
        lock.lock(); didFinish = true; lock.unlock()
        return data
    }
}
