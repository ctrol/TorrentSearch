## 1.4.0

- 规则引擎：新增 `detail.magnetResolve` 磁力中转页第三跳解析（App 1.4.0+）
  - 条目声明 `urlField` / `urlTemplate` 渲染中转页地址，抓取后按 `pattern` 提取第 1 捕获组，
    `encoding=base64`（默认，自动补 padding）或 `plain`，回退支持明文 `magnet:` 链接
  - 分批并发（4）+ 7 天内存缓存（上限 4096 条），单条失败不影响其他结果
  - 导入校验：urlTemplate/urlField 至少其一、正则合法、encoding 与 maxItems 范围检查
- HTML 取值：`attr: "title"` 为空时自动回退元素文本（SeedHub 等站点部分条目无 title 属性，避免整条丢失）

## 1.1.9

- 搜索：语言 / 清晰度筛选（规则字段 `language`、`quality`/`resolution`；无字段时从标题推断）
- 首页：搜索框可直接输入并搜索，结果跳转搜索页
- 复制磁力：成功态、更明确提示、尝试唤起系统可处理 magnet 的 App

# 更新记录

## 1.0.0（第一期完成态）

### 功能
- ZIP 站源导入 / 启用 / 禁用 / 删除 / 同 id 覆盖更新
- HTML + JSON 规则解析与 Transform 管道
- 多源并发搜索、结果去重、一键复制磁力
- 源测试页（完整诊断日志可复制）
- 搜索历史（可关、可清空、可点选）
- 失败源汇总与诊断复制
- 版本 / api 展示、隐私与免责声明

### 界面
- 搜索页卡片式结果、状态条、Toast、历史与错误 Sheet
- 源管理空状态引导、测试 Sheet
- 我的页概览与分步使用提示

### 安全
- 强制 HTTPS、hosts 白名单
- 不上传搜索词；历史仅本机

### 修复与加固
- 移除无用 Compression 导入
- TorrentItem 稳定 id，列表去重
- 规则加载失败计入失败源
- 搜索任务可取消（连续搜索）
- 导入 ZIP 安全作用域资源访问
- 触觉反馈（复制成功）
