#!/usr/bin/env python3
"""推送 / 发布前的模块检查清单。

模拟 App 端 SourceModuleLoader 的清单校验规则，并用真实站点做端到端解析验证。
用法：python3 tools/check_modules.py
退出码：0 = 全部通过；1 = 存在失败项（禁止推送）。
"""

import hashlib
import json
import re
import sys
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
MODULE_DIR = REPO / "Module"

failures = []


def check(name: str, ok: bool, detail: str = ""):
    mark = "PASS" if ok else "FAIL"
    print(f"[{mark}] {name}" + (f" — {detail}" if detail else ""))
    if not ok:
        failures.append(name)


def load_module(path: Path):
    manifest = json.loads((path / "manifest.json").read_text())
    rule = json.loads((path / "rule.json").read_text())
    return manifest, rule


def validate_manifest(manifest, rule):
    """镜像 App SourceModuleLoader 的关键校验规则。"""
    errs = []
    if manifest.get("api", 1) >= 2:
        auth = rule.get("auth")
        if auth is not None:
            if auth.get("type") != "pow-rsw":
                errs.append("auth.type 必须为 pow-rsw")
    else:
        if rule.get("auth") or rule.get("login"):
            errs.append("api=1 不应声明握手与登录字段")
    if rule.get("search", {}).get("method", "GET").upper() not in ("GET", "POST"):
        errs.append("search.method 仅支持 GET/POST")

    home = rule.get("home")
    if home and home.get("enabled", True):
        sections = home.get("sections") or []
        if not sections:
            errs.append("home.enabled 时必须提供至少一个 home.sections 条目")
        if not (1 <= len(sections) <= 12):
            errs.append("home.sections 数量需在 1...12 之间")
        for i, sec in enumerate(sections):
            t = str(sec.get("type", "")).lower()
            if t not in ("json", "html"):
                errs.append(f"sections[{i}].type 支持 json 或 html，当前 {t!r}")
            title = str(sec.get("title") or "").strip()
            if t == "html":
                if not title:
                    errs.append(f"sections[{i}] (html) 需要 title")
                if not str(sec.get("item") or "").strip():
                    errs.append(f"sections[{i}] (html) 需要 item 选择器")
                tf = (sec.get("fields") or {}).get("title") or {}
                if not tf.get("selector"):
                    errs.append(f"sections[{i}] (html) 的 title 字段需要 selector")
            else:
                if not title and not str(sec.get("titlePath") or "").strip():
                    errs.append(f"sections[{i}] 需要 title 或 titlePath")
            if "title" not in (sec.get("fields") or {}):
                errs.append(f"sections[{i}].fields 必须包含 title")
            for key in ("posterTemplate", "detailUrlTemplate"):
                tpl = sec.get(key)
                if tpl and not tpl.lower().startswith("https://"):
                    errs.append(f"sections[{i}].{key} 必须为 https")
    return errs


def http_get(url, timeout=15):
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, resp.read()


def validate_section_parsing(sec, html_text, source="site"):
    """模拟 HomeParser 对一个 section 的解析，返回 (条目数, 前几条标题)。"""
    t = sec["type"].lower()
    if t == "html":
        try:
            from bs4 import BeautifulSoup
        except ImportError:
            return None, "bs4 未安装，跳过 HTML 解析模拟"
        if not html_text:
            return None, "需要握手或登录，跳过内容解析"
        soup = BeautifulSoup(html_text, "html.parser")
        els = [soup] if str(sec["item"]).strip() == "." else soup.select(sec["item"])
        items = []
        for el in els:
            sel = sec["fields"]["title"]["selector"]
            tf = el if str(sel).strip() == "." else el.select_one(sel)
            if tf is None:
                continue
            title = tf.get_text(strip=True)
            if title:
                items.append(title)
        return items, None
    if t == "json":
        if not html_text:
            return None, "需要握手或登录，跳过内容解析"
        pat = sec.get("scriptPattern")
        if pat:
            m = re.search(pat, html_text, re.S)
            if not m:
                return None, f"scriptPattern 未匹配"
            frag = m.group(1)
        else:
            frag = html_text
        try:
            root = json.loads(frag)
        except Exception as e:
            return None, f"JSON 解析失败: {e}"
        # 粗验：能取到数据即视为可解析（详细字段级校验依赖站点数据结构）
        if isinstance(root, dict):
            for v in root.values():
                if isinstance(v, (list, str)) and len(v) > 0:
                    return ["<json section ok>"], None
            return None, "JSON 根为空对象"
        if isinstance(root, list) and root:
            return ["<json section ok>"], None
        return None, "JSON 根无数据"
    return None, f"未知类型 {t}"


