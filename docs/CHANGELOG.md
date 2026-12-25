## 1.5.0

- 修复：搜索结果有资源但全部「无磁力链接」
  - 根因：SeedHub 详情页混合了两种 `/link_start/` 跳转——磁力资源为 `?seed_id=数字`，网盘资源为 `?redirect_to=pan_id_...`；
    原规则未区分二者，且 `MagnetResolver` 只匹配 `const data`，不兼容 `var data`
  - 新增 `list.itemContainsSelector`（候选节点内部必须包含指定 CSS 选择器），SeedHub 1.2.3 精确筛选
    `a[href*='/link_start/?seed_id=']` 磁力条目；`MagnetResolver` 兼容 `const|var data`
- 优化：搜索耗时过长
  - 根因：磁力第三跳在 `BrowserFetchGate` 串行门闩下阻塞搜索首屏（4 详情 + 16 中转 ≈ 20 次串行请求）
  - 现改为**结果先出、磁力后台渐进补全**：搜索仅抓搜索页与详情页，结果立即展示；
    后台分批解析磁力并热更新列表，顶部显示「磁力补全中 N」；点击「获取磁力」可即时解析单条
  - 配套 SeedHub 1.2.3：`detail.maxItems` 降至 3、后台磁力解析上限 16；规范文档双仓库同步

## 1.4.9

- 修复：SeedHub 搜索结果错误地抓到「电影 / 动漫 / 剧集」等分类信息，而非影片
  - 根因：分类导航链接与影片详情同在 `/movies/` 路径下，原选择器 `a[href*='/movies/']` 将导航一并匹配（共 78 条分类卡片）
  - 现为 `list` / `detail.list` 新增 `itemHrefPattern`（对候选节点 `href` 做整串正则匹配）；
    配套 SeedHub 1.2.2 声明 `"^/movies/\\d+/?$"`，只保留 `/movies/纯数字/` 影片详情，并把详情标题选择器精确为 `a[href*='/link_start/']`
  - `站源模块规范_v2.md` 双仓库同步补充该字段说明
- 优化：首页只有一个分类时改用三列网格铺满屏幕，不再只有一行海报、下方大片留白
  - 右上角新增排版菜单，可在「自动（单分类网格）/ 三列网格 / 横向滑条」间切换并持久化

## 1.4.8

- 修复：首页海报已正常，但搜索耗时很久且返回 0 条结果
  - 根因一：常驻 WebView 被多个详情/磁力请求并发调用，403 时的 `warmUp()` 导航会打断进行中的 JS fetch，
    导致批量请求连锁失败；且 `baseURL` 带 `{query}` 模板，warmUp 会加载无效地址
  - 现新增 `BrowserFetchGate` 串行门闩，保证同一时刻只有一个浏览器请求；warmUp 统一导航到站点根路径
  - 根因二：详情/磁力全部失败时直接返回空列表，界面只显示「0 条结果」
  - 现改为保留影片卡片作为兜底；磁力中转页 302 直达 `magnet:` 时也从最终 URL 提取磁力
  - 配套 SeedHub 模块 1.2.1：按站点真实 DOM 修正搜索路径 `/s/{query}/`、详情 `.seeds li`、
    并行直链 `magnet` 字段与 `/link_start/` 中转；并发上限下调至 4+4

## 1.4.7

- 修复：SeedHub 搜索/首页失败「浏览器请求返回无法解析」（`webFetchFailed`）
  - 根因：`callAsyncJavaScript` 在 `.page` 内容世界执行时受站点 CSP（`script-src` 无 `unsafe-eval`）
    影响，返回 nil/非字符串，导致 JSON 解析失败
  - 现改用 `.client` 内容世界避免页面 CSP 与脚本冲突；并新增**轮询兜底**：
    若 `callAsyncJavaScript` 无结果，用 `evaluateJavaScript` 启动异步 fetch（脚本只返回 "ok"），
    由 Swift 轮询页面全局槽位取回结果，彻底绕开 Promise 返回值与 CSP 限制
  - 同步修复海报直连回退的 `Referer`：应指向来源站点（如 `https://seedog.cc/`）而非图片域名自身
  - 推送前检查新增 `.client` 与轮询兜底一致性检查

