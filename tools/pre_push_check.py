#!/usr/bin/env python3
"""推送前强制检查：模块校验 + 代码检查 + bug 启发式扫描 + 版本检查。

四项全部通过退出码 0；任何 FAIL 阻止推送/构建。
用法：python3 tools/pre_push_check.py [--skip-network]
"""

import json
import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SRC = REPO / "TorrentSearch"

results = []


def check(name, ok, detail=""):
    mark = "PASS" if ok else "FAIL"
    warn = "WARN" if (not ok and detail.startswith("WARN:")) else mark
    print(f"[{warn}] {name}" + (f" — {detail}" if detail else ""))
    results.append((name, ok or detail.startswith("WARN:")))


def run(cmd, cwd=None):
    return subprocess.run(cmd, cwd=cwd or REPO, capture_output=True, text=True)


# ---------------------------------------------------------------- 1. 代码检查
def swift_files():
    return sorted(SRC.rglob("*.swift"))


def check_swift_syntax():
    try:
        import tree_sitter_swift  # noqa
        from tree_sitter import Language, Parser
    except ImportError:
        check("代码检查: Swift 语法（tree-sitter）", False,
              "WARN: tree_sitter_swift 未安装，跳过（CI 已含此检查）")
        return
    parser = Parser(Language(tree_sitter_swift.language()))
    bad = []
    for f in swift_files():
        tree = parser.parse(f.read_bytes())
        stack = [tree.root_node]
        while stack:
            n = stack.pop()
            if n.type == "ERROR" or n.is_missing:
                bad.append(f"{f.relative_to(REPO)}:{n.start_point[0]+1}")
            stack.extend(n.children)
    check(f"代码检查: Swift 语法（{len(swift_files())} 个文件）", not bad, "; ".join(bad[:8]))


def check_bug_patterns():
    """启发式 bug 扫描：报告可疑写法。强制解包/try! 为 FAIL 级别，其余 WARN。"""
    fail_items, warn_items = [], []
    patterns_fail = [
        (r"\btry!\s", "try! 强制解包（抛错即崩溃）"),
        (r"\bas!\s", "as! 强制转换（类型不符即崩溃）"),
    ]
    patterns_warn = [
        (r"//\s*(TODO|FIXME|HACK|XXX)\b", "未完成标记"),
        (r"^\s*print\(", "print 残留（发布版应使用日志开关）"),
    ]
    for f in swift_files():
        rel = f.relative_to(REPO)
        for i, line in enumerate(f.read_text(errors="replace").splitlines(), 1):
            for pat, label in patterns_fail:
                if re.search(pat, line):
                    fail_items.append(f"{rel}:{i} {label}")
            for pat, label in patterns_warn:
                if re.search(pat, line):
                    warn_items.append(f"{rel}:{i} {label}")
    check("bug 扫描: try!/as! 强制解包", not fail_items, "; ".join(fail_items[:8]))
    # NSJSONSerialization 对顶层 String/Number 抛 ObjC 异常，try? 无法捕获，必须避免
    json_risks = []
    for f in swift_files():
        text = f.read_text(errors="replace")
        if "JSONSerialization.data(withJSONObject" in text and ".fragmentsAllowed" not in text:
            json_risks.append(str(f.relative_to(REPO)))
    check("bug 扫描: NSJSONSerialization 顶层类型异常", not json_risks,
          "; ".join(json_risks[:8]))
    # WKWebView.evaluateJavaScript 不支持返回 Promise，async 脚本必须用 callAsyncJavaScript
    async_eval_risks = []
    for f in swift_files():
        text = f.read_text(errors="replace")
        if "async () =>" in text and "evaluateJavaScript" in text and "callAsyncJavaScript" not in text:
            async_eval_risks.append(str(f.relative_to(REPO)))
    check("bug 扫描: evaluateJavaScript 返回 Promise 风险", not async_eval_risks,
          "; ".join(async_eval_risks[:8]))
    check("bug 扫描: TODO/print 残留（警告级）", True,
          "WARN: " + "; ".join(warn_items[:8]) if warn_items else "无")


# ---------------------------------------------------------------- 2. 版本检查
def parse_project_version():
    text = (REPO / "project.yml").read_text()
    m_ver = re.search(r'MARKETING_VERSION:\s*"(\d+\.\d+\.\d+)"', text)
    m_build = re.search(r'CURRENT_PROJECT_VERSION:\s*"(\d+)"', text)
    return (m_ver.group(1) if m_ver else None,
            int(m_build.group(1)) if m_build else None)


