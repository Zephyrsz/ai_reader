# ESPnet 中文离线朗读

中文分支 `codex/chinese-espnet-tts` 基于 `codex/large-pdf-optimization` 的 `4ebe82a`。本次迁移以 ESPnet `cn0202-600000-infer-fp32` 替换日语 VOICEVOX 朗读引擎，提供一个普通话音色。最低系统版本为 iOS 17。

## 从正文到音频

1. 阅读器根据句末标点和段落组织朗读片段，默认分句上限为 90 字符。对于 PDF，分句会尽量连接正文换行，并保留用于定位和高亮的原始页码及文本范围。
2. Swift 发音前端使用 checkpoint 的词表和从 pypinyin 导出的音素映射，优先匹配多音字词组，再处理单字和标点。数字按位朗读。
3. Objective-C++ 桥接使用 ONNX Runtime CPU 依次运行编码、时长展开和解码，输出 22,050 Hz 单声道 PCM WAV。运行时支持 0.5–2 倍语速。每次推理最多接受 512 个音素 ID。
4. 播放协调器使用容量为 2 的循环缓冲区，在播放当前句时后台串行准备后续片段，并按顺序消费结果。朗读范围以淡蓝背景标记。点击「当前阅读位置」可返回正在朗读的位置，PDF 会切到原文并定位到对应页。

新建和导入默认语言为 `zh-CN`。已有资料保留原语言，旧版音色偏好会迁移至 cn0202。这一版本的朗读入口支持简体中文，其他语言资料仍可查看和管理。

## 模型资源与依赖

| 路径 | 用途 |
| --- | --- |
| `NativeAssets/ESPnet/graph/encode.onnx`、`decode.onnx` | FP32 编码和解码模型 |
| `NativeAssets/ESPnet/phones.json`、`tokens.txt` | 发音映射和模型词表 |
| `NativeAssets/ESPnet/manifest.json` | 模型标识与资源 SHA-256 |
| `NativeAssets/ESPnet/notices/` | pypinyin 和 ONNX Runtime 许可及声明 |
| `Vendor/voicevox_onnxruntime.xcframework` | 当前复用的 iOS ONNX Runtime 二进制 |
| `Vendor/ESPnetORTHeaders/` | 桥接使用的 ONNX Runtime 头文件 |

Xcode 会将约 139 MiB 的 ESPnet 资源随应用打包。模型目录由 Git 忽略，每个构建环境需提前准备资源。首次朗读时，运行时校验两份推理图和发音词典的 SHA-256，再加载 ONNX 会话。语音缓存以清单指纹区分模型资源版本。

App 构建目标已移除 VOICEVOX Core、日语模型和词典。推理桥接直接调用现有 XCFramework 的 ONNX Runtime C API v23。Python 用于开发时导出资源，App 在设备本地完成发音转换和推理。

## 从 checkpoint 复现

在 AI Reader 仓库根目录运行以下命令。将两个目录变量替换为本机的训练仓库和 checkpoint 位置。使用训练仓库已配置的 Python 环境及其 ONNX 导出依赖。

```sh
training=/Users/rgwei/pj/pj_audio/pj_espnet_train
snapshot=/Users/rgwei/pj/pj_audio/espnet_model/cn0202/cn0202-600000-infer-fp32
PYTHONPATH="$training/.runtime/portable-deps" "$training/tts_web/.venv/bin/python" \
  Scripts/prepare_espnet.py "$training" "$snapshot"
```

导出脚本会校验 checkpoint 清单、模型标识及模型接口，并写入 `NativeAssets/ESPnet/`。若该目录已存在，脚本会停止。重新导出前可先将旧资源目录移到其他位置以便回退。

## Xcode 构建与测试

打开 `AIReader.xcodeproj`，选共享 scheme **AIReader**。从 Xcode 的设备列表选择模拟器运行。安装到真机时，在 Signing & Capabilities 中配置开发团队并选择已连接的 iPhone。

```sh
swift test

xcodebuild -project AIReader.xcodeproj -scheme AIReader \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project AIReader.xcodeproj -scheme AIReader \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO \
  -only-testing:AIReaderNativeTests \
  -only-testing:AIReaderUITests/AIReaderUITests/testChineseVoicePreviewAndSelectionPersist \
  -only-testing:AIReaderUITests/AIReaderUITests/testNativeReadingPauseSkipBackgroundAndEditCancellation \
  -only-testing:AIReaderUITests/PDFWorkflowDiagnosticsTests/testContinuousPDFSpeechHighlightsTextAndLocatesOriginalPage \
  test
```

本次验证通过 40 项 Swift 核心测试，iOS arm64 通用构建成功。iPhone 17e 模拟器通过 16 项原生测试和 3 项 UI 测试，覆盖两种语速下的非静音输出、资源缺失、播放与预取、试听、文本朗读，以及 PDF 高亮与跳转。iPhone 14 Pro Max 当时在设备列表中显示不可用，真机性能、耗电及长时间锁屏播放尚待验证。

## 当前限制与音色扩展

发音词典覆盖常见中文词组，但当前 Swift 预处理与训练环境的文本规范化仍有差异。拉丁字母词及不支持的符号会被跳过，数字也尚未按日期、金额或单位识读。当前使用 CPU 推理。

本分支的模型标识、模型接口和音色列表固定为 cn0202。若将来需要在发布后新增音色，可将音色和版本定义放入可更新的模型清单，让兼容同一推理接口的资源按清单安装。现阶段资源由 Xcode 在构建时打包，下载、版本管理和动态音色列表属于后续工作。
