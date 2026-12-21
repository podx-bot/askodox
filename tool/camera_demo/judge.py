"""CAMERA DEMO judge: the facts per role from the run (phone.json per camera, server.json, pushes) -> roles.json for
report.py. Each role: what the camera saw, what ASKODOX did, who got what, and how far it is from "the cameras run
the shop, the owner only approves" (owner 2026-12-19: manual / semi-automatic / fully automatic)."""
from __future__ import annotations

import argparse
import json
import os


def load(path, default=None):
    try:
        return json.load(open(path, encoding="utf-8"))
    except Exception:
        return default


def pushes(path):
    out = []
    try:
        for ln in open(path, encoding="utf-8"):
            out.append(json.loads(ln))
    except Exception:
        pass
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--run", required=True)
    ap.add_argument("--dest", required=True)
    a = ap.parse_args()
    run = a.run
    cfg = load(os.path.join(run, "config.json"), {})
    srv = load(os.path.join(run, "server.json"), {"steps": []})
    ph = {s: load(os.path.join(run, s, "phone.json"), {}) for s in ("counter", "unload", "scale", "drawer", "queue", "night")}
    pu = pushes(os.path.join(run, "pushes.jsonl"))
    people = {}
    for key, shop in cfg.get("shops", {}).items():
        for role, phone in shop["people"].items():
            people["app-phone-" + phone] = (key, role)

    def step(name):
        for s in srv["steps"]:
            if s["name"] == name:
                return s
        return {}

    def pushed_to(word):
        return [(people.get(p["user"], ("?", "?")), p.get("title") or (p.get("data") or {}).get("title"),
                 p.get("body") or (p.get("data") or {}).get("text")) for p in pu if word in json.dumps(p, ensure_ascii=False)]

    facts = {
        "counter_sees": ph["counter"].get("counter_sees"),
        "counter_ask": srv.get("counter_ask"),
        "counter_answer": step("cashier says yes (cash)"),
        "unload_boxes": [b["payload"] for b in ph["unload"].get("boxes", []) if b["payload"].get("t") == "arrival"],
        "scale_asks": ph["scale"].get("scale_asks"),
        "scale_day": [b["payload"] for b in ph["scale"].get("boxes", []) if b["payload"].get("t") == "day"],
        "drawer_day": [b["payload"].get("drawer") for b in ph["drawer"].get("boxes", []) if b["payload"].get("t") == "day"],
        "queue_wait": [b["payload"] for b in ph["queue"].get("boxes", []) if b.get("hint") == "counter_wait"],
        "night_calls": [c for c in ph["night"].get("calls", []) if "alert" in c["path"]],
        "rack_reads": [step("rack camera: full rack"), step("rack camera: empty shelves read 1"),
                       step("rack camera: empty shelves read 2")],
        "counter_dvr": [step("counter DVR camera: people wait, counter empty 1"),
                        step("counter DVR camera: people wait, counter empty 2"), step("counter DVR camera: cashier back")],
        "cash_count": step("cash drawer photo: count the cash"),
        "pack": step("delivery boy: packing photo"),
        "pack_customer": step("customer sees the packing check"),
        "bill_read": step("boy shows the supplier bill to the camera"),
        "jobs": {s["name"]: s.get("answer") for s in srv["steps"] if "camera jobs" in s["name"]},
        "alerts": step("owner: night alarms"),
        "pushes": [{"to": people.get(p["user"], ("?", "?")), "title": p.get("title") or (p.get("data") or {}).get("title"),
                    "body": p.get("body") or (p.get("data") or {}).get("text"), "kind": p["kind"]} for p in pu],
    }
    os.makedirs(a.dest, exist_ok=True)
    json.dump(facts, open(os.path.join(a.dest, "facts.json"), "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    print("facts written")


if __name__ == "__main__":
    main()