## 1.4.6

- 修复：SeedHub 搜索/首页失败「安全连接失败 · sslError 执行 JavaScript 返回结果的类型不受支持」
  - 根因：常驻 WebView 会话层用 `evaluateJavaScript` 执行 `(async () => ...)()`，其返回值为 Promise；
    WKWebView 不支持 Promise 作为脚本结果，抛 `WKErrorJavaScriptResultTypeIsUnsupported`
    （Swift `try?` 之外的错误经 URL 层包装成 `sslError`，显示为「安全连接失败」）
  - 现改用 iOS 14+ `callAsyncJavaScript(..., in: .page)` 执行异步函数体并等待 Promise，
    同时将浏览器脚本错误归类为 `webFetchFailed` 而非 `sslError`
  - 推送前检查新增「evaluateJavaScript 返回 Promise 风险」阻断项

## 1.4.5

- 修复：启动即崩溃（`NSJSONSerialization dataWithJSONObject: Invalid top-level type in JSON write`）
  - 根因：常驻 WebView 会话层在拼接 JS 参数时，把顶层 Swift String 交给 `NSJSONSerialization`，
    抛出 Objective-C 异常（Swift `try?` 无法捕获），首页首次通过浏览器会话请求即触发崩溃
  - 现改用 `JSONEncoder` 泛型编码生成 JS 字面量，支持顶层 String / Dictionary，且不会抛 ObjC 异常
  - 推送前检查新增对应阻断规则，防止回归

## 1.4.4

- 架构升级：新增 `browserMode` 常驻 WebView 浏览器会话层（App 1.4.4+）
  - 登录验证通过后接管 WKWebView 作为常驻引擎；首页/搜索/详情/磁力/海报全部在页面上下文执行 JS fetch，
    继承真实 UA、Cookie、TLS 指纹与 Referer，根治 Cloudflare 对 URLSession 的 403 拦截
  - api=2 且「需要登录、无 PoW 握手」的站点自动启用（如 SeedHub），也可由规则显式声明
  - 首页海报支持 `posterFallback`（data-src 缺失回退 src），图片加载走会话层（带 Cookie/Referer）
  - 首页卡片点击搜索自动去掉英文副标题，提升中文站搜索命中率
- 规范文档新增 §2.6 browserMode（双仓库同步）

## 1.4.3

- 修复：首页/源测试无限转圈——WebView 回退的页面加载器在 start() 返回后被提前释放
  （WKWebView 对 delegate 弱引用），continuation 永不恢复导致请求链路永久挂起。
  现用静态注册表保证加载器存活至完成，finish 时移除

## 1.4.2

- 修复：Cloudflare 站点（SeedHub 等）保存登录后仍 HTTP 403
  - 根因一：`cf_clearance` 绑定 User-Agent——登录 WebView 的真实 UA 与请求硬编码 UA 不一致。
    现在登录时捕获真实 UA 并随会话持久化，api=2 请求统一复用
  - 根因二：部分挑战策略校验 TLS 指纹，URLSession 无法通过。新增 403 挑战回退：
    检测到 `cf-mitigated: challenge`/挑战页特征时，自动用离屏 WKWebView（真浏览器引擎）
    加载页面并回收 Cookie 与 UA，挑战自动通过
- 登录页文案：明确「无需账号也可通过 Cloudflare 验证」场景

## 1.4.1

- 修复：首页 toast 提示不会自动消失、无法关闭 → 现在显示 6 秒后自动消失，点按可立即关闭
- 修复：首页加载中途切换页面（任务被取消）不再弹出错误提示，不再空转重试
- 说明：SeedHub 模块 1.1.1 同步发布——搜索/详情/磁力请求统一改用规范域名 seedog.cc，
  修复 sidhub.cc 301 跳转后 `cf_clearance` Cookie 域名不匹配导致的 HTTP 403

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
