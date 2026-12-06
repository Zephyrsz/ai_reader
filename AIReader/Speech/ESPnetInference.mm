#import "ESPnetInference.h"

#define ORT_API_MANUAL_INIT
#include "onnxruntime_cxx_api.h"
#include <array>
#include <cmath>
#include <random>

namespace {
constexpr int64_t channels = 192, hop = 256, sampleRate = 22050, frameLimit = 2560;

void require(bool condition, const char *message) {
    if (!condition) throw std::runtime_error(message);
}

template<typename T>
Ort::Value tensor(const Ort::MemoryInfo &memory, std::vector<T> &data, std::initializer_list<int64_t> dimensions) {
    return Ort::Value::CreateTensor(memory, data.data(), data.size(), dimensions.begin(), dimensions.size());
}

const float *floats(const Ort::Value &value, std::vector<int64_t> dimensions) {
    const auto info = value.GetTensorTypeAndShapeInfo();
    require(info.GetElementType() == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT && info.GetShape() == dimensions,
            "Invalid ESPnet output tensor");
    return value.GetTensorData<float>();
}

void report(NSError **error, const std::exception &failure) {
    if (error) *error = [NSError errorWithDomain:@"AIReader.ESPnet" code:1
                                        userInfo:@{NSLocalizedDescriptionKey: @(failure.what())}];
}

NSData *wave(const float *samples, uint32_t count) {
    NSMutableData *result = [NSMutableData dataWithCapacity:44 + 2 * count];
    auto u32 = [&](uint32_t value) { [result appendBytes:&value length:4]; };
    auto u16 = [&](uint16_t value) { [result appendBytes:&value length:2]; };
    [result appendBytes:"RIFF" length:4]; u32(36 + 2 * count);
    [result appendBytes:"WAVEfmt " length:8]; u32(16);
    u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16);
    [result appendBytes:"data" length:4]; u32(2 * count);
    std::vector<int16_t> pcm(count);
    for (uint32_t i = 0; i < count; ++i) {
        require(std::isfinite(samples[i]), "Invalid ESPnet audio sample");
        pcm[i] = static_cast<int16_t>(std::clamp(samples[i], -1.f, 1.f) * 32767);
    }
    [result appendBytes:pcm.data() length:2 * count];
    return result;
}
}

@implementation ESPnetInference {
    std::unique_ptr<Ort::Env> _environment;
    std::unique_ptr<Ort::Session> _encode, _decode;
}

- (instancetype)initWithEncoder:(NSString *)encoder decoder:(NSString *)decoder error:(NSError **)error {
    if (!(self = [super init])) return nil;
    try {
        static const auto *api = [] {
            const auto *runtime = OrtGetApiBase()->GetApi(23);
            if (runtime) Ort::InitApi(runtime);
            return runtime;
        }();
        require(api != nullptr, "ONNX Runtime API 23 unavailable");
        _environment = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING, "AIReader-ESPnet");
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(2).SetInterOpNumThreads(1);
        _encode = std::make_unique<Ort::Session>(*_environment, encoder.fileSystemRepresentation, options);
        _decode = std::make_unique<Ort::Session>(*_environment, decoder.fileSystemRepresentation, options);
        return self;
    } catch (const std::exception &failure) {
        report(error, failure);
        return nil;
    }
}

- (NSData *)waveForTokens:(NSArray<NSNumber *> *)tokens rate:(double)rate error:(NSError **)error {
    try {
        const int64_t length = tokens.count;
        require(length > 0 && length <= 512 && std::isfinite(rate) && rate >= .5 && rate <= 2, "Invalid ESPnet input");
        std::vector<int64_t> ids;
        for (NSNumber *token in tokens) {
            require(token.longLongValue >= 0 && token.longLongValue < 190, "Invalid ESPnet token");
            ids.push_back(token.longLongValue);
        }
        std::mt19937 random(777);
        std::normal_distribution<float> normal;
        auto noise = [&](size_t size, float scale) {
            std::vector<float> values(size);
            for (float &value : values) value = normal(random) * scale;
            return values;
        };
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        auto durationNoise = noise(2 * length, .8f);
        std::vector<float> alpha{static_cast<float>(1 / rate)};
        const char *encodeIn[]{"token_ids", "duration_noise", "alpha"};
        const char *encodeOut[]{"mean", "logs", "durations"};
        std::array inputs{tensor(memory, ids, {1,length}), tensor(memory, durationNoise, {1,2,length}), tensor(memory, alpha, {1})};
        auto encoded = _encode->Run(Ort::RunOptions{nullptr}, encodeIn, inputs.data(), inputs.size(), encodeOut, 3);
        const float *means = floats(encoded[0], {1,channels,length});
        const float *logs = floats(encoded[1], {1,channels,length});
        const float *durations = floats(encoded[2], {1,1,length});
        int64_t frames = 0;
        for (int64_t i = 0; i < length; ++i) {
            const float value = durations[i];
            require(std::isfinite(value) && value >= 1 && value <= frameLimit - frames && std::floor(value) == value,
                    "预测音频过长或时长无效，请缩短文本。");
            frames += static_cast<int64_t>(value);
        }
        std::vector<float> mean(channels * frames), log(channels * frames);
        for (int64_t channel = 0; channel < channels; ++channel) {
            int64_t offset = channel * frames;
            for (int64_t i = 0; i < length; ++i) {
                const auto count = static_cast<int64_t>(durations[i]);
                std::fill_n(mean.data() + offset, count, means[channel * length + i]);
                std::fill_n(log.data() + offset, count, logs[channel * length + i]);
                offset += count;
            }
        }
        auto latent = noise(channels * frames, .667f);
        std::array decoderInputs{tensor(memory, mean, {1,channels,frames}), tensor(memory, log, {1,channels,frames}),
                                 tensor(memory, latent, {1,channels,frames})};
        const char *decodeIn[]{"mean", "logs", "latent_noise"};
        const char *decodeOut[]{"waveform"};
        auto decoded = _decode->Run(Ort::RunOptions{nullptr}, decodeIn, decoderInputs.data(), decoderInputs.size(), decodeOut, 1);
        return wave(floats(decoded[0], {1,1,frames * hop}), static_cast<uint32_t>(frames * hop));
    } catch (const std::exception &failure) {
        report(error, failure);
        return nil;
    }
}
@end
