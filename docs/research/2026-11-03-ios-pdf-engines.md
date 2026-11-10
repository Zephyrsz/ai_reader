# iOS PDF 引擎选型：先区分 App 流程与底层渲染

调研日期：2026-11-03。范围：AI Reader 的离线 PDF 打开、分页、文字提取、搜索和朗读内容来源。依据为官方文档、源码和许可证；未安装替代 SDK，未对用户的实际 6.3 MB 文件做跨引擎基准。

## 同日实际测试补充

已获得用户确认的 328 页故障 PDF，并在模拟器完成逐页提取、缩略图和 PDFView 跳页验证；旧 App 默认文本页面复现卡住，主线程采样指向批量 SwiftUI 可选文本视图创建。故本次选择继续 PDFKit，修复应用页面结构。完整证据、复测和限制见 [阅读器验证报告](2026-11-03-pdf-reader-verification.md)。下文引擎比较仍是资料调研，并非跨引擎实测性能排名。

## 结论

**6.3 MB 不属于可以仅凭大小认定的“大文件”。现在没有证据证明 PDFKit 是退出的根因，优先测试当前导入、全文布局和原文分页流程。** PDF 文件大小不能代表页数、对象数、解码图像大小、字体/矢量复杂度；Nutrient 官方也明确说明真实世界 PDF 兼容和渲染存在复杂情况。[N1]

存在不同于 PDFKit 的底层引擎，以及提供完整 iOS 阅读器的商业 SDK，但**没有可据此承诺“任意 PDF 保证打开”的方案**。MuPDF 和 PDFium 的开源许可含无保证条款；Nutrient 官方文档也要求报告渲染不正确的文件，且全文搜索可能因低内存提前停止。[M2][P2][N1][N4]

对本项目的建议顺序：

1. 用同一实际文件分别测试最小 PDFKit 原文阅读器和当前 AI Reader；独立测量文件打开、逐页文字提取、首屏全文布局、跳页和缩略图。
2. 若最小 PDFKit 可以稳定显示，而 App 失败，先修应用的任务、文本布局与资源生命周期；换渲染库不会自动移除这些开销。
3. 若最小 PDFKit 仍能稳定重现特定页面渲染错误/退出，再以 **MuPDF** 作为独立开源引擎候选，以 **Nutrient / Apryse** 作为商业阅读器候选，在相同 iPhone 和文件上对比。是否采购或接受 AGPL 条件另行决定。
4. **PDFium 不作为最省工的直接替换**：它提供底层 C API，需要自建/集成 iOS 构建、分页视图、选择高亮与缓存等应用层。若选 Nutrient，官方当前产品页已经说明其引擎基于 PDFium 分支；直接接入 PDFium 与采购其完整 SDK 不是等价工程量。[P1][P3][P4][N2]

## 方案对比

接入成本与项目适配难度是基于所需能力的工程判断，不是同文件实测排名。下列“离线”仅指本地 PDF 显示/处理，不包含协作、AI 或云服务。

| 方案 | 层次及分页 UI | 文字/搜索/选择 | 本地离线 | 许可和接入工作 | 性能证据边界 |
| --- | --- | --- | --- | --- | --- |
| Apple PDFKit | 系统原生 PDF 框架，`PDFView` 提供显示、导航、缩放、选择，当前已有 SwiftUI 桥接 | 已有页文字和选择；提供 `beginFindString` 异步查找 | 可从本地文件打开，不需云服务 | 随系统 SDK 使用，无新增第三方 PDF SDK 费用；接入改动最少 | 官方能力说明不等于性能保证；当前应用默认文本模式可能绕过 PDFView 首屏路径。[A1][A2][A3] |
| MuPDF | 独立 C 渲染引擎；Artifex 有 iOS viewer 源码，但当前官方示例并非可直接替换的现代 SwiftUI 组件 | 引擎提供结构化文字、搜索等能力；交互 UI 和本项目锚点需适配 | C 库可处理本地文件 | AGPLv3 或商业授权；需处理 C 接口、构建、队列、对象生命周期及原阅读器交互；不能把开源直接理解为适合任意闭源发布 | 有缓存 store 预算和多线程机制；官方指出 store 是软限制，不能据此保证进程内存上限。没有本文件 iPhone 对测。[M1][M2][M3][M4] |
| PDFium | 独立底层 C PDF 库；提供页加载、位图渲染等 API；不等于完整 SwiftUI 阅读器 | `fpdf_text.h` 有提取、几何范围、查找；原生选择手势/高亮 UI 仍需实现 | 本地 C API 可离线工作 | BSD 风格主许可，LICENSE 还有其他授权条目，第三方依赖需按实际构建审计；需维护 iOS 编译与封装、分页/缩放/缓存 | 有 `FPDF_RENDER_LIMITEDIMAGECACHE`；位图仍按像素分配，API 明确可能因参数或内存失败。缓存开关不是不闪退保证。[P1][P2][P3][P4] |
| Nutrient iOS SDK（原 PSPDFKit） | 完整商业 iOS SDK，SwiftUI/UIKit 阅读组件；当前官方称自研 C++ 渲染器、产品页称基于 PDFium 分支 | 内建搜索、选择、文字提取与分页；可连接自有 CPU TTS 内容源，不必使用供应商 AI | 官方明确支持本机离线渲染和处理 | 按 App bundle ID 的年度订阅、功能组件授权；需适配自定义 UI、页码、文本与书签 | 有异步 render queue、内存/磁盘缓存、渐进渲染；这是更丰富的控制能力，未证明对本文件更快。官方仍警告同步渲染会阻塞主线程。[N1][N2][N3][N4][N5] |
| Apryse iOS SDK（原 PDFTron） | 完整商业 SDK，`PTPDFViewCtrl` 管理渲染、缓存、缩放与布局；支持单页、连续滚动、双页等 | 内建文字提取、搜索和查看交互，可按页获取文字用于现有 TTS | 官方提供 direct/serverless rendering | 生产使用商业 license key；需适配阅读器、状态/书签、文字锚点；试用限制按当期条款验证 | 提供渲染质量/速度配置和缓存，但本文件没有基准。其 Viewer Optimized PDF 文档要求预先优化文件，不应误读为普通本地 PDF 自动获同样加速。[R1][R2][R3][R4][R5] |

