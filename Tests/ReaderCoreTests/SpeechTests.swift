import XCTest
@testable import ReaderCore

final class SpeechTests: XCTestCase {
    func testSoftLineBreaksDoNotSplitAContinuousJapaneseSentence() {
        let segments = SpeechSegmenter.segments(paragraphs: ["これは長い", "文の途中で", "改行されています。次です。"])
        XCTAssertEqual(segments.map(\.text), ["これは長い文の途中で改行されています。", "次です。"])
        XCTAssertEqual(segments.map(\.paragraphIndex), [0, 2])
    }

    func testSoftLineBreaksPreserveLatinWordBoundaries() {
        let segments = SpeechSegmenter.segments(paragraphs: ["Swift language", "を使って", "読みます。"])
        XCTAssertEqual(segments.map(\.text), ["Swift languageを使って読みます。"])
        let latin = SpeechSegmenter.segments(paragraphs: ["Hello", "world!"])
        XCTAssertEqual(latin.map(\.text), ["Hello world!"])
    }

    func testPDFReadingExcludesImportedPageHeadingsAndRetainsAllHighlightLocations() {
        var document = ReaderDocument(title: "PDF", text: "[第1页]\n長い\n文章です。\n\n[第3页]\n次のページです。", kind: .pdf)
        document.pageTexts = ["長い\n文章です。", "", "次のページです。"]
        let segments = SpeechSegmenter.segments(document: document)
        XCTAssertEqual(segments.map(\.text), ["長い文章です。", "次のページです。"])
        XCTAssertEqual(segments.map(\.paragraphIndex), [1, 4])
        XCTAssertEqual(segments[0].sourceRanges.map(\.paragraphIndex), [1, 2])
        XCTAssertEqual(segments[0].sourceRanges.map(\.range), [0..<2, 0..<5])
        XCTAssertEqual(document.paragraphs[segments[1].paragraphIndex], "次のページです。")
    }

    func testLongReflowedSentencePreservesCharactersAndNinetyCharacterLimit() {
        let lines = (0..<12).map { _ in String(repeating: "読", count: 20) } + ["終わり。"]
        let segments = SpeechSegmenter.segments(paragraphs: lines)
        XCTAssertEqual(segments.map(\.text).joined(), lines.joined())
        XCTAssertTrue(segments.allSatisfy { $0.text.count <= 90 })
        XCTAssertEqual(segments[0].sourceRanges.map(\.paragraphIndex), Array(lines.indices))
        XCTAssertEqual(segments[1].chunkRanges.first?.paragraphIndex, 4)
        XCTAssertEqual(segments[1].chunkRanges.first?.range.lowerBound, 10)
    }

    func testSentenceHighlightRangesDistinguishRepeatedTextAndKeepQuotes() {
        let segments = SpeechSegmenter.segments(paragraphs: ["同じ文。同じ文。 「次です！」  最後。", "👨‍👩‍👧‍👦と読む。"])
        XCTAssertEqual(segments.map(\.sentenceRange), [0..<4, 4..<8, 9..<15, 17..<20, 0..<5])
    }

    func testLongSentenceKeepsOneHighlightAcrossSynthesisChunks() {
        let text = String(repeating: "あ", count: 75) + "。次。"
        let segments = SpeechSegmenter.segments(paragraphs: [text], maximumCharacters: 50)
        XCTAssertEqual(segments.map(\.sentenceRange), [0..<76, 0..<76, 76..<78])
        XCTAssertEqual(segments.map(\.text).joined(), text)
        XCTAssertTrue(segments.allSatisfy { $0.text.count <= 50 })
    }

    func testRepeatedTerminalPunctuationStillRespectsSegmentLimit() {
        let text = "日本語" + String(repeating: "。", count: 250) + "続きます。"
        let segments = SpeechSegmenter.segments(paragraphs: [text], maximumCharacters: 60)
        XCTAssertTrue(segments.allSatisfy { $0.text.count <= 60 })
        XCTAssertEqual(segments.map(\.text).joined(), text)
    }

    func testJapaneseSentencesKeepClosingQuotesAndParagraphMapping() {
        let segments = SpeechSegmenter.segments(paragraphs: ["「こんにちは。」今日は晴れです！", "価格は3.14です。次へ。"])
        XCTAssertEqual(segments.map(\.text), ["「こんにちは。」", "今日は晴れです！", "価格は3.14です。", "次へ。"])
        XCTAssertEqual(segments.map(\.paragraphIndex), [0, 0, 1, 1])
    }

