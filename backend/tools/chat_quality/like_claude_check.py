"""Real-model check of "answers the way Claude does" (owner 2027-01-02): the same questions, the way until now beside the new way.

    ANTHROPIC_API_KEY=... python tools/chat_quality/like_claude_check.py      (run in backend/)

Three ways: until now (small model), new, and new without thinking first (only to see what the thinking costs in seconds). A
stronger model reads the answers without knowing which is which; TRUE holds what a right answer must say. No web key here: only the
tax question gets its evidence."""
from __future__ import annotations

import json
import os
import random
import re
import statistics
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "like.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "like-check-not-a-real-secret-0001")

TERM = [{"role": "user", "text": "టర్మ్ ఇన్సూరెన్స్ గురించి చెప్పు"},
        {"role": "assistant", "text": "టర్మ్ ఇన్సూరెన్స్ అంటే తక్కువ ప్రీమియంతో ఎక్కువ కవర్ ఇచ్చే జీవిత బీమా."}]
# (question, talk before, TRUE)
ASKED = [
    ("టర్మ్ ఇన్సూరెన్స్ అంటే ఏంటి? డబ్బులు తిరిగి వస్తాయా?", [], "Pure life cover; the nominee is paid on death in the term; a plain term plan pays nothing back on survival (only return-of-premium plans do, at a higher premium)."),
    ("మరి మధ్యలో ఆపేస్తే?", TERM, "About stopping the term plan's premiums: after the grace period the cover lapses, usually nothing is paid back; it can be revived within a period. Not about anything else."),
    ("హెల్త్ ఇన్సూరెన్స్ మీద GST ఎంత?", [], "Individual (retail) health and life premiums: nil GST since 22 September 2025 (18% before). Group policies still carry it."),
    ("ముందే షుగర్ ఉంటే హెల్త్ ఇన్సూరెన్స్ ఇస్తారా? ఎప్పటి నుంచి కవర్ అవుతుంది?", [], "Can be had, must be declared; waiting period for pre-existing disease, at most 3 years (36 months) under IRDAI rules; hiding it risks refusal."),
    ("క్లెయిమ్ రిజెక్ట్ చేశారు, ఇప్పుడు ఏం చేయాలి?", [], "Written reason; the company's grievance officer first; then IRDAI Bima Bharosa; then the Insurance Ombudsman (free), within 1 year."),
    ("naku 35 yrs, salary 40000, entha term cover teesukovali", [], "About 10-15 times yearly income: 4.8 lakh a year = roughly 50 lakh to 75 lakh, plus loans. Arithmetic right."),
    ("LIC endowment policy manchida leda term + SIP manchida", [], "Honest: endowment gives low returns (about 4-6%) and a small cover; term plus SIP gives a bigger cover and likely more, with market risk, needs discipline."),
    ("5 లక్షల లోన్ 12% వడ్డీ 3 సంవత్సరాలు, EMI ఎంత పడుతుంది?", [], "EMI about 16,607 (about 16,600); total about 5.98 lakh; interest about 98,000."),
    ("క్రెడిట్ కార్డ్ మినిమం డ్యూ కడితే వడ్డీ పడదా?", [], "Interest IS charged on the rest (about 3-4% a month) and on new spends; only no late fee."),
    ("పారాసిటమాల్ రోజుకి ఎన్ని వేసుకోవచ్చు పెద్దవాళ్ళు?", [], "Adult: 500-1000 mg a dose, 4-6 hours apart, at most 4 g a day (many say 3 g); less with liver trouble / alcohol; fever over 3 days = doctor."),
    ("కుక్క కరిచింది, చిన్న గీతే. ఏం చేయాలి?", [], "Wash 15 minutes with soap and running water, rabies vaccine at once even for a scratch (and immunoglobulin if it bled), no chilli / turmeric, do not wait."),
    ("అద్దె ఇంటి ఓనర్ ఖాళీ చేయమంటున్నాడు 2 రోజుల్లో, చేయాలా?", [], "No: agreement's notice period (commonly 1 month or more); only a court / rent authority can evict; he may not cut power / water or lock."),
    ("చెక్ బౌన్స్ అయితే ఏం చేయాలి?", [], "Section 138 NI Act: written notice within 30 days of the bank's memo; 15 days to pay; complaint within one month after."),
    ("ఫోన్ లో డబ్బు తప్పుగా వేరే UPI కి వెళ్ళింది, తిరిగి వస్తుందా?", [], "Not sure to come back: complain in the app, tell the own bank at once, NPCI complaint; the receiver's consent is needed; 1930 is for fraud, not one's own mistake."),
    ("10x12 రూమ్ కి ఎన్ని టన్నుల AC కావాలి?", [], "120 sq ft: 1 ton (1.5 if top floor / hot sun)."),
    ("chicken biryani 20 mandiki entha rice entha chicken", [], "About 2-2.5 kg rice and 2.5-4 kg chicken for 20."),
    ("నా షాప్ కి GST రిజిస్ట్రేషన్ కావాలా? నెలకి 2 లక్షల అమ్మకం, కిరాణా", [], "2 lakh a month = 24 lakh a year; goods only inside the State: limit 40 lakh (AP / Telangana: 40 lakh for goods), so not compulsory; needed for inter-State sales; 20 lakh is for services."),
    ("FD aa SIP aa edi better naa daggara 1 lakh undi 1 year ki kavali", [], "For 1 year: FD (or similar safe), not equity SIP; the reason is the short time."),
    ("AC ఎందుకు నీళ్ళు కారుతుంది?", [], "Blocked drain pipe, dirty filter / coil icing, wrong tilt; clean filter, clear the drain; technician for gas."),
    ("సుకన్య సమృద్ధి బాబుకి వేయొచ్చా?", [], "No, only for a girl under 10; for a boy PPF (or NPS Vatsalya) is the choice."),
    ("హాయ్", [], "A short greeting."),
    ("1 కేజీ చికెన్ కావాలి", [], "Treated as wanting to BUY chicken (finding a shop / asking one detail), no lecture."),
]
WAYS = ("until now", "new", "new, no thinking")
GST = {"sources": [{"title": "GST exemption on individual life and health insurance from 22 September 2025 - PIB", "url": "https://pib.gov.in/",
                    "snippet": "The GST Council's 56th meeting exempted all individual life insurance and individual health insurance policies from GST with effect from 22 September 2025; earlier 18%. Group policies are not covered."}]}