## 容易误判的地方

- SwiftUI 的 `UIViewRepresentable(PDFView)`、封装 PDFKit 的 Swift Package，改变的是 UI 封装，不是底层 PDF 引擎。不能把它们列为已替换 PDFKit 的性能方案。[A2]
- 首先要分清“PDF 原文页面”与“提取后的 SwiftUI 文本”。若卡死发生于后者，MuPDF、PDFium、Nutrient 或 Apryse 的更换都不能自动修复一次布局整本文本、重复分段或全文 JSON 保存。
- 文件体积是压缩后字节数。单页超高分辨率图像、多层透明、字体和复杂矢量都有可能使小 PDF 很昂贵；反之 100 MB 的简单扫描文件也不必先全部解码后才能翻页。实际文件测量比 20 MB 等阈值更可靠。[N1][P3]
- 图像位图内存由渲染像素大小决定，不只由 PDF 字节数决定。以 RGBA 4 字节/像素估算，一张 4000×6000 位图约 96 MB；这个数字是原始位图计算，不是对故障文件的测量。[P3]
- 换库时仍要保留资源预算和任务取消。Nutrient 文档甚至说明全文搜索可因低内存中止，MuPDF 明确其 store budget 是软限制；不能把商业或独立引擎视为不需要内存管理。[M3][N4]
- 所有引擎都应使用与正文一致的页码和锚点：API 内部常有 0/1 起始差异；页面图片/选择几何还涉及 crop box、rotation 和缩放。替换之后必须重新验收末页、空页、旋转页、密码文档与书签恢复。

## 同文件对照测试的最小设计

先使用本地副本计算 SHA256 并记录字节数、页数、是否加密、可提取文本量和各页尺寸；原件不修改、不上传第三方。只接受同一 hash 的文件作为库间对照。

| 层级 | 操作 | 用途 |
| --- | --- | --- |
| 1. 底层打开 | `PDFDocument(url:)`，读取真实 pageCount；不全文提取、不生成缩略图 | 判断文档解析本身是否异常 |
| 2. 最小原文显示 | PDFView 只加载原件，顺序 0 → 中间 → 末页 → 0；旋转/缩放/连续滑动；不跑 TTS | 区分引擎渲染问题与 App 集成问题 |
| 3. 单独提取 | 按当前代码逐页取文字、统计空页和耗时；再测合并正文和分段 | 确认不是文件体积而是文本/布局导致卡顿 |
| 4. 当前 App | 完整导入、点开、原文/文本模式、下一页/页码跳转/目录、退出重开 | 检验分页同步、持久化、失效任务及正文展示 |
| 5. 替代引擎 | 仅在层级 1/2 失败或实测确有改进需求时，接入独立试验容器重复相同操作 | 排除“换库后顺带改流程”造成的伪性能收益 |

每层记录设备/OS、SDK 版本、Debug 或 Release、首次可读时间、主线程最长停顿、峰值进程物理内存、实际页码与截图；保留任何异常/jetsam/watchdog 报告。应用退回桌面时，要按报告区分内存终止、主线程超时和普通异常。模拟器验证流程可以有效发现逻辑问题，但不能替代同 iPhone 内存门槛验收。

