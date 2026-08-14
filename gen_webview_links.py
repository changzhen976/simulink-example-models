#!/usr/bin/env python3
"""
gen_webview_links.py

Scan the WebView/ directory and generate Markdown deep-link catalogs for every
Simulink Web View model, at BOTH the subsystem level and the block/element
level.

Deep-link URL format (verified against slwebview runtime webview.js:264-271):
  Subsystem : {base}/{version}/{model}/webview.html#slwebview:{hid}
  Block     : {base}/{version}/{model}/webview.html#slwebview:{hid}/{elemSid}
  Root/home : {base}/{version}/{model}/webview.html            (no hash)

Output:
  <out>/index.md                     subsystem-level master table (all versions/models)
  <out>/<version>/<model>_full.md    per-model full catalog (subsystems + blocks)

Usage:
  python gen_webview_links.py
  python gen_webview_links.py --base-url http://localhost/OgcModelWebView/
  python gen_webview_links.py --no-annotations
"""

import argparse
import json
import re
import zipfile
from datetime import datetime
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_WEBVIEW_ROOT = SCRIPT_DIR / "WebView"
DEFAULT_OUT = DEFAULT_WEBVIEW_ROOT / "webview_links"


# ---------------------------------------------------------------------------
# Version sort: official V* (newest first), then everything else.
# ---------------------------------------------------------------------------
def version_sort_key(name):
    is_official = 1 if re.match(r'^V\d+\.\d+', name) else 2
    nums = [int(x) for x in re.findall(r'\d+', name)]
    while len(nums) < 6:
        nums.append(0)
    if is_official == 1:
        neg = tuple(-n for n in nums[:6])
        return (is_official, neg)
    return (is_official, tuple(nums[:6]))


