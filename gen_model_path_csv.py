#!/usr/bin/env python3
"""
gen_model_path_csv.py

Scan the WebView/ directory and generate one CSV per version, mapping each
Simulink Web View subsystem path to its relative deep-link URL (without
base_url and without the version folder prefix).

Output:
  <out>/<version>.csv     one CSV per version folder under WebView/

CSV columns:
  Model Path   - the subsystem's fullname (e.g. "model/SubsystemA/SubsystemB")
  URL          - relative link from the version folder root
                 root node : {model}/webview.html
                 child node: {model}/webview.html#slwebview:{hid}
  Image URL    - relative link to the subsystem diagram image (SVG
                 preferred, PNG thumbnail as fallback; empty when absent)

Auto-unzips *.zip produced by GenerateWebview.m (idempotent).

Usage:
  python gen_model_path_csv.py
  python gen_model_path_csv.py --no-unzip
  python gen_model_path_csv.py --webview-root /path/to/WebView --out /path/to/out
"""

import argparse
import csv
import json
import re
import zipfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_WEBVIEW_ROOT = SCRIPT_DIR / "WebView"
DEFAULT_OUT = DEFAULT_WEBVIEW_ROOT / "webview_links"


# ---------------------------------------------------------------------------
# Version sort (mirrors gen_webview_links.py for consistent ordering)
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
# Helpers
# ---------------------------------------------------------------------------
def load_json(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def unzip_webviews(version_dir):
    """Unzip all *.zip in version_dir into same-name folders.

    Idempotent: skips zips whose target folder already has webview.html.
    """
    for zip_path in sorted(version_dir.glob("*.zip")):
        target = zip_path.with_suffix("")
        if (target / "webview.html").is_file():
            continue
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
# Main
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(
        description="Generate per-version CSV mapping Simulink Web View "
                    "subsystem paths to relative deep-link URLs.")
    parser.add_argument("--webview-root",
                        default=str(DEFAULT_WEBVIEW_ROOT),
                        help="Path to the WebView/ directory.")
    parser.add_argument("--out", default=str(DEFAULT_OUT),
                        help="Output directory for the CSV files.")
    parser.add_argument("--no-unzip", action="store_true",
                        help="Skip auto-unzipping of *.zip files.")
    args = parser.parse_args()

    webview_root = Path(args.webview_root)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    if not webview_root.is_dir():
        print("[error] WebView root not found: {}".format(webview_root))
        return

    version_dirs = sorted(
        (p for p in webview_root.iterdir() if p.is_dir()),
        key=lambda p: version_sort_key(p.name))
    if not version_dirs:
        print("[error] No version folders under {}".format(webview_root))
        return

    print("[scan] {}".format(webview_root))
    total_csvs = 0
    total_rows = 0

    for version_dir in version_dirs:
        version = version_dir.name
        if not args.no_unzip:
            unzip_webviews(version_dir)

        model_dirs = find_model_dirs(version_dir)
        if not model_dirs:
            print("  [{}] no model web views, skipping".format(version))
            continue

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
            continue

        # Sort by model, then hid (numeric) for stable output.
        rows.sort(key=lambda r: (r[0], r[1] if r[1] is not None else 0))

        csv_path = out_dir / "{}.csv".format(version)
        # UTF-8 with BOM so Excel opens Chinese paths correctly.
        with open(csv_path, "w", encoding="utf-8-sig", newline="") as f:
            writer = csv.writer(f)
            writer.writerow(["Model Path", "URL", "Image URL"])
            for (model_name, hid, fullname, img_rel, home_hid) in rows:
                url_hid = None if hid == home_hid else hid
                img_url = "{}/{}".format(model_name, img_rel) if img_rel else ""
                writer.writerow([fullname, build_url(model_name, url_hid),
                                 img_url])

        print("  [{}] {} rows from {} model(s) -> {}".format(
            version, len(rows), len(model_dirs),
            csv_path.relative_to(out_dir)))
        total_csvs += 1
        total_rows += len(rows)

    print("")
    print("[done] {} CSV file(s), {} row(s) total under {}".format(
        total_csvs, total_rows, out_dir))


if __name__ == "__main__":
    main()
