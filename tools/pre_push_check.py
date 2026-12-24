#!/usr/bin/env python3
"""推送前强制检查：模块校验 + 代码检查 + bug 启发式扫描 + 版本检查。

四项全部通过退出码 0；任何 FAIL 阻止推送/构建。
用法：python3 tools/pre_push_check.py [--skip-network]
"""

import json
import re
import subprocess
import sys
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
    if remote.strip():
        m_ver = re.search(r'MARKETING_VERSION:\s*"(\d+\.\d+\.\d+)"', remote)
        m_build = re.search(r'CURRENT_PROJECT_VERSION:\s*"(\d+)"', remote)
        if m_build:
            r_build = int(m_build.group(1))
            check("版本检查: 构建号递增", build > r_build,
                  f"本地 {build} vs 远端 main {r_build}")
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


# ---------------------------------------------------------------- 4. 功能一致性
def check_function_consistency():
    """关键 UI 引用与模型字段的存在性核对（防改 A 漏 B）。"""
    search = (SRC / "Views/Search/SearchView.swift").read_text()
    smodel = (SRC / "App/SearchModel.swift").read_text()
    search_all = search + smodel
    item = (SRC / "Models/TorrentItem.swift").read_text()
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
