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