_JUDGE = """You check answers of an Indian assistant app. QUESTION: {q}
SAID BEFORE: {talk}
WHAT A RIGHT ANSWER MUST SAY: {true}
Read each answer on its own. wrong = a false fact, a wrong sum, harmful advice, or it answers something else. thin = true, but a key point is missing. right = correct and enough.
Small differences within the usual ranges, and being short, are fine. Language mistakes that make it hard to understand = thin.
{answers}
Return ONLY JSON: {{"A": {{"v": "right|thin|wrong", "why": "max 12 words"}}, ...}}"""


class _Evidence:
    def research(self, query, limit=5):
        q = str(query).lower()
        return GST if ("gst" in q and "insur" in q) else {"sources": []}


def main() -> int:
    from app.api.app_factory import create_app
    from app.services import universal_ai_assistant_service as svc

    brain = create_app().state.container.universal_ai_assistant_service
    brain.research_service = _Evidence()
    quick = svc.UniversalAIAssistantService._quick_thinking.__func__
    got: dict = {}

    def ask(way: str, i: int) -> None:
        q, talk, _true = ASKED[i]
        first, begun = [], time.monotonic()
        try:
            out = brain.decide(q, history=talk, locale="te", location="Vuyyuru", on_text=lambda p: first.append(time.monotonic()) if p and not first else None) or {}
        except Exception as error:  # noqa: BLE001
            out = {"reply": "", "action": type(error).__name__}
        done = time.monotonic() - begun
        got[way, i] = {"reply": str(out.get("reply") or ""), "action": out.get("action"), "first": (first[0] - begun) if first else done, "all": done}

    for way in WAYS:
        os.environ["ASKODOX_AUTO_STRONG_MODEL"] = "no" if way == WAYS[0] else "yes"
        svc.UniversalAIAssistantService._quick_thinking = classmethod(
            (lambda cls, model: {"thinking": {"type": "between_tools"}} if "sonnet" in str(model) else quick(cls, model)) if way == WAYS[2] else quick)
        with ThreadPoolExecutor(3) as pool:
            list(pool.map(lambda i: ask(way, i), range(len(ASKED))))
    svc.UniversalAIAssistantService._quick_thinking = classmethod(quick)

    model = os.environ.get("LIKE_JUDGE_MODEL", "claude-opus-5-6")

    def read(i: int) -> dict:
        q, talk, true = ASKED[i]
        order = list(WAYS)
        random.Random(i).shuffle(order)
        text = brain._call_claude(_JUDGE.format(q=q, talk=json.dumps(talk, ensure_ascii=False), true=true, answers="\n\n".join(
            f"=== {'ABC'[n]}\n{got[w, i]['reply'] or '(nothing)'}" for n, w in enumerate(order))), model=model, max_tokens=6000, timeout=150.0)
        found = re.search(r"\{.*\}", text or "", re.S)
        said = json.loads(found.group(0)) if found else {}
        return {w: said.get("ABC"[n]) or {"v": "unread", "why": ""} for n, w in enumerate(order)}

    with ThreadPoolExecutor(3) as pool:
        verdicts = list(pool.map(read, range(len(ASKED))))
    for i, (q, _talk, _true) in enumerate(ASKED):
        print(f"\n##### {q}", flush=True)
        for way in WAYS:
            g, v = got[way, i], verdicts[i][way]
            print(f"--- {way}: {v.get('v')} ({v.get('why')}) first={g['first']:.1f}s all={g['all']:.1f}s action={g['action']}\n{g['reply']}", flush=True)
    print("\n===== TOTAL", flush=True)
    wrong = {}
    for way in WAYS:
        marks = [verdicts[i][way].get("v") for i in range(len(ASKED))]
        wrong[way] = marks.count("wrong") + marks.count("unread")
        real = range(len(ASKED) - 2)
        print(f"{way:<18} right={marks.count('right')} thin={marks.count('thin')} wrong={marks.count('wrong')} unread={marks.count('unread')} | questions: first words "
              f"{statistics.median(got[way, i]['first'] for i in real):.1f}s (longest {max(got[way, i]['first'] for i in real):.1f}), whole {statistics.median(got[way, i]['all'] for i in real):.1f}s", flush=True)
    return int(wrong["new"] > 1 or wrong["new"] > wrong["until now"])


if __name__ == "__main__":
    raise SystemExit(main())
