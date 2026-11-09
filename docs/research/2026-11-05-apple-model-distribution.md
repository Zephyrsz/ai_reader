# iOS 离线语音模型分发：Apple 托管与自托管

核查日期：2026-11-05。来源为 Apple 当前官方文档、App Store Connect 帮助和 WWDC25 原始演讲。API 可用版本同时核对了 Apple 文档的结构化数据；这是当前文档快照，不代表历史版本文档。

## 结论

**Apple 可以替开发者托管可下载的机器学习模型，但新的 Apple-Hosted Background Assets 要求 iOS 26+。普通 Background Assets 在 iOS 16+ 就存在，却不等于 Apple 免费托管：早期接口的资源来自开发者自己的服务器或 CDN。** 本项目仍支持 iOS 17，因此不能仅依靠新托管服务为全部用户提供下载。[1][2][3]

若优先保持 iOS 17 支持、离线可用和最低运维成本，近期可保留核心词典与默认模型在安装包内；可选声音若要在所有受支持系统上按需下载，需要一个自有或第三方静态文件托管地址。可以使用 URLSession 或低层 Background Assets 下载；后者解决后台下载时机，**不替开发者提供文件服务器**。iOS 26+ 的 Apple 托管可以作为后续分支，或在提高最低系统版本后统一采用。[1][2][3][8]

## 方案比较

| 方案 | iOS 可用范围 | 文件由谁提供 | 模型能否独立更新 | 设备存储行为 |
|---|---|---|---|---|
| 安装包内资源 | 本项目 iOS 17+ | 随 App Store 安装包分发 | 必须更新应用 | 随应用安装保留 |
| 自托管 + URLSession | 可覆盖本项目 iOS 17+ | 开发者选择的服务器/CDN/对象存储 | 可以；需自行设计版本与兼容性 | 由应用选择目录；Caches/tmp 可被清理 |
| 低层 Background Assets | 框架 iOS 16+ | 开发者自己的服务器/CDN | 可以 | 下载后的文件管理由应用实现 |
| Managed + Apple-Hosted Background Assets | iOS 26+ | Apple，面向 TestFlight/App Store | 可以，资源包单独上传和审核 | 应用仍安装时，系统不会自动移除已下载包；应用负责主动释放 |
| On-Demand Resources（ODR） | iOS 9+；当前官方标注 iOS 27 起弃用 | App Store，也有历史自托管能力 | 资源与应用构建绑定，不适合独立更新 | 请求结束后可被系统回收；保留优先级不是永久保留保证 |

依据：[1]–[3]、[6]–[9]。本次没有将 ODR 作为新功能首选：当前官方已明确计划在未来系统移除支持，具体移除版本未公布。[6]

## Apple 托管的已核实限制与费用边界

- **包含在 Apple Developer Program 会员权益内，最多 200 GB 压缩资源。** 官方明确列举可托管 `machine learning models`，也包括纹理、Metal shader libraries、视频等；不是仅供游戏使用。[3][9]
- **每个 app record 最多 200 个资源包，总额度 200 GB，应用的各平台共用。** 额度并非简单累计全部历史上传文件：每个包先取所有仍符合测试/提交条件的版本中的最大体积，再对包求和。例：A 包版本为 4 GB 与 2 GB，B 包为 1 GB，则计 5 GB。[4]
- 达到总额度的 80% 会通知；归档资源包可释放额度，但会移除该包的全部版本，包括 TestFlight 或 App Store 正在使用的版本，应谨慎操作。[4]
- **本次查阅的官方页面未公布按 GB 收取的流量费、月度下载流量配额、请求次数额度或 SLA。** 因此可以说“托管容量包含在会员里”，不能据此承诺“流量无限”“任何规模均永久免费”或固定下载速度。200 GB 是资源容量额度，不是每月流量额度。[3][4][9]
- 支持 App Store/TestFlight 分发的应用，所有列出的平台中不包括 watchOS；并非可将资源 URL 当作任意客户端通用 CDN 使用。[3]

## 更新和审核

资源包版本不绑定某一个应用构建，可以单独上传。首次应用尚未获批时，资源包应与首个应用版本一起提交；应用已获批后可以只提交资源包。新应用版本必须依赖新包时，应一起提交。一次提交最多包含 10 个不同的包，每包一个版本。[5][9]

外部 TestFlight 测试及 App Store 分发前，资源包都需要审核。App Store 批准后，新资源包版本会自动向全部 App Store 用户开放并替代旧版本；应用各版本应保持兼容，不能假定“新模型只给新应用”。设备何时后台下载不等同于审核批准时间，使用前仍应调用可用性检查/确保下载接口。[3][5][9]

