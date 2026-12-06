import XCTest
import ReaderCore
@testable import AIReader

final class NativeSpeechTests: XCTestCase {
    func testChineseCheckpointSynthesizesNonSilentAudioAtTwoRates() async throws {
        let bundle = try XCTUnwrap(Bundle.main.url(forResource: "ESPnet", withExtension: nil))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = LocalSpeechService(runtime: ESPnetNativeRuntime(resourceDirectory: bundle), cacheDirectory: root)
        defer { service.releaseResources() }
        let text = "你好，欢迎使用离线朗读。重庆的清晨很安静。"
        let start = Date()
        let normal = try await service.synthesize(text: text, language: "zh-CN", rate: 1)
        print("cn0202 initial synthesis: \(Date().timeIntervalSince(start)) s")
        let fast = try await service.synthesize(text: text, language: "zh-CN", rate: 1.5)
        let data = try Data(contentsOf: normal)
        let normalWave = try SpeechWAV(data: data)
        let fastWave = try SpeechWAV(data: Data(contentsOf: fast))
        XCTAssertEqual(normalWave.sampleRate, 22_050)
        XCTAssertGreaterThan(normalWave.duration, 1)
        XCTAssertGreaterThan(normalWave.peak, 100)
        XCTAssertGreaterThan(fastWave.peak, 100)
        XCTAssertLessThan(fastWave.duration, normalWave.duration)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.microsoft.waveform-audio")
        attachment.name = "cn0202-600000.wav"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSlowRateSegmentsStayWithinModelAudioLimit() async throws {
        let bundle = try XCTUnwrap(Bundle.main.url(forResource: "ESPnet", withExtension: nil))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = LocalSpeechService(runtime: ESPnetNativeRuntime(resourceDirectory: bundle), cacheDirectory: root)
        defer { service.releaseResources() }
        let text = "今天的天气非常好，我们一起去公园里散步吧，路上可以看到很多美丽的花朵和树木，还有小鸟在天空中自由地飞翔，孩子们在草地上开心地玩耍，老人们坐在长椅上聊天，整个城市都充满了生机与活力，真是让人感到非常愉快的一天啊。"
        let segments = SpeechSegmenter.segments(paragraphs: [text], maximumCharacters: SpeechSegmenter.maximumCharacters(forRate: 0.5))
        XCTAssertGreaterThan(segments.count, 1)
        for segment in segments {
            let url = try await service.synthesize(text: segment.text, language: "zh-CN", rate: 0.5)
            XCTAssertGreaterThan(try SpeechWAV(data: Data(contentsOf: url)).duration, 1)
        }
    }

    func testMissingModelFailsWithoutCreatingAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = LocalSpeechService(runtime: ESPnetNativeRuntime(resourceDirectory: root), cacheDirectory: root)
        do {
            _ = try await service.synthesize(text: "你好", language: "zh-CN", rate: 1)
            XCTFail("Missing model must fail")
        } catch let error as SpeechError {
            guard case .resource = error else { return XCTFail("Expected resource error, got \(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}