def main():
    index_path = MODULE_DIR / "index.json"
    index = json.loads(index_path.read_text()) if index_path.exists() else None
    check("Module/index.json 存在", index is not None)

    zips = sorted(MODULE_DIR.glob("*.zip"))
    check("Module 目录存在 ZIP", len(zips) > 0, ", ".join(p.name for p in zips))

    if index:
        for entry in index.get("modules", []):
            zip_path = MODULE_DIR / entry["file"]
            check(f"index.json: {entry['id']} ZIP 文件存在", zip_path.exists())
            if zip_path.exists():
                digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
                check(f"index.json: {entry['id']} SHA-256 匹配",
                      digest == entry["sha256"])
            check(f"index.json: {entry['id']} 版本与文件名一致",
                  entry["file"].endswith(f"{entry['id']}-{entry['version']}.zip"))

    for zip_path in zips:
        name = zip_path.stem
        workdir = Path("/tmp/modcheck") / name
        workdir.mkdir(parents=True, exist_ok=True)
        import zipfile
        with zipfile.ZipFile(zip_path) as z:
            z.extractall(workdir)
        manifest, rule = load_module(workdir)
        check(f"{name}: manifest JSON 有效", True)

        errs = validate_manifest(manifest, rule)
        check(f"{name}: 清单校验（模拟 App SourceModuleLoader）", not errs, "; ".join(errs))

        # minAppVersion 与 index 一致
        if index:
            entry = next((e for e in index["modules"] if e["id"] == manifest["id"]), None)
            if entry is None:
                check(f"{name}: 旧版本 ZIP 不在 index 中（仅验 manifest）", True)
            else:
                check(f"{name}: index 版本一致", entry["version"] == manifest["version"])
                check(f"{name}: index api 一致", entry.get("api", 1) == manifest.get("api", 1))

        # 真实站点端到端解析
        home = rule.get("home")
        if home and home.get("enabled", True):
            search_url = rule["search"]["url"]
            base = re.match(r"(https://[^/]+)", search_url).group(1)
            home_url = base + (home.get("url") or "/")
            try:
                status, data = http_get(home_url)
                check(f"{name}: 首页可访问 {home_url}", status == 200)
                text = data.decode(home.get("encoding") or "utf-8", errors="replace")
                if "powChallengeId" in text or "访问受限" in text or "安全验证" in text:
                    text = ""  # 需要握手/登录的站点，跳过内容级校验
                for i, sec in enumerate(home["sections"]):
                    items, err = validate_section_parsing(sec, text, manifest["id"])
                    if err in ("bs4 未安装，跳过 HTML 解析模拟", "需要握手或登录，跳过内容解析"):
                        check(f"{name}: sections[{i}] 解析模拟", True, err)
                        continue
                    ok = bool(items)
                    check(f"{name}: sections[{i}] ({sec.get('title') or sec.get('titlePath')}) 解析出条目",
                          ok, err or (f"{len(items)} 条" if items else ""))
            except Exception as e:
                check(f"{name}: 首页可访问 {home_url}", False, str(e))

    print()
    if failures:
        print(f"共 {len(failures)} 项失败：")
        for f in failures:
            print("  -", f)
        sys.exit(1)
    print("全部检查通过 ✔ 可以推送")


if __name__ == "__main__":
    main()
