# PDF 阅读页诊断与拆分验证

日期：2026-11-03。分支：`codex/large-pdf-optimization`。应用基线：`feature/cpu-baseline` 的 `2e898d3`。本次实现不更换 PDF 引擎，不迁移用户资料格式。

## 样本与环境

用户已确认实际故障样本：原件 5,376,214 字节，解析记录 1,229,947 字节，328 页；218,800 字符，29,384 个非空段落。每页最多 142 个段落，空白文字页为 1、3、17、18、19、20。私有原件、解析正文和截图只保留在忽略的 `.build/pdf-diagnostics/` 中，不随代码提交。

测试使用 iPhone 17e / iOS 27.0 模拟器，Debug 构建。手机来源为 iPhone 14 Pro Max / iOS 27.0.1。此次没有在手机上安装重构版本，也没有获得与本次退出相对应的 AIReader crash/jetsam 报告。以下模拟器数据不能用于推断手机的可用内存或终止门槛。

## 修复前证据

1. 最小 PDFKit：打开约 0.012 秒；逐页提取全部 328 页，逐字匹配现有 `pageTexts`，合并后匹配原 `text`。提取加仓库写入/重开测试约 5.21 秒。
2. 328 页均有有效页面尺寸，均生成 180×250 缩略图。查看首页、中页、末页图片，并用 PDFView 导航 1→165→328→1，测试约 3.79 秒。该测试不是每页全分辨率视觉验收。
3. 合成三页 PDF 的原文跳页正确。但显示“第 2 / 3 页”的文本模式仍创建第 1 和第 3 页正文，对应隔离断言失败。
4. 实际样本从资料库打开后 XCTest 等待应用响应，超过 60 秒测试限时。主线程采样集中在 SwiftUI DisplayList、HostingScrollView、UITextInteraction 手势注册；采样物理内存和峰值均为 2.7 GB。支持“全书可选文本视图创建导致卡住”的判断，不能单凭此确认真机 OOM。

修复前 UI 测试有超时后长期收集诊断的情况，部分旧结果包未正常完成；原始日志和主线程采样是这部分结论的依据。之后测试禁用了冗长诊断收集。

## 实现边界

- `ReaderView`：默认原文，管理页码、页面模式、书签与打开状态；只准备当前页的文本视图数据，移除重复打开记录与自动 TXT 导出。
- `PDFOriginalView`：PDFKit 管理原文排版、缩放、选择和连续分页；首次布局完成后恢复页码，防止临时首页通知覆盖已保存位置；移除通知与文档引用。
- `ReaderTextContent`：PDF 只接收当前页的段落，LazyVStack 创建可见行，保持文字选择与字号设置；全局段落 ID 和 scrollPosition 保证懒加载页尾搜索结果可见；TXT/MD 使用原有全局段落语义。
- `ReaderPlaybackBar`：独立观察播放状态，保留播放/暂停、上一句/下一句、音色与语速、停止操作。正常暂停后仍恢复原会话；新会话优先从当前页内可见/恢复的段落开始，空白页向后寻找正文。
- `PDFSpeechPageFollower`：只在朗读跨页时更新 PDF 页码，遵从“跟随朗读”偏好。
- `PDFTextIndex`：用整数范围映射页内正文与旧的全局段落索引，考虑导入页标题和空页。AppStore 据此保存朗读页码。
- `PDFSearchSession`：300 ms 输入防抖，调用 PDFKit 异步查找，取消旧查询；只保留计数和首个匹配，避免收集所有 PDFSelection 或逐个匹配刷新画面。

播放器状态更新有独立 SwiftUI 观察边界，但持久化段落进度依然会刷新资料快照，不能宣称 PDF 容器永不更新。

## 性能对照

| 项目 | 旧页面 | 重构页面（模拟器） |
| --- | --- | --- |
| 实际样本默认打开 | 超过 60 秒测试限时，应用忙碌 | 最终回归 6.83 秒进入可操作界面（前两轮 6.83 / 6.80 秒） |
| 打开期间进程物理内存采样 | 2.7 GB，采样峰值 2.7 GB | 397.6 MB，进程截至采样时峰值 415.8 MB |
| PDF 文本视图范围 | 全书 29,384 段 | 当前一页，本样本最多 142 段，再由 LazyVStack 按可见范围创建 |

