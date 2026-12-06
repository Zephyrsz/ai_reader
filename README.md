# AI Reader · iOS 本地阅读

SwiftUI 原生 iOS 项目，最低 **iOS 17**。本分支使用 ESPnet `cn0202-600000-infer-fp32` 提供普通话离线朗读。FP32 ONNX 模型在设备 CPU 上生成 22,050 Hz 单声道语音。Swift 负责中文发音转换，应用运行时无需 Python 或服务器。

## 运行

首次构建前，用训练仓库的 Python 环境导出模型资源。在本仓库根目录运行以下命令，并按本机路径调整两个变量。

```sh
training=/Users/rgwei/pj/pj_audio/pj_espnet_train
snapshot=/Users/rgwei/pj/pj_audio/espnet_model/cn0202/cn0202-600000-infer-fp32
PYTHONPATH="$training/.runtime/portable-deps" "$training/tts_web/.venv/bin/python" \
  Scripts/prepare_espnet.py "$training" "$snapshot"
```

导出结果保存在 Git 忽略的 `NativeAssets/ESPnet/`，由 Xcode 随 App 打包。约 137 MiB 的资源包含模型、发音词典和校验清单。推理桥接直接调用仓库现有 `voicevox_onnxruntime.xcframework` 的 ONNX Runtime C API。发音前端目前按位读数字，跳过拉丁词和不支持的符号。

1. 用完整 Xcode 打开 `AIReader.xcodeproj`，选择共享 scheme **AIReader**。
2. 选择 iPhone 模拟器并运行；目标最低版本 **iOS 17**。
3. 安装到自己的 iPhone 时，在 Signing & Capabilities 中选择自己的开发团队。

若全局 `xcode-select` 指向 Command Line Tools，可仅为本次命令指定 Xcode：

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project AIReader.xcodeproj -scheme AIReader \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -derivedDataPath .build/xcode CODE_SIGNING_ALLOWED=NO build
```

模拟器名称按本机已安装设备替换。UI 测试将最后的 `build` 改为 `test`；测试数据使用独立资料库，不会混入正常运行的资料。

## 当前功能

- **首页**：新建、主动粘贴、文件导入、继续阅读和最近添加。
- **编辑器**：标题/正文、字数、撤销/重做、草稿自动保存与重启恢复；空白正文不可提交。
- **文件导入**：系统文件选择和“用 AI Reader 打开”，支持多文件 PDF / TXT / MD；复制到私有目录、编码预览、文件内容去重和单项重试。
- **阅读器**：文本查找、书签、位置记录、字号/行距/主题、原文件和 TXT 副本分享；PDF 原文/文本切换、页码、缩略图、大纲和密码解锁。
- **中文朗读**：播放/暂停/停止、跳句、段落跟随、最多两句预取、后台音频和锁屏控制；原生串行推理、单个活跃模型、96 MiB 语音缓存。
- **资料管理**：本地搜索、排序、格式与收藏筛选、一层文件夹、重命名、移动、批量管理；最近删除保留 30 天，可恢复或确认永久删除。
- **设置**：实际存储统计、清理导出缓存、两次确认重置、默认/单文档语速、cn0202 音色试听、语音缓存清理、离线署名和许可。

单文件上限 200 MB、正文上限 1000 万字符、PDF 上限 1000 页。扫描 PDF 可保留原文查看；当前不做 OCR。PDF 文字顺序取决于文件文字层，复杂版式可能需要人工校正。

## 工程结构

```text
AIReader/                   SwiftUI 页面、状态、PDFKit 桥接与资源
Sources/ReaderCore/         本地数据、编码、查询、分句与原生服务队列
Tests/ReaderCoreTests/      文件系统级核心测试
AIReaderUITests/            原生端到端界面测试
AIReaderNativeTests/        真实模型与播放会话测试
NativeAssets/ESPnet/       固定模型、词典、清单和许可
Vendor/                    ONNX Runtime XCFramework 和头文件
docs/                       功能规格、实现现状、架构与后续分期
design/                     原始设计评审稿与实现截图
```

持久数据位于应用沙盒的 `Application Support/AIReader/`。JSON 逐记录原子保存，导入原件独立保留。本 App 不发送资料到服务器；通过系统文件提供者选择云盘文件时，系统可能需要先下载文件，系统备份也属于设备设置范围。

## 交付入口

- [ESPnet 中文离线朗读集成说明](docs/espnet-mandarin-integration.md)

- [VOICEVOX 分支的历史 TTS 集成记录](docs/native-tts-integration.md)
- [实现现状与历史验证记录](docs/implementation-status.md)
- [13 张实际原生截图](design/implemented/index.html) · [四个主要界面总览](design/implemented/native-overview.png)
- [架构与 TTS 接口边界](docs/architecture.md)
- [开发分期](docs/roadmap.md)
- [产品规格](docs/product-spec.md)
- [设计系统](design-system/ai-reader/MASTER.md)
- [原始静态设计](design/index.html)
