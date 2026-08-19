#!/usr/bin/env python3
"""
gen_model_path_csv.py

Scan the WebView/ directory and generate one CSV per version, mapping each
Simulink Web View subsystem path to its relative deep-link URL (without
base_url and without the version folder prefix).

Output:
  <out>/<version>.csv     one CSV per version folder under WebView/
  <root>/index.html       navigation page covering ALL local versions
                          (written on every run, regardless of mode)
  <root>/<version>/<model>_parameters.html
                          rendered HTML table view of each parameter CSV
                          (browsers force-download .csv due to server MIME,
                          so the page links point at these HTML views; the
                          original CSV stays available for download)

CSV columns (mkdocs hook simulink-render.py contract):
  Model Path   - the subsystem's fullname (e.g. "model/SubsystemA/SubsystemB")
  URL          - relative path of the subsystem's static diagram image
                 (SVG preferred, PNG thumbnail as fallback; empty when
                 absent), e.g. {model}/support/slwebview_files/x_d.svg
  Webview URL  - relative link to the interactive view:
                 root node : {model}/webview.html
                 child node: {model}/webview.html#slwebview:{hid}

A leading '#'-comment line documents the columns (the mkdocs hook and
this script both skip comment lines).

Tag policy (mirrors GenerateWebview.m):
  - Default (no args) : use the tag on HEAD; exit 1 if HEAD has no tag.
  - --tag <name>      : generate the CSV for this tag version only;
                        exit 1 if the tag does not exist in git.
  - --all             : rebuild CSVs for EVERY version folder (no tag
                        check; useful after a CSV format change).

Auto-unzips *.zip produced by GenerateWebview.m.  Idempotent, but
re-extracts a folder when its zip is newer (stale extraction guard).

Exit codes: 0 on success, 1 on error (so the MATLAB caller can detect it).

Usage:
  python gen_model_path_csv.py                # tag on HEAD (error if none)
  python gen_model_path_csv.py --tag V0.0.1   # specific tag version
  python gen_model_path_csv.py --all          # rebuild all versions
  python gen_model_path_csv.py --no-unzip     # skip auto-unzipping
"""

import argparse
import csv
import json
import re
import shutil
import subprocess
import sys
import zipfile
from datetime import datetime
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_WEBVIEW_ROOT = SCRIPT_DIR / "WebView"
DEFAULT_OUT = DEFAULT_WEBVIEW_ROOT / "webview_links"


# ---------------------------------------------------------------------------
# Version sort (official V* first, newest first; then everything else)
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


# ---------------------------------------------------------------------------
# Git helpers (always run in the script's own repository)
# ---------------------------------------------------------------------------
def run_git(args):
    """Run a git command in SCRIPT_DIR. Return stripped stdout or None."""
    try:
        result = subprocess.run(
            ["git"] + args, cwd=str(SCRIPT_DIR),
            capture_output=True, text=True,
            encoding="utf-8", errors="replace")
    except OSError:
        return None
    if result.returncode != 0:
        return None
    out = result.stdout.strip()
    return out if out else None


def head_tag():
    """Return the first tag pointing at HEAD, or None."""
    out = run_git(["tag", "--points-at", "HEAD"])
    if not out:
        return None
    return out.splitlines()[0].strip()


