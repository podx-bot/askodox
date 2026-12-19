import os, sys, json
sys.path.insert(0, os.getcwd())
from fastapi.testclient import TestClient
from server import app
from app.services import scene_draw, explainer
_draw = scene_draw.draw
def draw(items, setting, title, emoji=None):
    print("SCENE", json.dumps({"setting": setting, "title": title, "items": items}, ensure_ascii=False))
    return _draw(items, setting, title, emoji)
scene_draw.draw = draw
for name in ("draw_scene", "draw_count_scene", "draw_fraction_scene", "draw_times_scene"):
    real = getattr(explainer, name)
    def wrap(*a, _real=real, _name=name, **k):
        print("CARDS", _name, str(a[-1])[:60])
        return _real(*a, **k)
    setattr(explainer, name, wrap)
c = TestClient(app)
CAPS = ["suggestions", "answer_card", "chat_cards", "app_actions", "search_gate"]
def ask(msg, name, history=None):
    b = c.post("/api/in-app/assistant", json={"message": msg, "locale": "te", "history": history or [], "capabilities": CAPS,
                                               "location": "Vuyyuru"}).json()
    print(f"\n=== {name} | {msg}\naction={b.get('action')}\nREPLY:", (b.get("reply") or "").replace("\n", " / ")[:500],
          "\nCHIPS:", b.get("suggestions"), "\nPICS:", len(b.get("story_pictures") or []))
    return b
q1 = "నాకు నెలకి ఇరవై వేల జీతం. ఖర్చులు పోను ఎలా పొదుపు చేయాలి?"
for n in (1, 2):
    first = ask(q1, f"salary{n}")
    ask("నేను ఇంటివద్ద ఆరు వేలు కడతాను ఇప్పుడు ఆ లెక్క మార్చి చెప్పు", f"rent{n}",
        [{"role": "user", "text": q1}, {"role": "assistant", "text": first.get("reply") or ""}])