    func testUnpunctuatedTextIsBoundedWithoutLosingCharacters() {
        let text = String(repeating: "あ", count: 137)
        let segments = SpeechSegmenter.segments(paragraphs: [text], maximumCharacters: 50)
        XCTAssertEqual(segments.map(\.text).joined(), text)
        XCTAssertEqual(segments.map { $0.text.count }, [50, 50, 37])
    }

    func testDefaultSegmentationAllowsNinetyCharactersBeforeBreakingLongText() {
        let text = String(repeating: "あ", count: 190)
        let segments = SpeechSegmenter.segments(paragraphs: [text])
        XCTAssertEqual(segments.map { $0.text.count }, [90, 90, 10])
        XCTAssertEqual(segments.map(\.text).joined(), text)
    }

    func testLeadPartsGrowAtClauseBreaksAndPreserveText() {
        let text = "今天的天气非常好，我们一起去公园里散步吧，路上可以看到很多美丽的花朵和树木，还有小鸟在天空中自由地飞翔，孩子们在草地上开心地玩耍。"
        let parts = SpeechSegmenter.leadParts(text)
        XCTAssertEqual(parts.joined(), text)
        XCTAssertGreaterThan(parts.count, 2)
        XCTAssertLessThanOrEqual(parts[0].count, 24)
        XCTAssertTrue(parts.dropLast().allSatisfy { $0.hasSuffix("，") })
        XCTAssertGreaterThan(parts[1].count, parts[0].count)
        XCTAssertEqual(SpeechSegmenter.leadParts("短句不需要拆分，直接朗读。"), ["短句不需要拆分，直接朗读。"])
        let unbroken = String(repeating: "字", count: 80)
        XCTAssertEqual(SpeechSegmenter.leadParts(unbroken), [unbroken])
    }

    func testSlowRatesUseShorterRequestsAndResumeAtTheSameText() {
        XCTAssertEqual(SpeechSegmenter.maximumCharacters(forRate: 1), 90)
        XCTAssertEqual(SpeechSegmenter.maximumCharacters(forRate: 2), 90)
        XCTAssertEqual(SpeechSegmenter.maximumCharacters(forRate: 0.5), 55)
        let paragraphs = ["第一句。", String(repeating: "这是一段没有句号的长文字，", count: 12)]
        let normal = SpeechSegmenter.segments(paragraphs: paragraphs)
        let slow = SpeechSegmenter.segments(paragraphs: paragraphs, maximumCharacters: 55)
        XCTAssertGreaterThan(slow.count, normal.count)
        let resumed = slow[SpeechSegmenter.index(in: slow, resuming: normal[2])]
        let origin = normal[2].chunkRanges[0], range = resumed.chunkRanges[0]
        XCTAssertEqual(range.paragraphIndex, origin.paragraphIndex)
        XCTAssertTrue(range.range.contains(origin.range.lowerBound))
        XCTAssertEqual(SpeechSegmenter.index(in: slow, resuming: normal[0]), 0)
    }

