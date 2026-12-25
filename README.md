# TorrentSearch

iOS 种子搜索聚合工具：**多源聚合搜索 + 一键复制磁力**，下载交给 iTorrent 等客户端。当前版本 **1.5.0 (build 26)**，最低 iOS 17.0。

App 本身**不内置任何具体站点**；站源以 ZIP 模块形式独立分发，权威模块库位于 [ctrol/TorrentSearchModule](https://github.com/ctrol/TorrentSearchModule)。

## 功能概览

- **首页推荐**：按模块声明拉取各站推荐/最新影视与海报；单分类自动三列网格，支持手动切换「自动 / 三列网格 / 横向滑条」排版；点击海报清洗副标题后发起搜索。
- **多源搜索**：HTML / JSON / Transform 规则引擎，多源并发、结果去重、来源/清晰度/语言/排序筛选；搜索状态由 App 级 `SearchModel` 统一管理，规避 TabView 懒加载时序问题。
- **磁力渐进补全**：搜索首屏只抓搜索页与详情页，结果立即展示；磁力中转页（第三跳）在后台分批解析并热更新列表，顶部显示「磁力补全中 N」；未解析条目可点「获取磁力」即时解析单条。解析结果缓存 7 天。
- **站点会话能力**：`api=2` 支持声明式 RSW PoW 握手、WKWebView 站点登录、多域名镜像故障转移；`browserMode` 常驻 WebView 浏览器会话层通过 `WKContentWorld.defaultClient` + 轮询兜底 + 串行门闩应对 Cloudflare JS 挑战，海报走 `SessionPosterLoader` 复用会话 Cookie/Referer。
- **源管理**：ZIP 导入 / 启用 / 禁用 / 删除 / 覆盖更新、在线模块库安装与更新、站点登录、源测试与可复制诊断日志、失败源详情与 api/版本展示。
- **「我的」页**：缓存管理（搜索缓存、详情海报缓存、磁力解析缓存）、搜索历史开关与清空、隐私说明与免责声明。

## 工程结构

```text
project.yml                         # XcodeGen 工程描述（版本、SPM 依赖、部署目标）
.github/workflows/ios-build.yml     # CI：预检查 + 无签名 Release 构建 + IPA Artifact
tools/pre_push_check.py             # 推送前阻断检查（功能/代码/bug/版本/规范同步）
docs/                               # 模块规范 v1/v2 副本、开发文档、CHANGELOG、示例模块
TorrentSearch/
├── App/                            # 入口、路由、SearchModel（唯一搜索状态）
├── Models/                         # SourceManifest / SourceRule / InstalledSource / TorrentItem
├── Engine/
│   ├── Loader/                     # ZIP 解包、manifest/rule 校验
│   ├── Auth/                       # PoW 求解、握手编排、URL 解析
│   ├── Network/                    # HTTP 客户端、会话存储、常驻 WebView、403 回退
│   ├── Parser/                     # 首页/列表解析、磁力中转解析
│   ├── Transform/                  # Transform 管道（trim、toAbsolute、magnetNormalize 等）
│   └── Error/                      # 统一错误码与可复制诊断信息
├── Services/                       # SearchService / HomeService / OnlineModuleService
├── Storage/                        # SourceStore / SettingsStore
├── Utilities/                      # Keychain、剪贴板、主题与 Toast、会话海报加载器
├── Views/                          # Home / Search / Sources / Settings
└── Resources/                      # Info.plist、AppIcon
```

## 依赖与构建

SPM 依赖（由 `project.yml` 声明，XcodeGen 自动生成工程）：

- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) — 模块 ZIP 解包
- [SwiftSoup](https://github.com/scinfu/SwiftSoup) — HTML/CSS 选择器解析
- [BigInt](https://github.com/attaswift/BigInt) — RSW PoW 大整数运算

### 云端构建（推荐）

推送到 `main` 或在 Actions 手动 **Run workflow** 后，CI 在 `macos-15-intel` Runner 上执行：

1. 安装依赖并运行 `tools/pre_push_check.py`（阻断式检查）
2. 下载 XcodeGen 2.49.1 预编译二进制并生成 `.xcodeproj`
3. 解析 SPM 依赖，无签名 Release 构建（`generic/platform=iOS`）
4. 打包并上传 `TorrentSearch-unsigned-ipa`（保留 14 天）与构建日志（失败时）

下载 Artifact `TorrentSearch-unsigned.ipa` 后自行签名侧载；如需签名构建，workflow 末尾附有 Secrets 配置说明。

### 本地构建

```bash
brew install xcodegen
xcodegen generate
open TorrentSearch.xcodeproj
```

## 推送前检查体系

每次推送前必须运行 `python3 tools/pre_push_check.py`（CI 也会执行），覆盖四类阻断检查：

| 类别 | 内容 |
|---|---|
| 功能检查 | 关键 UI 引用、模型字段、Tool/Parser 签名一致性、browserMode 与首页排版等能力开关 |
| 代码检查 | Swift 语法（tree-sitter）、规范文档双仓库同步、EngineError switch 全覆盖 |
| Bug 扫描 | `try!` / `as!` 强制解包、TODO/print 残留（警告级）、`NSJSONSerialization` 顶层类型异常风险、`evaluateJavaScript` 返回 Promise 风险 |
| 版本检查 | `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` 格式、相对上一提交不回退 |

站源模块侧的校验由 [TorrentSearchModule](https://github.com/ctrol/TorrentSearchModule) 的 `tools/check_modules.py` 与对应 CI 负责。

## 站源模块与版本兼容

模块规范权威版本维护在 [TorrentSearchModule/站源模块规范_v2.md](https://github.com/ctrol/TorrentSearchModule/blob/main/站源模块规范_v2.md)，本仓库 `docs/站源模块规范_v2.md` 为同步副本。

| App 版本 | 模块可依赖能力 |
|---|---|
| 1.1.3 | 在线模块库（双镜像 + SHA-256） |
| 1.1.4 | `api=2` PoW 握手、登录会话、镜像故障转移、`home` 推荐 |
| 1.1.7 | `home` HTML 栏目 |
| 1.3.0 | `posterDetail` 详情页抓海报、缓存管理 |
| 1.4.0 | `magnetResolve` 第三跳解析 |
| 1.4.4 ~ 1.4.8 | `browserMode` 常驻 WebView、`posterFallback`、`.defaultClient` + 轮询兜底、串行门闩、302 磁力提取 |
| 1.4.9 | `itemHrefPattern` 链接正则过滤、首页单分类网格 |
| 1.5.0 | `itemContainsSelector` 条目过滤、搜索结果与磁力解析解耦（后台渐进补全） |

## 文档导航

| 文件 | 说明 |
|---|---|
| [`docs/站源模块规范_v2.md`](docs/站源模块规范_v2.md) | 模块规范同步副本（权威版在模块仓库） |
| [`docs/站源模块规范_v1.md`](docs/站源模块规范_v1.md) | 基础 ZIP / 规则 / Transform 规范 |
| [`docs/开发文档.md`](docs/开发文档.md) | 架构、安全约定与开发流程 |
| [`docs/CHANGELOG.md`](docs/CHANGELOG.md) | 完整版本记录 |
| `docs/example-module/` | 示例模块（仅结构参考，不含真实站规则） |

## 安全与隐私

- 默认仅 HTTPS，并严格限制在 `manifest.hosts` 白名单内（海报图床除外）；`browserMode` 仅改变请求执行层，不放宽安全边界。
- 搜索词与行为数据**不上传**；搜索历史仅存本机，可关闭或清空。
- 站点 Cookie 按源隔离持久化在 Keychain（`WhenUnlockedThisDeviceOnly`），删除模块时清除对应会话；不保存账号密码。
- 模块不执行代码、不做 ZIP 加密、不做流量混淆。

## 法律

本应用仅为技术工具，提供搜索结果展示与磁力链接复制，不提供下载、存储或传播内容的服务，也不运营任何资源站点。请遵守所在地区法律法规，仅用于合法目的。完整免责声明见 App「我的」页。
