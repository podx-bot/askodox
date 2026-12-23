"""The owner's own scale display (encrypted on the way, never written out): what the scale reader says. Prints numbers only."""
import json, os, sys
sys.path.insert(0, "backend")
from app.services import ai_usage_meter, camera_eyes as ce
from app.services.universal_image_service import UniversalImageService
ai_usage_meter.install("/tmp/meter.db")
s = UniversalImageService("", "", None, None, client=None, anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])
from types import SimpleNamespace
me = SimpleNamespace(_device=lambda *a: None, _picture=lambda *a: None, _use=lambda *a: None,
                     _ask=lambda b, k, im, pics, prompt: s.analyze_with_prompt(pics, prompt)[0])
for name in "abcdef":
    pic = open(f"/tmp/own/{name}.jpg", "rb").read()
    print("READ", name, json.dumps([ce.CameraEyes.ask(me, "b", "u", "s", pic, "image/jpeg", s, 3)["kg"] for _ in range(6)]))