三种下载策略为 essential、prefetch、on-demand。Essential 会加入安装下载流程；prefetch 可在安装完成后继续下载；on-demand 由应用请求。即便 essential，官方也提示网络中断等异常会导致资源未就绪，不能省去运行时检查。[3][10]

## 模型数据与下载代码的边界

App Review 2.5.2 禁止下载、安装或执行会引入或改变应用功能的代码；2.3.1 要求新增功能和产品变化清楚写入审核说明并可供审核。[11]

**下载模型数据本身不是一概禁止的行为**：Apple 的托管文档明确列出 machine learning models，Core ML 也官方支持下载模型、设备端编译和网络更新，以减小初始安装体积。[3][8] Core ML 文章不是 VOICEVOX `.vvm` 的专门审核承诺，但证明“模型必须全部随安装包附带”的说法不成立。

对本项目的建议是将语音推理引擎、调用逻辑和已有功能随应用发布，将 `.vvm` 作为模型数据更新；下载包应有明确格式、完整性校验、兼容版本和失败回退。不要将“支持模型下载”推导为允许任意原生动态库或脚本绕过审核。最终仍需满足具体审核、声音/角色及模型分发许可；本笔记没有审计 VOICEVOX 各声音授权。

## 对本仓库的适用建议

主任务的本地检查发现：目前语音资源约 270.42 MiB，其中词典 102.33 MiB，`0.vvm` 55.52 MiB，`1.vvm` 56.72 MiB，`8.vvm` 55.51 MiB，声明文件约 0.34 MiB。`0.vvm` 同时包含 metan 与 tsumugi。保留词典、`0.vvm` 与声明文件约为 158 MiB 资源，可提供默认离线声音；其余两个包可作为可选下载。此数值为本地文件大小，不是最终 App Store 压缩下载大小。

这不能仅通过移动文件完成：当前实现要求全部三个 VVM、校验整体 manifest、只从 bundle 取路径，并使用固定 `SpeechVoice` 枚举。改为可选下载应拆开“核心资源就绪”和“某声音模型已安装”，设计每包版本与哈希、下载状态、可删除入口，以及模型缺失时的提示/回退。上述为主任务本地检查与架构建议，不是 Apple 平台要求。

自管理下载若承诺用户“下载后可离线使用”，建议放在 Application Support 等适合长期保留的位置，并设置 `isExcludedFromBackup` 避免占用 iCloud 备份；不要仅放在可清理的 Caches/tmp。Apple 的备份文档明确把用户期待离线可用的下载内容与可随时丢弃的缓存区分开来。[8][12] 新 Managed Background Assets 的“不自动移除资源包”规则则来自它自己的官方文档，不能与旧 ODR 的清理规则混淆。[3][7]

## 官方来源

1. Background Assets 框架（概览、低层自管理、ODR 迁移；文档 metadata 标明 iOS 16.0）：https://developer.apple.com/documentation/backgroundassets
2. Overview of Apple-hosted asset packs（Managed iOS 26+）：https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs
3. Downloading Apple-hosted asset packs（会员权益、模型类型、下载策略、设备保留）：https://developer.apple.com/documentation/backgroundassets/downloading-apple-hosted-asset-packs
4. Apple-hosted asset pack size limits（200 GB、200 包、额度算法）：https://developer.apple.com/help/app-store-connect/reference/app-uploads/apple-hosted-asset-pack-size-limits
5. Submit Apple-hosted asset packs（审核与独立提交）：https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-apple-hosted-asset-packs
6. On-Demand Resources size limits（iOS 27 弃用，未来移除；iOS 17 旧限额为单包 512 MB、托管合计 20 GB）：https://developer.apple.com/help/app-store-connect/reference/app-uploads/on-demand-resources-size-limits
7. NSBundleResourceRequest（请求期间保护；结束访问后可回收；iOS 9 引入、iOS 27 弃用）：https://developer.apple.com/documentation/foundation/nsbundleresourcerequest
8. Downloading and Compiling a Model on the User’s Device：https://developer.apple.com/documentation/coreml/downloading-and-compiling-a-model-on-the-user-s-device
9. WWDC25 — Discover Apple-Hosted Background Assets（官方逐字稿，旧 ODR 更新绑定、200 GB 会员权益、资源包版本与应用版本的关系）：https://developer.apple.com/videos/play/wwdc2025/325/
10. Creating managed asset packs：https://developer.apple.com/documentation/backgroundassets/creating-managed-asset-packs
11. App Review Guidelines（2.5.2、2.3.1）：https://developer.apple.com/app-store/review/guidelines/
12. Optimizing your app’s data for iCloud backup：https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup

核查方法：上述在线页面直接读取；DocC 文档读取 Apple 同源 `/tutorials/data/documentation/…json` 数据核实正文和平台版本。备份文档 [12] 由主任务独立核实。未找到或未公开的商业限制已明确标为未知，未用第三方文章推定。
