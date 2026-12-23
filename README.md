# TorrentSearch

iOS 种子搜索聚合工具（上游）：搜索 + 复制磁力，下载请使用 iTorrent 等客户端。

**状态：第一期功能与界面已完成**（需在 Xcode 编译；真实站源联调可后续进行）。

## 功能概览

- ZIP 站源模块导入 / 启用 / 禁用 / 删除 / 覆盖更新
- 规则引擎：HTML + JSON + Transform 管道
- 多源并发搜索、结果去重、一键复制磁力
- 源测试与可复制诊断日志
- 搜索历史（可关、可清空）
- 失败源详情、版本与 api 展示
- 隐私说明与免责声明

## 依赖（Xcode → SPM）

1. [ZIPFoundation](https://github.com/weichsel/ZIPFoundation)
2. [SwiftSoup](https://github.com/scinfu/SwiftSoup)

## 在 Xcode 中接入

1. 新建 iOS App（SwiftUI，建议 iOS 16+）
2. 将 `TorrentSearch/` 下全部源码加入 Target
3. SPM 添加上述依赖
4. 入口为 `TorrentSearchApp`
5. 真机运行或 Archive 导出 IPA 后自行签名侧载

## 文档

| 文件 | 说明 |
|------|------|
| `docs/站源模块规范_v1.md` | 站源 ZIP / 规则 / Transform（可单独分发） |
| `docs/开发文档.md` | 架构与安全约定 |
| `docs/CHANGELOG.md` | 版本记录 |
| `docs/example-module/` | 示例模块（需替换为真实公开站规则） |

## 安全摘要

- 默认仅 HTTPS + hosts 白名单
- 不上传搜索词；历史仅本机
- 不做模块加密、不做流量混淆

## 法律

请合法使用。完整免责声明见 App「我的」页。


## GitHub Actions 云端编译

仓库已包含：

- `project.yml`（[XcodeGen](https://github.com/yonaskolb/XcodeGen) 工程描述）
- `.github/workflows/ios-build.yml`

推送到 `main` 或在 Actions 里手动 **Run workflow** 后，会在 `macos-14` 上：

1. 安装 XcodeGen 并生成 `.xcodeproj`
2. 拉取 ZIPFoundation、SwiftSoup
3. **无签名** Release 构建
4. 打包 `TorrentSearch-unsigned.ipa` 作为 Artifact

在 Actions 运行记录中下载 **TorrentSearch-unsigned-ipa**，再用你自己的证书 / 侧载工具签名安装。

本地生成工程：

```bash
brew install xcodegen
xcodegen generate
open TorrentSearch.xcodeproj
```
