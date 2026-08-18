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
    return len(rows)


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