def tag_exists(tag):
    """True if the exact tag name exists in the repository."""
    out = run_git(["tag", "-l", tag])
    return bool(out) and out.splitlines()[0].strip() == tag


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def load_json(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def unzip_webviews(version_dir):
    """Unzip all *.zip in version_dir into same-name folders.

    Idempotent: skips zips already extracted.  However, when the zip is
    NEWER than the extracted folder (e.g. the version was re-exported),
    the stale folder is deleted and the zip re-extracted.
    """
    for zip_path in sorted(version_dir.glob("*.zip")):
        target = zip_path.with_suffix("")
        need_extract = True
        if (target / "webview.html").is_file():
            if zip_path.stat().st_mtime > target.stat().st_mtime:
                shutil.rmtree(target, ignore_errors=True)
                print("    [stale] re-extracting {}".format(zip_path.name))
            else:
                need_extract = False
        if need_extract:
            with zipfile.ZipFile(zip_path, "r") as zf:
                zf.extractall(target)
            print("    [unzip] {}".format(zip_path.name))


def build_url(model, hid=None):
    """Build a relative URL (no version, no base_url)."""
    url = "{}/webview.html".format(model)
    if hid is not None:
        url += "#slwebview:{}".format(hid)
    return url


def find_model_dirs(version_dir):
    """Return sorted list of (model_dir, model_name) under a version folder."""
    results = []
    for model_dir in sorted((p for p in version_dir.iterdir() if p.is_dir()),
                            key=lambda p: p.name):
        if (model_dir / "webview.html").is_file():
            results.append((model_dir, model_dir.name))
    return results


def parse_subsystems(model_dir, model_name):
    """Parse a model's hierarchy.

    Return (home_hid, list of (hid, fullname, img_rel)) or None on failure.
    """
    sl_json_path = model_dir / "support" / "slwebview.json"
    if not sl_json_path.is_file():
        return None

    try:
        sl = load_json(sl_json_path)
    except Exception as exc:
        print("    [warn] {} bad slwebview.json: {}".format(model_name, exc))
        return None

    home_hid = sl.get("homeHid", 1)
    sections = sl.get("sections", [])
    if not sections:
        return None

    hier_rel = sections[0].get("hierarchyUrl", "")
    hier_path = model_dir / hier_rel
    if not hier_path.is_file():
        print("    [warn] {} hierarchy missing: {}".format(model_name, hier_rel))
        return None

    try:
        nodes = load_json(hier_path)
    except Exception as exc:
        print("    [warn] {} bad hierarchy: {}".format(model_name, exc))
        return None

    # Collect (hid, fullname, img_rel), preserving file order.
    subsystems = []
    for node in nodes:
        hid = node.get("hid")
        fullname = node.get("fullname") or node.get("name") or str(hid)
        img_rel = node.get("svg") or node.get("thumbnail") or ""
        subsystems.append((hid, fullname, img_rel))
    return home_hid, subsystems


# ---------------------------------------------------------------------------
# Per-version processing
# ---------------------------------------------------------------------------
def process_version(version_dir, out_dir, no_unzip):
    """Generate the CSV for one version folder.

    Return the number of rows written, or None if nothing was generated.
    """
    version = version_dir.name
    if not no_unzip:
        unzip_webviews(version_dir)

    model_dirs = find_model_dirs(version_dir)
    if not model_dirs:
        print("  [{}] no model web views, skipping".format(version))
        return None

    # Rows for this version: (model_name, hid, fullname, img_rel, home_hid)
    rows = []
    for (model_dir, model_name) in model_dirs:
        parsed = parse_subsystems(model_dir, model_name)
        if parsed is None:
            print("  [{}/{}] SKIP (no hierarchy)".format(version, model_name))
            continue
        home_hid, subsystems = parsed
        for (hid, fullname, img_rel) in subsystems:
            rows.append((model_name, hid, fullname, img_rel, home_hid))

    if not rows:
        print("  [{}] no parsable models, no CSV written".format(version))
        return None

    # Sort by model, then hid (numeric) for stable output.
    rows.sort(key=lambda r: (r[0], r[1] if r[1] is not None else 0))

    csv_path = out_dir / "{}.csv".format(version)
    # UTF-8 with BOM so Excel opens Chinese paths correctly.
    with open(csv_path, "w", encoding="utf-8-sig", newline="") as f:
        # Comment line written RAW (never csv-quoted: it contains commas,
        # and both this script's consumers match a leading '#').
        f.write("# Model Path,URL,Webview URL  --  URL 为静态 SVG 图路径;"
                "Webview URL 为交互视图(点击跳转目标)\r\n")
        writer = csv.writer(f)
        writer.writerow(["Model Path", "URL", "Webview URL"])
        for (model_name, hid, fullname, img_rel, home_hid) in rows:
            url_hid = None if hid == home_hid else hid
            webview_url = build_url(model_name, url_hid)
            img_url = "{}/{}".format(model_name, img_rel) if img_rel else ""
            writer.writerow([fullname, img_url, webview_url])

    print("  [{}] {} rows from {} model(s) -> {}".format(
        version, len(rows), len(model_dirs),
        csv_path.relative_to(out_dir)))
    return len(rows)


# ---------------------------------------------------------------------------
# Navigation index page (static HTML, ogc-style)
# ---------------------------------------------------------------------------
_INDEX_HTML_STYLE = """\
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto,
                 Helvetica, Arial, sans-serif;
    background: #f5f5f5;
    color: #333;
    padding: 24px;
  }
  h1 { font-size: 1.6rem; margin-bottom: 4px; }
  .subtitle { color: #888; font-size: 0.85rem; margin-bottom: 24px; }
  .version-section {
    background: #fff;
    border-radius: 8px;
    box-shadow: 0 1px 4px rgba(0,0,0,.08);
    margin-bottom: 20px;
    overflow: hidden;
  }
  .version-header {
    background: #0076df;
    color: #fff;
    padding: 12px 20px;
    font-size: 1.1rem;
    font-weight: 600;
  }
  .version-header.official { background: #2e7d32; }
  .model-list { list-style: none; padding: 12px 20px; }
  .model-list li {
    padding: 8px 0;
    border-bottom: 1px solid #eee;
  }
  .model-list li:last-child { border-bottom: none; }
  .model-list a {
    color: #0076df;
    text-decoration: none;
    font-weight: 500;
  }
  .model-list a:hover { text-decoration: underline; }
  .model-list .model-sep { color: #ccc; margin: 0 6px; }
  .badge {
    display: inline-block;
    background: #e8f0fe;
    color: #0076df;
    border-radius: 4px;
    padding: 2px 8px;
    font-size: 0.75rem;
    margin-left: 6px;
    vertical-align: middle;
  }
  .badge-official { background: rgba(255,255,255,.25); color: #fff; }
  .badge-branch { background: #e0e0e0; color: #555; }
  .empty { text-align: center; color: #999; padding: 40px 0; }
"""


def html_escape(text):
    """Escape text for safe inclusion in HTML."""
    return (str(text)
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace('"', "&quot;"))


_PARAMS_HTML_STYLE = """\
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto,
                 Helvetica, Arial, sans-serif;
    background: #f5f5f5;
    color: #333;
    padding: 24px;
  }
  h1 { font-size: 1.4rem; margin-bottom: 4px; }
  .subtitle { color: #888; font-size: 0.85rem; margin-bottom: 16px; }
  .subtitle a { color: #0076df; text-decoration: none; }
  .subtitle a:hover { text-decoration: underline; }
  .card {
    background: #fff;
    border-radius: 8px;
    box-shadow: 0 1px 4px rgba(0,0,0,.08);
    overflow-x: auto;
  }
  table { border-collapse: collapse; width: 100%; font-size: 0.85rem; }
  th, td {
    text-align: left;
    padding: 8px 14px;
    border-bottom: 1px solid #eee;
    white-space: pre-wrap;
    word-break: break-all;
  }
  th { background: #0076df; color: #fff; }
  tbody tr:nth-child(even) { background: #fafafa; }
  td.empty { text-align: center; color: #999; padding: 32px 0; }
"""


def write_params_html(param_csv_path, version, model):
    """Render a parameter CSV as an HTML table page next to it.

    Returns the written HTML path, or None on failure (caller falls back
    to linking the raw CSV).
    """
    try:
        with open(param_csv_path, "r", encoding="utf-8-sig",
                  newline="") as f:
            rows = [r for r in csv.reader(f)
                    if any(cell.strip() for cell in r)]
    except Exception as exc:
        print("    [warn] cannot read {}: {}".format(param_csv_path.name, exc))
        return None

    header = rows[0] if rows else []
    data = rows[1:]

    thead = "".join("<th>{}</th>".format(html_escape(c)) for c in header)
    if data:
        trs = []
        for r in data:
            tds = "".join("<td>{}</td>".format(html_escape(c)) for c in r)
            trs.append("<tr>{}</tr>".format(tds))
        tbody = "\n".join(trs)
    else:
        tbody = '<tr><td class="empty" colspan="{}">无参数</td></tr>'.format(
            max(len(header), 1))

    gen_time = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    html = ("<!DOCTYPE html>\n"
            '<html lang="zh-CN">\n'
            "<head>\n"
            '<meta charset="UTF-8">\n'
            '<meta name="viewport" content="width=device-width, '
            'initial-scale=1.0">\n'
            "<title>{}</title>\n"
            "<style>\n{}    </style>\n"
            "</head>\n"
            "<body>\n"
            "<h1>{}</h1>\n"
            '<p class="subtitle">'
            '<a href="../index.html">&laquo; 返回导航</a> '
            "&mdash; {} 行参数 &mdash; 生成于 {}</p>\n"
            '<div class="card">\n'
            "<table>\n"
            "<thead>\n<tr>{}</tr>\n</thead>\n"
            "<tbody>\n{}\n</tbody>\n"
            "</table>\n"
            "</div>\n"
            "</body>\n"
            "</html>\n").format(html_escape("{} — 标定量".format(model)),
                                _PARAMS_HTML_STYLE,
                                html_escape("{}（{}）".format(model, version)),
                                len(data), gen_time,
                                thead, tbody)

    html_path = param_csv_path.with_suffix(".html")
    html_path.write_text(html, encoding="utf-8")
    print("    [params] {} row(s) -> {}".format(
        len(data), html_path.relative_to(param_csv_path.parent.parent)))
    return html_path


def write_nav_pages(webview_root, out_dir):
    """Write the navigation page at <webview_root>/index.html and render
    every parameter CSV as an HTML table page.

    Scans ALL version folders independently of the current run mode, so
    the pages always reflect the full local WebView/ tree.  Per model:
    Web View link, parameter HTML view + raw CSV download (when present),
    and the version's path CSV link (when already generated) in the
    version header.
    """
    version_dirs = sorted(
        (p for p in webview_root.iterdir()
         if p.is_dir() and p.name != "webview_links"),
        key=lambda p: version_sort_key(p.name))

    total_models = 0
    sections_html = []
    for version_dir in version_dirs:
        version = version_dir.name
        model_names = sorted(
            d.name for d in version_dir.iterdir()
            if d.is_dir() and (d / "webview.html").is_file())
        if not model_names:
            continue

        official = bool(re.match(r'^V\d+\.\d+', version))
        css_class = "version-header official" if official else "version-header"
        badge = ('<span class="badge badge-official">正式</span>' if official
                 else '<span class="badge badge-branch">分支</span>')
        total_models += len(model_names)

        items = []
        for model in model_names:
            links = ['<a href="{}/{}/webview.html" target="_blank">Web View</a>'
                     .format(html_escape(version), html_escape(model))]
            param_csv = version_dir / "{}_parameters.csv".format(model)
            if param_csv.is_file():
                html_page = write_params_html(param_csv, version, model)
                if html_page is not None:
                    links.append('<a href="{}/{}_parameters.html" '
                                 'target="_blank">参数表</a>'
                                 .format(html_escape(version),
                                         html_escape(model)))
                    links.append('<a href="{}/{}_parameters.csv" '
                                 'target="_blank">CSV下载</a>'
                                 .format(html_escape(version),
                                         html_escape(model)))
                else:
                    links.append('<a href="{}/{}_parameters.csv" '
                                 'target="_blank">参数CSV</a>'
                                 .format(html_escape(version),
                                         html_escape(model)))
            sep = '<span class="model-sep">|</span>'
            items.append("<li><strong>{}</strong> {} {}</li>".format(
                html_escape(model), sep, (" " + sep + " ").join(links)))

        path_csv = out_dir / "{}.csv".format(version)
        path_csv_link = ""
        if path_csv.is_file():
            path_csv_link = (' <a href="webview_links/{}.csv" target="_blank" '
                             'style="color:#fff;font-weight:400;'
                             'text-decoration:underline;">路径CSV</a>'
                             .format(html_escape(version)))

        sections_html.append(
            '<div class="version-section">\n'
            '<div class="{}">{} {} <span class="badge">{} model(s)</span>{}'
            '</div>\n'
            '<ul class="model-list">\n{}\n</ul>\n</div>'.format(
                css_class, html_escape(version), badge,
                len(model_names), path_csv_link, "\n".join(items)))

    if not sections_html:
        body_sections = '<div class="empty">No model web views found.</div>'
        subtitle_models = "0 model(s) across 0 version(s)"
    else:
        body_sections = "\n".join(sections_html)
        subtitle_models = "{} model(s) across {} version(s)".format(
            total_models, len(sections_html))

    gen_time = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    html = ("<!DOCTYPE html>\n"
            '<html lang="zh-CN">\n'
            "<head>\n"
            '<meta charset="UTF-8">\n'
            '<meta name="viewport" content="width=device-width, initial-scale=1.0">\n'
            "<title>Simulink Wiki — Web Views</title>\n"
            "<style>\n{}    </style>\n"
            "</head>\n"
            "<body>\n"
            "<h1>Simulink Wiki — Web Views</h1>\n"
            '<p class="subtitle">Generated at: {} &mdash; {}</p>\n'
            "{}\n"
            "</body>\n"
            "</html>\n").format(_INDEX_HTML_STYLE, gen_time,
                                subtitle_models, body_sections)

    index_path = webview_root / "index.html"
    index_path.write_text(html, encoding="utf-8")
    print("  [index] {} -> {}".format(subtitle_models,
                                      index_path.relative_to(webview_root)))
    return index_path


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(
        description="Generate per-version CSV mapping Simulink Web View "
                    "subsystem paths to relative deep-link URLs.")
    parser.add_argument("--tag",
                        help="Generate the CSV for this tag version only.")
    parser.add_argument("--all", action="store_true",
                        help="Rebuild CSVs for ALL versions (no tag check).")
    parser.add_argument("--webview-root",
                        default=str(DEFAULT_WEBVIEW_ROOT),
                        help="Path to the WebView/ directory.")
    parser.add_argument("--out", default=str(DEFAULT_OUT),
                        help="Output directory for the CSV files.")
    parser.add_argument("--no-unzip", action="store_true",
                        help="Skip auto-unzipping of *.zip files.")
    args = parser.parse_args()

    if args.all and args.tag:
        parser.error("--tag and --all are mutually exclusive")

    webview_root = Path(args.webview_root)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    if not webview_root.is_dir():
        print("[error] WebView root not found: {}".format(webview_root))
        sys.exit(1)

    # --- Determine the target version folder(s) ---
    if args.all:
        version_dirs = sorted(
            (p for p in webview_root.iterdir()
             if p.is_dir() and p.name != "webview_links"),
            key=lambda p: version_sort_key(p.name))
        if not version_dirs:
            print("[error] No version folders under {}".format(webview_root))
            sys.exit(1)
    else:
        if args.tag:
            version = args.tag
            if not tag_exists(version):
                print("[error] Tag '{}' not found in the git repository "
                      "(looked in {}).".format(version, SCRIPT_DIR))
                sys.exit(1)
        else:
            version = head_tag()
            if version is None:
                print("[error] HEAD has no tag.  Create one "
                      "(git tag -a Vx.y.z -m ...) or pass --tag Vx.y.z.")
                sys.exit(1)
        version_dirs = [webview_root / version]
        if not version_dirs[0].is_dir():
            print("[error] Version folder not found: {}".format(version_dirs[0]))
            print("        Run GenerateWebview first to export the web views.")
            sys.exit(1)

    print("[scan] {}".format(webview_root))
    total_csvs = 0
    total_rows = 0
    failures = []

    for version_dir in version_dirs:
        rows = process_version(version_dir, out_dir, args.no_unzip)
        if rows is None:
            failures.append(version_dir.name)
        else:
            total_csvs += 1
            total_rows += rows

    # --- Refresh navigation + parameter pages (covers ALL local versions) ---
    write_nav_pages(webview_root, out_dir)

    print("")
    print("[done] {} CSV file(s), {} row(s) total under {}".format(
        total_csvs, total_rows, out_dir))

    # Single-version mode: no CSV means failure (so MATLAB can detect it).
    if not args.all and total_csvs == 0:
        print("[error] No CSV generated for version '{}'."
              .format(version_dirs[0].name))
        sys.exit(1)


if __name__ == "__main__":
    main()