def check_version():
    ver, build = parse_project_version()
    check("版本检查: project.yml 版本格式", ver is not None and build is not None,
          f"MARKETING_VERSION={ver} CURRENT_PROJECT_VERSION={build}")
    if ver is None or build is None:
        return

    # CI 环境检查的就是已推送代码，跳过与远端 main 的比较
    import os
    if os.environ.get("GITHUB_ACTIONS"):
        return

    # 与远端 main 比较：构建号必须严格递增，版本号不能回退
    run(["git", "fetch", "-q", "origin"])
    remote = run(["git", "show", "origin/main:project.yml"]).stdout
    local_text = (REPO / "project.yml").read_text()
    if remote.strip():
        # 仅当 project.yml 相对远端有变更时才要求构建号递增（文档/工具类提交不受限）
        version_changed = remote.strip() != local_text.strip()
        m_ver = re.search(r'MARKETING_VERSION:\s*"(\d+\.\d+\.\d+)"', remote)
        m_build = re.search(r'CURRENT_PROJECT_VERSION:\s*"(\d+)"', remote)
        if m_build:
            r_build = int(m_build.group(1))
            if version_changed:
                check("版本检查: 构建号递增", build > r_build,
                      f"本地 {build} vs 远端 main {r_build}")
            else:
                print(f"[SKIP] 版本检查: 构建号递增（project.yml 无变更，当前 {build}）")
        if m_ver:
            r_ver = m_ver.group(1)
            r_parts = [int(x) for x in r_ver.split(".")]
            l_parts = [int(x) for x in ver.split(".")]
            check("版本检查: 版本号不回退", l_parts >= r_parts,
                  f"本地 {ver} vs 远端 main {r_ver}")

    # 提交信息中的版本标注（若有）必须与 project.yml 一致
    msg = run(["git", "log", "-1", "--pretty=%B"]).stdout
    m = re.search(r"[(（]v?(\d+\.\d+\.\d+)[)）]", msg)
    if m:
        check("版本检查: 提交信息版本与 project.yml 一致", m.group(1) == ver,
              f"提交标注 {m.group(1)} vs project.yml {ver}")


# ---------------------------------------------------------------- 3. 模块检查
def check_modules():
    if not (Path(__file__).resolve().parent.parent / "Module").exists():
        print("[SKIP] 模块检查（Module 目录已迁移至 TorrentSearchModule 仓库）")
        return
    r = run([sys.executable, "tools/check_modules.py"])
    ok = r.returncode == 0
    tail = [l for l in r.stdout.splitlines() if l.startswith("[FAIL]")]
    check("模块检查: check_modules.py 全项通过", ok,
          "; ".join(tail[:5]) if tail else (r.stdout.splitlines()[-1] if r.stdout else r.stderr[-200:]))


# ---------------------------------------------------------------- 3.5 规范同步检查
SPEC_NAME = "站源模块规范_v2.md"
SPEC_REMOTE_URLS = [
    "https://raw.githubusercontent.com/ctrol/TorrentSearchModule/main/"
    + urllib.parse.quote(SPEC_NAME),
    "https://cdn.jsdelivr.net/gh/ctrol/TorrentSearchModule@main/"
    + urllib.parse.quote(SPEC_NAME),
]


def _spec_body(text: str) -> str:
    """去掉交叉引用声明块后比较正文，避免声明差异误报。"""
    return "\n".join(l for l in text.splitlines() if not l.startswith("> 📌")).strip()


def check_spec_sync(skip_network: bool):
    """站源模块规范双副本一致性：App docs/ 副本 vs TorrentSearchModule 权威版本。

    权威版本获取顺序：本地克隆目录 → GitHub raw → jsDelivr 镜像。
    内容不一致 → FAIL（阻断推送）；无法获取 → WARN（提醒人工确认）。
    """
    local = REPO / "docs" / SPEC_NAME
    if not local.exists():
        check("规范同步: docs 副本存在", False, "WARN: 文件缺失，跳过比对")
        return
    body = _spec_body(local.read_text())
    auth_text, src = None, ""
    for cand in (Path("/tmp/modrepo"), Path.home() / "TorrentSearchModule"):
        if (cand / SPEC_NAME).exists():
            auth_text, src = (cand / SPEC_NAME).read_text(), str(cand)
            break
    if auth_text is None and not skip_network:
        import os
        import urllib.request
        token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
        for url in SPEC_REMOTE_URLS:
            try:
                req = urllib.request.Request(url)
                if token:
                    req.add_header("Authorization", f"Bearer {token}")
                auth_text = urllib.request.urlopen(req, timeout=10).read().decode()
                src = url.split("/")[2]
                break
            except Exception:
                continue
    if auth_text is None:
        check("规范同步: 与权威版本一致", False,
              "WARN: 无法获取 TorrentSearchModule 的规范文件，请人工确认两边是否同步")
        return
    check(f"规范同步: 与权威版本一致（来源 {src}）", _spec_body(auth_text) == body,
          "" if _spec_body(auth_text) == body else "两边正文不一致，请先更新权威版本再同步副本")


