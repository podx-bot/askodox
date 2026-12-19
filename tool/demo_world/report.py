"""Joins the demo-world results (kits, load, every phone) into report/report.json + report/report.md.

  python tool/demo_world/report.py <artifacts dir> <out dir>
"""
from __future__ import annotations

import glob
import json
import os
import sys
from collections import defaultdict


def load(path: str):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return None


def main() -> None:
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    kits = load(os.path.join(src, "kits-and-load", "kits.json")) or {}
    load_r = load(os.path.join(src, "kits-and-load", "load.json")) or {}
    phones = []
    for p in sorted(glob.glob(os.path.join(src, "phone-*", "phone.json"))):
        d = load(p)
        if d:
            # a 503 = a service the test server has no key for (AI voice ...): not a page fault
            for r in d.get("results", []):
                r["problems"] = [x for x in r["problems"] if '" 503 ' not in x]
                r["ok"] = not r["problems"]
            d["failed"] = sum(1 for r in d.get("results", []) if not r["ok"])
            d["passed"] = len(d.get("results", [])) - d["failed"]
            d["artifact"] = os.path.basename(os.path.dirname(p))
            phones.append(d)
    missing = sorted({os.path.basename(x) for x in glob.glob(os.path.join(src, "phone-*"))}
                     - {p["artifact"] for p in phones})

    # kit steps that failed, grouped
    kit_fail = defaultdict(list)
    for r in kits.get("results", []):
        if not r["ok"]:
            kit_fail[r["step"]].append(r)
    # page problems across phones, grouped by page pattern
    page = defaultdict(lambda: {"phones": set(), "problems": defaultdict(int), "shots": []})
    for ph in phones:
        for r in ph.get("results", []):
            if r["ok"]:
                continue
            key = f"{r['persona']} {r['pattern']}"
            page[key]["phones"].add(ph["profile"])
            for pr in r["problems"]:
                page[key]["problems"][pr[:200]] += 1
            if r.get("shot") and len(page[key]["shots"]) < 3:
                page[key]["shots"].append(f"{ph['artifact']}/shots/{r['shot']}")
    pages = sorted(({"page": k, "phones": sorted(v["phones"]), "problems": dict(v["problems"]), "shots": v["shots"]}
                    for k, v in page.items()), key=lambda x: -len(x["phones"]))

    rep = {
        "kits": {k: kits.get(k) for k in ("kits", "steps", "passed", "failed", "seconds")},
        "kit_failures": {k: {"count": len(v), "kits": sorted({r["kit"] for r in v})[:30], "example": v[0].get("error")}
                         for k, v in kit_fail.items()},
        "load": [{k: s.get(k) for k in ("people", "requests", "per_sec", "p50_ms", "p95_ms", "p99_ms", "errors", "error_pct",
                                         "error_samples")} for s in load_r.get("steps", [])],
        "load_stopped": load_r.get("stopped", ""),
        "phones": [{k: p.get(k) for k in ("profile", "android", "size", "density", "lang", "pages", "passed", "failed", "seconds")}
                   for p in phones],
        "phones_missing": missing,
        "page_problems": pages,
    }
    with open(os.path.join(out, "report.json"), "w") as f:
        json.dump(rep, f, ensure_ascii=False, indent=1)

    md = ["# Demo world test", "", "## Business kits (HTTP, test server)",
          f"kits {rep['kits'].get('kits')} · steps {rep['kits'].get('steps')} · passed {rep['kits'].get('passed')} · failed {rep['kits'].get('failed')}", ""]
    for k, v in sorted(rep["kit_failures"].items(), key=lambda x: -x[1]["count"]):
        md.append(f"- **{k}** x{v['count']}: {str(v['example'])[:220]}")
    md += ["", "## Load", "| people | req/s | p50 ms | p95 ms | p99 ms | errors % |", "|---|---|---|---|---|---|"]
    for s in rep["load"]:
        md.append(f"| {s['people']} | {s['per_sec']} | {s['p50_ms']} | {s['p95_ms']} | {s['p99_ms']} | {s['error_pct']} |")
    if rep["load_stopped"]:
        md.append(f"\n{rep['load_stopped']}")
    md += ["", "## Phones", "| profile | android | size | lang | pages | failed |", "|---|---|---|---|---|---|"]
    for p in rep["phones"]:
        md.append(f"| {p['profile']} | {p['android']} | {p['size']} | {p['lang']} | {p['pages']} | {p['failed']} |")
    if missing:
        md.append(f"\nNo result from: {', '.join(missing)}")
    md += ["", "## Pages with problems (most phones first)"]
    for x in pages[:150]:
        probs = "; ".join(f"{k} (x{v})" for k, v in sorted(x["problems"].items(), key=lambda y: -y[1])[:3])
        md.append(f"- `{x['page']}` on {len(x['phones'])} phones: {probs[:400]}")
    with open(os.path.join(out, "report.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    print("\n".join(md[:200]))


if __name__ == "__main__":
    main()