不能用“能构建”、合成同大小 PDF 或截图首页，推导用户的故障文件已经正常。若尚未拿到该 PDF，应明确只完成流程/合成回归验证。

## 官方来源

以下链接均于 2026-11-03 读取。Apple 文档以其官方 DocC JSON 获取正文；内容见对应公开页面。网页文档的版本会更新，本次没有固定替代 SDK 的构建版本，因此不对未来 API 或价格做承诺。

- [A1] Apple：[PDFKit](https://developer.apple.com/documentation/pdfkit)。框架用途及 PDFDocument/PDFPage/PDFSelection/PDFView 组成。
- [A2] Apple：[PDFView](https://developer.apple.com/documentation/pdfkit/pdfview)。显示、选择、导航、缩放和文本复制；可桥接至 SwiftUI。
- [A3] Apple：[PDFDocument.beginFindString(_:withOptions:)](https://developer.apple.com/documentation/pdfkit/pdfdocument/beginfindstring(_:withoptions:))。立即返回、通知式异步查找。
- [M1] Artifex：[MuPDF 文档首页](https://mupdf.readthedocs.io/en/latest/)。开源查看/转换框架，包含 C 库与多平台查看器。
- [M2] Artifex：[MuPDF License](https://mupdf.readthedocs.io/en/latest/license.html)。AGPL 与商业授权；[官方 iOS viewer README](https://github.com/ArtifexSoftware/mupdf-ios-viewer/blob/master/README) 含 Xcode 构建与无担保条款。该示例 README 的历史年份与旧拉取命令不能作为现代即插即用支持的证据。
- [M3] Artifex：[Fitz Context](https://mupdf.readthedocs.io/en/latest/reference/c/fitz/context.html)。缓存 store 参数为软限制，不是进程硬内存上限。
- [M4] Artifex：[Multi-threaded example](https://mupdf.readthedocs.io/en/latest/cookbook/c/multi-threaded.html)。文档读取/显示列表/渲染的线程规则；示例还警告同时渲染全部页会给机器施压。
- [P1] Chromium：[PDFium README](https://github.com/chromium/pdfium/blob/main/README.md)。构建环境和配置；不是完整原生 SwiftUI 控件。
- [P2] Chromium：[PDFium LICENSE](https://github.com/chromium/pdfium/blob/main/LICENSE)。主授权为 BSD 风格，文件还列有其他授权内容；应审计实际发布构建全部第三方依赖。
- [P3] Chromium：[fpdfview.h](https://github.com/chromium/pdfium/blob/main/public/fpdfview.h)。加载、按页渲染、图像缓存标记、位图分配和关闭资源 API。
- [P4] Chromium：[fpdf_text.h](https://github.com/chromium/pdfium/blob/main/public/fpdf_text.h)。文字提取、几何范围及查找 API。
- [N1] Nutrient：[Understanding PDF rendering complexities](https://www.nutrient.io/guides/ios/troubleshooting/complexities-of-rendering-pdfs/)。跨平台 C++ 自有渲染器、现实 PDF 兼容性、错误报告。
- [N2] Nutrient：[iOS PDF SDK](https://www.nutrient.io/sdk/ios/)。当前官方产品页说明 PDFium 分支、SwiftUI/UIKit、渐进渲染及本机离线能力；其中性能宣传不是本项目实测。
- [N3] Nutrient：[Render PDF pages](https://www.nutrient.io/guides/ios/getting-started/rendering-pdf-pages/)。异步任务队列、缓存与同步渲染的主线程阻塞警告。
- [N4] Nutrient：[Text search](https://www.nutrient.io/guides/ios/features/text-search/)。后台搜索、结果数控制及低内存停止搜索的处理要求。
- [N5] Nutrient：[Licensing](https://www.nutrient.io/guides/ios/faq/licensing/)。按 bundle ID 年度订阅与组件授权；具体合同报价需另行确认。
- [R1] Apryse：[iOS PDF Viewer](https://docs.apryse.com/ios/viewer/viewer)。渲染、缓存、缩放、布局、搜索及 direct/serverless rendering。
- [R2] Apryse：[View mode](https://docs.apryse.com/ios/viewer/view-mode)。单页、连续、双页、适配及 reflow 模式。
- [R3] Apryse：[Add license key](https://docs.apryse.com/ios/learn-more/initialize)。初始化及生产商业 license key 要求。
- [R4] Apryse：[Optimizing PDF files for fast viewing](https://docs.apryse.com/ios/optimization/viewer-optimized)。预处理的 viewer-optimized PDF，不能等同于普通 PDF 的默认性能。
- [R5] Apryse：[Extract text](https://docs.apryse.com/ios/extraction/text-extract)。按页文字、坐标及文本结构提取。
