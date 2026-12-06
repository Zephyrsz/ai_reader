import Foundation
import CryptoKit
import ReaderCore

/// The speech service owns this runtime on its serial synthesis queue.
final class ESPnetNativeRuntime: SpeechRuntime, @unchecked Sendable {
    private struct Manifest: Decodable {
        let model: String
        let files: [String: String]
    }

    let cacheIdentity: String
    private let directory: URL
    private let manifest: Manifest?
    private var frontend: MandarinFrontend?
    private var engine: ESPnetInference?

    init(resourceDirectory: URL) {
        directory = resourceDirectory
        let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        manifest = data.flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
        cacheIdentity = "espnet-cn0202-frontend-v1-" + (data.map {
            SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
        } ?? "missing")
    }

    func prepare() throws {
        if engine != nil { return }
        guard let manifest, manifest.model == "cn0202-600000-infer-fp32" else {
            throw SpeechError.resource("缺少 cn0202 FP32 模型，请准备模型资源后重新构建。")
        }
        let encoder = "graph/encode.onnx", decoder = "graph/decode.onnx", phones = "phones.json"
        if frontend == nil {
            for file in [encoder, decoder, phones] {
                guard let bytes = try? Data(contentsOf: directory.appendingPathComponent(file), options: .mappedIfSafe),
                      SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == manifest.files[file] else {
                    throw SpeechError.resource("\(file) 缺失或校验失败")
                }
            }
            frontend = try JSONDecoder().decode(MandarinFrontend.self, from: Data(contentsOf: directory.appendingPathComponent(phones)))
        }
        do {
            engine = try ESPnetInference(encoder: directory.appendingPathComponent(encoder).path,
                                         decoder: directory.appendingPathComponent(decoder).path)
        } catch { throw SpeechError.native(error.localizedDescription) }
    }

    func synthesize(_ request: SpeechRequest) throws -> Data {
        try prepare()
        guard let frontend, let engine else { throw SpeechError.resource("模型未就绪") }
        let ids = try frontend.tokens(for: request.text)
        do { return try engine.wave(forTokens: ids.map { NSNumber(value: $0) }, rate: request.rate) }
        catch { throw SpeechError.native(error.localizedDescription) }
    }

    func releaseResources() { engine = nil }
}