打开时间包含 XCTest 点击、空闲检测和截图等开销，不是纯 PDFDocument 打开时间。重构内存采样发生在首次打开到切换首页空白文本的阶段；该内存采样来自较早的重构扩展轮，后续修正了页码恢复和搜索滚动；不是最终整个翻页、搜索、TTS 会话的峰值测量。不能将两次采样包装成严格受控性能基准或真机保证。

## 回归项目

ReaderCore 的 35 项测试已通过，包括空页、Unicode 换行、导入页标题与全局段落偏移。独立测试已确认首次 PDFKit 布局不覆盖已保存页码，异步搜索计数/首个匹配/取消有效。

最终验证（18:30 CST）：构建成功，`verified-reader.xcresult` 共 **15 项通过，0 失败，0 跳过，0 运行时警告**，其中 11 项 native 测试、4 项 UI 测试。结合 35 项 ReaderCore 测试，本次共 50 项通过。最终实际样本默认打开计时 6.835 秒；328 页提取与仓库验证 5.299 秒；逐页缩略图及首/中/末页导航 3.561 秒。已人工检查默认 PDF 原文首屏及页尾搜索结果截图。

验证覆盖真实样本打开、空白页文本、页内正文数量、关闭重开恢复、三页隔离、前后翻页、搜索跳页、书签，以及原生 CPU 播放/暂停/切换音色/后台/编辑取消。

最终结果包：`.build/pdf-diagnostics/verified-reader.xcresult`；核心测试日志：`/tmp/ai-reader-final-core.log`。独立代码检查发现并修正了按页播放起点、跨页搜索滚动和加载期间页码同步问题。跨页搜索测试先验证页尾目标不可见，再验证修复后的目标可见；首次布局恢复测试也完成失败→通过验证。

## 复现方法

```sh
swift test
xcodebuild -project AIReader.xcodeproj -scheme AIReader \
  -destination 'platform=iOS Simulator,id=<测试模拟器 UDID>' \
  -derivedDataPath .build/pdf-diagnostics/xcode CODE_SIGNING_ALLOWED=NO \
  test -parallel-testing-enabled NO -collect-test-diagnostics never \
  -only-testing:AIReaderNativeTests/PlaybackTests \
  -only-testing:AIReaderNativeTests/PDFOriginalViewTests \
  -only-testing:AIReaderNativeTests/PDFSearchTests \
  -only-testing:AIReaderNativeTests/PDFWorkflowDiagnosticsTests \
  -only-testing:AIReaderUITests/PDFWorkflowDiagnosticsTests \
  -only-testing:AIReaderUITests/AIReaderUITests/testPDFImportOriginalAndExtractedTextModes \
  -only-testing:AIReaderUITests/AIReaderUITests/testNativeReadingPauseSkipBackgroundAndEditCancellation
```

私有测试不是公开 fixture：native 测试需要 app 容器 `Documents/PDFDiagnosticSource/` 内的 `original.pdf` 与 `document.json`；实际打开 UI 测试需要独立 `UITests-PDFDiagnostics` 资料库中标题为 `PDF Diagnostic Fixture` 的记录，初始位置为首页。缺失时这些测试明确跳过；合成三页回归不依赖私人文件。不得把测试记录覆盖到手机的正式 AIReader 资料库。

## 已知边界与后续验收

仍采用旧的全文/页文字 JSON 存储，导入仍全文提取，开始朗读仍全书分句，进度写入仍整条记录编码，目录缩略图仍由可见行同步生成。它们是下一阶段优化点，本次不声称所有资源都有硬上限。需要在用户 iPhone 上验证连续打开、滚动/缩放、文本/原文往返、搜索、长时间 CPU 朗读与后台切换，并收集对应终止日志（若仍退出）。

替代引擎调研见 [PDF 引擎比较](2026-11-03-ios-pdf-engines.md)。当前证据支持保留 PDFKit；没有进行替代引擎同文件速度比较，也不承诺任何引擎可正确打开所有 PDF。