# ---------------------------------------------------------------- 4. 功能一致性
def check_function_consistency():
    """关键 UI 引用与模型字段的存在性核对（防改 A 漏 B）。"""
    search = (SRC / "Views/Search/SearchView.swift").read_text()
    smodel = (SRC / "App/SearchModel.swift").read_text()
    search_all = search + smodel
    item = (SRC / "Models/TorrentItem.swift").read_text()
    svc = (SRC / "Services/SearchService.swift").read_text()
    loader = (SRC / "Engine/Loader/SourceModuleLoader.swift").read_text()
    resolver = (SRC / "Engine/Parser/MagnetResolver.swift").read_text()
    eng_src = (SRC / "Engine/Error/EngineError.swift").read_text()
    eng_cases = re.findall(
        r"^\s*case (\w+)", eng_src[:eng_src.index("var errorDescription")], re.M
    )
    checks = [
        ("TorrentItem.language", "var language: String?" in item or "language: String?" in item),
        ("TorrentItem.quality", "quality: String?" in item),
        ("SearchView.sourceFilter", "sourceFilter" in search_all),
        ("SearchView.languageFilter", "languageFilter" in search_all),
        ("SearchView.qualityFilter", "qualityFilter" in search_all),
        ("SearchModel 统一入口 start()", "func start(" in smodel and "SearchModel.shared" in search),
        ("RootTabView 统一消费路由请求", "searchModel.start" in (SRC / "App/RootTabView.swift").read_text()),
        ("SearchView 排序菜单", "ResultSort" in search_all),
        ("TorrentRow 徽章化", "metaChip" in search),
        ("magnetResolve: TorrentItem.resolveUrl", "resolveUrl" in item),
        ("magnetResolve: ListParser 渲染 resolveUrl", "resolveUrl" in (SRC / "Engine/Parser/ListParser.swift").read_text()),
        ("magnetResolve: ListParser 全链路签名一致",
            (SRC / "Engine/Parser/ListParser.swift").read_text().count("magnetResolve: SourceRule.MagnetResolveConfig") >= 4
            and "magnetResolve: magnetResolve" in (SRC / "Engine/Parser/ListParser.swift").read_text()),
        ("magnetResolve: SearchService 第三跳接入", "resolveMagnets" in svc and "MagnetResolveCache" in svc),
        ("magnetResolve: MagnetResolver 提取与缓存", "extractMagnet" in resolver and "MagnetResolveCache" in resolver),
        ("magnetResolve: SourceModuleLoader 校验", "magnetResolve" in loader),
        ("Toast 自动消失 + 点按关闭",
            "task(id: message)" in (SRC / "Utilities/Theme.swift").read_text()
            and "onTapGesture" in (SRC / "Utilities/Theme.swift").read_text()),
        ("首页取消感知（切页不弹错）",
            "Task.isCancelled" in (SRC / "Views/Home/HomeView.swift").read_text()
            and "Task.isCancelled" in (SRC / "Services/HomeService.swift").read_text()),
        ("CF 回退: WebViewFetcher 存在",
            "WebViewFetchQueue" in (SRC / "Engine/Network/WebViewFetcher.swift").read_text()),
        ("CF 回退: 403 挑战检测与回退",
            "looksLikeChallenge" in (SRC / "Engine/Network/SourceHTTPClient.swift").read_text()
            and "webFetchFallback" in (SRC / "Engine/Network/SourceHTTPClient.swift").read_text()),
        ("CF 回退: 会话 UA 存储",
            "userAgent(for" in (SRC / "Engine/Network/SourceSessionStore.swift").read_text()
            and "setUserAgent" in (SRC / "Engine/Network/SourceSessionStore.swift").read_text()),
        ("CF 回退: 登录捕获真实 UA",
            "navigator.userAgent" in (SRC / "Views/Sources/SourceLoginView.swift").read_text()),
        ("EngineError switch 全覆盖",
            all("case ." + c in eng_src for c in eng_cases)),
        ("WebView 加载器存活注册表",
            "static var active" in (SRC / "Engine/Network/WebViewFetcher.swift").read_text()
            and "Self.active.removeValue" in (SRC / "Engine/Network/WebViewFetcher.swift").read_text()),
        ("browserMode: 规则字段", "browserMode" in (SRC / "Models/SourceRule.swift").read_text()),
        ("browserMode: 常驻会话层",
            "final class BrowserSession" in (SRC / "Engine/Network/BrowserSession.swift").read_text()
            and "credentials: 'include'" in (SRC / "Engine/Network/BrowserSession.swift").read_text()),
        ("browserMode: AuthHandshake 路由",
            "shouldUseBrowserSession" in (SRC / "Engine/Auth/AuthHandshake.swift").read_text()),
        ("browserMode: 登录接管 WebView",
            "BrowserSession.shared.adopt" in (SRC / "Views/Sources/SourceLoginView.swift").read_text()),
        ("browserMode: 海报会话加载",
            "SessionPosterLoader.image" in (SRC / "Views/Home/HomeView.swift").read_text()),
        ("browserMode: 海报回退字段", "posterFallback" in (SRC / "Engine/Parser/HomeParser.swift").read_text()),
        ("browserMode: JS 字面量安全编码",
            "private func jsLiteral<T: Encodable>" in (SRC / "Engine/Network/BrowserSession.swift").read_text()
            and "JSONEncoder().encode" in (SRC / "Engine/Network/BrowserSession.swift").read_text()),
        ("browserMode: 异步 JS 使用 callAsyncJavaScript(.defaultClient) 与轮询兜底",
            "callAsyncJavaScript(" in (SRC / "Engine/Network/BrowserSession.swift").read_text()
            and "in: .defaultClient" in (SRC / "Engine/Network/BrowserSession.swift").read_text()
            and "window.\\(slot)" in (SRC / "Engine/Network/BrowserSession.swift").read_text()),
        ("browserMode: WebView 请求串行门闩与站点根路径",
            "BrowserFetchGate" in (SRC / "Engine/Network/BrowserSession.swift").read_text()
            and "Self.origin(of: baseURL)" in (SRC / "Engine/Network/BrowserSession.swift").read_text()),
        ("browserMode: 详情失败兜底与 302 磁力提取",
            "expanded.isEmpty ? cards : expanded" in (SRC / "Services/SearchService.swift").read_text()
            and "finalURL.lowercased().hasPrefix(\"magnet:\")" in (SRC / "Services/SearchService.swift").read_text()),
        ("list.itemHrefPattern: SourceRule 字段",
            "itemHrefPattern" in (SRC / "Models/SourceRule.swift").read_text()),
        ("list.itemHrefPattern: ListParser 整串正则过滤",
            "hrefRegex" in (SRC / "Engine/Parser/ListParser.swift").read_text()
            and "match.range.length == nsHref.length" in (SRC / "Engine/Parser/ListParser.swift").read_text()),
        ("首页排版: 单分类自动网格与布局切换",
            "prefersGrid" in (SRC / "Views/Home/HomeView.swift").read_text()
            and "LazyVGrid" in (SRC / "Views/Home/HomeView.swift").read_text()
            and "home.layoutMode" in (SRC / "Views/Home/HomeView.swift").read_text()),
        ("list.itemContainsSelector: 字段与候选节点过滤",
            "itemContainsSelector" in (SRC / "Models/SourceRule.swift").read_text()
            and "itemContainsSelector" in (SRC / "Engine/Parser/ListParser.swift").read_text()),
        ("磁力后台渐进补全与点击即时解析",
            "resolveMagnetsMap" in (SRC / "Services/SearchService.swift").read_text()
            and "resolveMagnetsInBackground" in (SRC / "App/SearchModel.swift").read_text()
            and "resolveMagnetNow" in (SRC / "App/SearchModel.swift").read_text()
            and "获取磁力" in (SRC / "Views/Search/SearchView.swift").read_text()),
        ("MagnetResolver 支持 const/var data",
            "(?:const|var)" in (SRC / "Engine/Parser/MagnetResolver.swift").read_text()),
    ]
    for name, ok in checks:
        check(f"功能一致性: {name}", ok)


def main():
    skip_network = "--skip-network" in sys.argv
    check_swift_syntax()
    check_bug_patterns()
    check_version()
    check_function_consistency()
    if not skip_network:
        check_modules()
    else:
        print("[SKIP] 模块检查（--skip-network）")
    check_spec_sync(skip_network)
    print()
    failed = [n for n, ok in results if not ok]
    if failed:
        print(f"共 {len(failed)} 项失败，禁止推送：")
        for f in failed:
            print("  -", f)
        sys.exit(1)
    print("推送前检查全部通过 ✔")


if __name__ == "__main__":
    main()