def version_label(name):
    return "正式" if re.match(r'^V\d+\.\d+', name) else "分支"


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def load_json(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def build_url(base_url, version, model, hid=None, elem_sid=None):
    url = "{}/{}/{}/webview.html".format(base_url.rstrip('/'), version, model)
    if hid is not None:
        frag = "slwebview:" + str(hid)
        if elem_sid is not None:
            frag += "/" + str(elem_sid)
        url += "#" + frag
    return url


def md_escape(text):
    """Escape pipe characters for Markdown table cells."""
    return str(text).replace("|", "\\|").replace("\n", " ").replace("\r", "")


def unzip_webviews(version_dir):
    """Unzip all *.zip in version_dir into same-name folders.

    Idempotent: skips zips whose target folder already has webview.html.
    Called automatically so that the workflow works directly after
    GenerateWebview.m (which produces zips only).
    """
    for zip_path in sorted(version_dir.glob("*.zip")):
        target = zip_path.with_suffix("")  # MaskTest.zip -> MaskTest/
        if (target / "webview.html").is_file():
            continue  # already extracted
        with zipfile.ZipFile(zip_path, "r") as zf:
            zf.extractall(target)
        print("    [unzip] {}".format(zip_path.name))


def find_model_dirs(webview_root):
    """Return list of (version_dir, model_dir, model_name)."""
    results = []
    if not webview_root.is_dir():
        return results
    for version_dir in sorted((p for p in webview_root.iterdir() if p.is_dir()),
                              key=lambda p: version_sort_key(p.name)):
        # Auto-unzip before scanning (no-op if already extracted)
        unzip_webviews(version_dir)
        for model_dir in sorted((p for p in version_dir.iterdir() if p.is_dir()),
                                key=lambda p: p.name):
            if (model_dir / "webview.html").is_file():
                results.append((version_dir, model_dir, model_dir.name))
    return results


# ---------------------------------------------------------------------------
# Core: parse one model into subsystems + blocks
# ---------------------------------------------------------------------------
def process_model(model_dir, model_name):
    """Parse one model's web view. Returns dict or None on failure."""
    support = model_dir / "support"
    sl_json_path = support / "slwebview.json"
    if not sl_json_path.is_file():
        return None

    try:
        sl = load_json(sl_json_path)
    except Exception as exc:
        print("    [warn] failed to read slwebview.json: {}".format(exc))
        return None

    home_hid = sl.get("homeHid", 1)
    sections = sl.get("sections", [])
    if not sections:
        return None

    hier_rel = sections[0].get("hierarchyUrl", "")
    hier_path = model_dir / hier_rel
    if not hier_path.is_file():
        print("    [warn] hierarchy file missing: {}".format(hier_rel))
        return None

    try:
        nodes = load_json(hier_path)
    except Exception as exc:
        print("    [warn] failed to read hierarchy: {}".format(exc))
        return None

    subsystems = []          # list of dict: hid, fullname, name, is_root, depth
    blocks_by_hid = {}       # hid -> list of (elem_sid, name, classname)
    node_by_hid = {n.get("hid"): n for n in nodes}

    # depth: 0 for root (parent==0), else parent.depth+1
    def depth_of(hid):
        node = node_by_hid.get(hid)
        if not node:
            return 0
        parent = node.get("parent", 0)
        if not parent:
            return 0
        return depth_of(parent) + 1

    for node in nodes:
        hid = node.get("hid")
        fullname = node.get("fullname") or node.get("name") or str(hid)
        name = node.get("name") or fullname
        subsystems.append({
            "hid": hid,
            "fullname": fullname,
            "name": name,
            "is_root": (hid == home_hid),
            "depth": depth_of(hid),
        })

        # blocks: read this diagram's backingUrl (_d.json)
        backing_rel = node.get("backingUrl", "")
        blocks = []
        if backing_rel:
            backing_path = model_dir / backing_rel
            if backing_path.is_file():
                try:
                    djson = load_json(backing_path)
                except Exception as exc:
                    print("    [warn] bad backing {}: {}".format(backing_rel, exc))
                    djson = []
                if isinstance(djson, list):
                    for el in djson:
                        sid = el.get("sid", "")
                        elem_sid = sid.split(":")[-1] if ":" in sid else sid
                        cname = el.get("className", "")
                        el_name = el.get("name") or el.get("label") or ("sid:" + elem_sid)
                        blocks.append((elem_sid, el_name, cname))
        blocks_by_hid[hid] = blocks

    subsystems.sort(key=lambda s: (s["hid"]))
    return {
        "home_hid": home_hid,
        "subsystems": subsystems,
        "blocks_by_hid": blocks_by_hid,
    }


# ---------------------------------------------------------------------------
# Writers
# ---------------------------------------------------------------------------
def write_full_md(out_dir, version, model, result, base_url, no_annotations,
                  sub_count, blk_count, gen_time):
    version_dir = out_dir / version
    version_dir.mkdir(parents=True, exist_ok=True)
    path = version_dir / "{}_full.md".format(model)
    base = "{}/{}/{}/webview.html".format(base_url.rstrip('/'), version, model)

    lines = []
    lines.append("# {} ({}) — 完整深链清单".format(model, version))
    lines.append("")
    lines.append("> base URL: `{}`".format(base_url))
    lines.append("> 生成时间: {}".format(gen_time))
    lines.append("> 子系统: **{}** | 模块: **{}**{}"
                 .format(sub_count, blk_count,
                         "（已排除 Annotation）" if no_annotations else ""))
    lines.append("")
    lines.append("> **稳定性提示**：hid/elemSid 由 slwebview 按遍历顺序分配；"
                 "若重新导出同一版本且模型结构变化，编号可能重排导致链接失效。"
                 "每版本为 git 快照独立目录，不重导出即冻结。")
    lines.append("")

    # ---- subsystem-level table ----
    lines.append("## 子系统级（共 {}）".format(sub_count))
    lines.append("")
    lines.append("| 子系统路径 | hid | 深度 | 链接 |")
    lines.append("|---|---|---|---|")
    for s in result["subsystems"]:
        hid = s["hid"]
        if s["is_root"]:
            url = build_url(base_url, version, model)
        else:
            url = build_url(base_url, version, model, hid)
        indent = "&nbsp;&nbsp;" * s["depth"]
        lines.append("| {}{} | {} | {} | [打开]({}) |"
                     .format(indent, md_escape(s["fullname"]), hid, s["depth"], url))
    lines.append("")

    # ---- block-level, grouped by subsystem ----
    lines.append("## 模块级（按子系统分组，共 {}）".format(blk_count))
    lines.append("")
    for s in result["subsystems"]:
        hid = s["hid"]
        blocks = result["blocks_by_hid"].get(hid, [])
        if not blocks:
            continue
        shown = [(sid, nm, cn) for (sid, nm, cn) in blocks
                 if not (no_annotations and "Annotation" in cn)]
        if not shown:
            continue
        lines.append("### {}  (hid={}, {} 个模块)"
                     .format(md_escape(s["fullname"]), hid, len(shown)))
        lines.append("")
        lines.append("| 模块名 | 类型 | sid | 链接 |")
        lines.append("|---|---|---|---|")
        for (sid, nm, cn) in sorted(shown, key=lambda t: int(t[0]) if t[0].isdigit() else 1e9):
            short_cn = cn.replace("Simulink.", "") if cn else ""
            url = build_url(base_url, version, model, hid, sid)
            lines.append("| {} | {} | {} | [打开]({}) |"
                         .format(md_escape(nm), md_escape(short_cn), sid, url))
        lines.append("")

    path.write_text("\n".join(lines), encoding="utf-8")
    return path


def write_index(out_dir, base_url, entries, gen_time):
    """entries: list of dict(version, model, result, sub_count, blk_count, full_rel)."""
    path = out_dir / "index.md"
    total_sub = sum(e["sub_count"] for e in entries)
    total_blk = sum(e["blk_count"] for e in entries)
    versions = sorted({e["version"] for e in entries}, key=version_sort_key)

    lines = []
    lines.append("# Simulink Web View 深链清单（子系统级）")
    lines.append("")
    lines.append("> base URL: `{}`".format(base_url))
    lines.append("> 生成时间: {}".format(gen_time))
    lines.append("> 版本: **{}** | 模型: **{}** | 子系统: **{}** | 模块: **{}**"
                 .format(len(versions), len(entries), total_sub, total_blk))
    lines.append("")
    lines.append("> 模块级明细见各版本目录下 `<模型>_full.md`。"
                 "深链格式：子系统 `#slwebview:{hid}`，模块 `#slwebview:{hid}/{sid}`。")
    lines.append("")

    for version in versions:
        label = version_label(version)
        lines.append("## {} {}".format(version, label))
        lines.append("")
        v_entries = [e for e in entries if e["version"] == version]
        for e in v_entries:
            lines.append("### {}（{} 子系统 / {} 模块  → [完整清单]({})）"
                         .format(e["model"], e["sub_count"], e["blk_count"], e["full_rel"]))
            lines.append("")
            lines.append("| 子系统路径 | hid | 链接 |")
            lines.append("|---|---|---|")
            for s in e["result"]["subsystems"]:
                hid = s["hid"]
                url = build_url(base_url, version, e["model"]) if s["is_root"] \
                    else build_url(base_url, version, e["model"], hid)
                indent = "&nbsp;&nbsp;" * s["depth"]
                lines.append("| {}{} | {} | [打开]({}) |"
                             .format(indent, md_escape(s["fullname"]), hid, url))
            lines.append("")

    path.write_text("\n".join(lines), encoding="utf-8")
    return path


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(
        description="Generate Markdown deep-link catalogs for Simulink Web Views.")
    parser.add_argument("--base-url", default="http://debian-dev:8000/simulink-wiki/",
                        help="Base URL of the deployed site (no trailing handling needed).")
    parser.add_argument("--webview-root", default=str(DEFAULT_WEBVIEW_ROOT),
                        help="Path to the WebView/ directory.")
    parser.add_argument("--out", default=str(DEFAULT_OUT),
                        help="Output directory for the catalogs.")
    parser.add_argument("--no-annotations", action="store_true",
                        help="Exclude Simulink.Annotation entries from block-level lists.")
    args = parser.parse_args()

    webview_root = Path(args.webview_root)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    gen_time = datetime.now().strftime("%Y-%m-%d %H:%M:%S")

    print("[scan] {}".format(webview_root))
    model_dirs = find_model_dirs(webview_root)
    if not model_dirs:
        print("[error] No model web views found under {}".format(webview_root))
        return

    print("[found] {} model(s)".format(len(model_dirs)))
    entries = []
    for (version_dir, model_dir, model_name) in model_dirs:
        version = version_dir.name
        print("  [{}/{}] processing...".format(version, model_name), end=" ")
        result = process_model(model_dir, model_name)
        if not result:
            print("SKIP (no hierarchy)")
            continue

        sub_count = len(result["subsystems"])
        # block count (respect --no-annotations for the reported number)
        blk_count = 0
        for hid, blocks in result["blocks_by_hid"].items():
            for (sid, nm, cn) in blocks:
                if args.no_annotations and "Annotation" in cn:
                    continue
                blk_count += 1

        full_path = write_full_md(out_dir, version, model_name, result,
                                  args.base_url, args.no_annotations,
                                  sub_count, blk_count, gen_time)
        full_rel = full_path.relative_to(out_dir).as_posix()
        entries.append({
            "version": version,
            "model": model_name,
            "result": result,
            "sub_count": sub_count,
            "blk_count": blk_count,
            "full_rel": full_rel,
        })
        print("{} subs, {} blocks -> {}".format(sub_count, blk_count, full_rel))

    index_path = write_index(out_dir, args.base_url, entries, gen_time)
    print("")
    print("[done] index: {}".format(index_path))
    print("[done] {} per-model catalogs under {}".format(len(entries), out_dir))


if __name__ == "__main__":
    main()