    func testLegacyVoicePreferenceMigratesToChineseModel() throws {
        let old = Data(#"{"appearance":"dark","fontSize":22,"lineSpacing":8,"defaultRate":1.25,"followSpeech":true,"voice":24}"#.utf8)
        let prefs = try JSONDecoder().decode(ReaderPreferences.self, from: old)
        XCTAssertEqual(prefs.voice, .cn0202)
        XCTAssertEqual(prefs.fontSize, 22)
        let reopened = try JSONDecoder().decode(ReaderPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(reopened.voice, .cn0202)
    }

    func testInvalidRequestsDoNotReachNativeRuntime() throws {
        for (text, language, rate) in [(" ", "zh-CN", 1.0), ("a\0b", "zh-CN", 1), ("hello", "en-US", 1), ("こんにちは", "zh-CN", Double.nan), ("こんにちは", "zh-CN", 0.1)] {
            XCTAssertThrowsError(try SpeechRequest(text: text, language: language, voice: .cn0202, rate: rate))
        }
    }

    func testCacheSeparatesRateAndRuntimeAndRegeneratesCorruption() async throws {
        let root = temporaryRoot()
        let service = LocalSpeechService(runtime: FixtureSpeechRuntime(identity: "model-a"), cacheDirectory: root)
        let first = try await service.synthesize(text: "こんにちは", language: "zh-CN", voice: .cn0202, rate: 1)
        let repeatURL = try await service.synthesize(text: "こんにちは", language: "zh-CN", voice: .cn0202, rate: 1)
        XCTAssertEqual(first, repeatURL)
        let otherRate = try await service.synthesize(text: "こんにちは", language: "zh-CN", voice: .cn0202, rate: 1.5)
        XCTAssertNotEqual(first, otherRate)
        let upgraded = LocalSpeechService(runtime: FixtureSpeechRuntime(identity: "model-b"), cacheDirectory: root)
        let otherModel = try await upgraded.synthesize(text: "こんにちは", language: "zh-CN", voice: .cn0202, rate: 1)
        XCTAssertNotEqual(first, otherModel)
        try Data("broken".utf8).write(to: first)
        let repaired = try await service.synthesize(text: "こんにちは", language: "zh-CN", voice: .cn0202, rate: 1)
        XCTAssertEqual(try SpeechWAV(data: Data(contentsOf: repaired)).sampleRate, 24_000)
    }

    func testCacheBudgetEvictsOlderAudio() async throws {
        let root = temporaryRoot()
        let service = LocalSpeechService(runtime: FixtureSpeechRuntime(identity: "budget"), cacheDirectory: root, cacheBudget: 4_000)
        let first = try await service.synthesize(text: "一", language: "zh-CN", rate: 1)
        let second = try await service.synthesize(text: "二", language: "zh-CN", rate: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testCancelDiscardsInFlightOutputAndAllowsANewSession() async throws {
        let root = temporaryRoot()
        let entered = expectation(description: "entered native call")
        let release = DispatchSemaphore(value: 0)
        let runtime = FixtureSpeechRuntime(identity: "cancel") { entered.fulfill(); release.wait() }
        let service = LocalSpeechService(runtime: runtime, cacheDirectory: root)
        let old = Task { try await service.synthesize(text: "古い文章", language: "zh-CN", rate: 1) }
        await fulfillment(of: [entered], timeout: 3)
        await service.cancel()
        release.signal()
        do { _ = try await old.value; XCTFail("Late audio must be discarded") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix("wav") }.count) ?? 0, 0)
        let next = try await service.synthesize(text: "新しい文章", language: "zh-CN", rate: 1)
        XCTAssertGreaterThan(try SpeechWAV(data: Data(contentsOf: next)).duration, 0)
    }

    func testQueuedCancelledRequestNeverProducesAudio() async throws {
        let entered = expectation(description: "first running")
        let release = DispatchSemaphore(value: 0)
        let service = LocalSpeechService(runtime: FixtureSpeechRuntime(identity: "queued") { entered.fulfill(); release.wait() }, cacheDirectory: temporaryRoot())
        let first = Task { try await service.synthesize(text: "最初", language: "zh-CN", rate: 1) }
        await fulfillment(of: [entered], timeout: 3)
        let queued = Task { try await service.synthesize(text: "待機", language: "zh-CN", rate: 1) }
        queued.cancel()
        release.signal()
        _ = try await first.value
        do { _ = try await queued.value; XCTFail("Cancelled queued work must fail") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    private func temporaryRoot() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SpeechTests-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

// The native model call is slow/external; the service, cache, cancellation and WAV parser remain real.
private final class FixtureSpeechRuntime: SpeechRuntime, @unchecked Sendable {
    let cacheIdentity: String
    private var firstCall: (() -> Void)?
    init(identity: String, firstCall: (() -> Void)? = nil) { cacheIdentity = identity; self.firstCall = firstCall }
    func prepare() throws {}
    func releaseResources() {}
    func synthesize(_ request: SpeechRequest) throws -> Data {
        let first = firstCall; firstCall = nil; first?()
        var data = Data("RIFF".utf8)
        func u16(_ x: UInt16) { var v = x.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u32(_ x: UInt32) { var v = x.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        u32(3_236); data.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(24_000); u32(48_000); u16(2); u16(16); data.append(Data("data".utf8)); u32(3_200)
        data.append(Data(repeating: 1, count: 3_200))
        return data
    }
}
