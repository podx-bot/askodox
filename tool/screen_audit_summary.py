"""Turns build/screen_audit/report.json into a short Markdown summary (owner 2026-12-05, Screen Auditor).

Usage: python3 tool/screen_audit_summary.py build/screen_audit/report.json > summary.md
"""
import collections
import json
import sys

ORDER = ["error", "no_eye_bar", "bar_covers", "box_no_name", "no_help", "overflow", "overlap", "offscreen", "small_tap", "no_label", "low_contrast", "redirected",
         "check_failed", "platform"]
NAMES = {
    "error": "Page error / crash", "overflow": "Text / row overflow", "overlap": "Buttons on top of each other",
    "offscreen": "Button outside the screen", "small_tap": "Button smaller than 48x48", "no_label": "Button with no name",
    "low_contrast": "Faint text (check by eye: thin letters can fool it)", "redirected": "Opened another page", "check_failed": "Check could not run",
    "platform": "Phone-only feature (ignored)",
    "no_eye_bar": "Eye bar missing", "bar_covers": "Page button under the eye bar", "box_no_name": "Box with no name (eye cannot help)",
    "no_help": "Page with no help (eye cannot explain it)",
}
# Not faults: a page the build hides / a sign-in page sends you on, and phone-only parts.
INFO = {"platform", "redirected"}


def main(path):
    data = json.load(open(path, encoding="utf-8"))
    results = data.get("results", [])
    kinds = collections.Counter()
    pages = collections.defaultdict(set)
    for row in results:
        for p in row.get("problems", []):
            kinds[p["kind"]] += 1
            pages[p["kind"]].add(row["route"])
    clean = sum(1 for r in results if not [p for p in r["problems"] if p["kind"] not in INFO])
    sure = sum(1 for r in results if not [p for p in r["problems"] if p["kind"] not in INFO | {"low_contrast"}])
    print(f"# Screen Auditor\n\n{data.get('routes')} pages x {len(data.get('passes', []))} passes = "
          f"{len(results)} checks, **{clean} clean** ({sure} clean apart from faint text to check by eye).\n")
    print("| Problem | Count | Pages |\n|---|---:|---:|")
    for k in ORDER:
        if kinds[k]:
            print(f"| {NAMES.get(k, k)} | {kinds[k]} | {len(pages[k])} |")
    worst = sorted(results, key=lambda r: -len([p for p in r["problems"] if p["kind"] not in INFO]))[:25]
    print("\n## Worst pages\n")
    for row in worst:
        real = [p for p in row["problems"] if p["kind"] not in INFO]
        if not real:
            break
        top = collections.Counter(p["kind"] for p in real)
        print(f"- `{row['pass']}` {row['route']}: " + ", ".join(f"{k} {n}" for k, n in top.most_common()), flush=False)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "build/screen_audit/report.json")
