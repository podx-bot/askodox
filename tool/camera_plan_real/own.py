"""The owner's own scale display (encrypted on the way, never written out): what the scale reader says. Prints numbers only."""
import json, os, sys
sys.path.insert(0, "backend")
from app.services import ai_usage_meter, camera_eyes as ce
from app.services.universal_image_service import UniversalImageService
ai_usage_meter.install("/tmp/meter.db")
s = UniversalImageService("", "", None, None, client=None, anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])
for name in ("raw", "far", "level", "digits"):
    pic = open(f"/tmp/own/{name}.jpg", "rb").read()
    for d in (3, None):
        out = []
        for _ in range(5):
            payload, _x = s.analyze_with_prompt([(pic, "image/jpeg")], ce.ask_prompt(d))
            out.append([payload.get("shown") if isinstance(payload, dict) else payload, ce.clean_kg(payload, d)])
        print("READ", name, d, json.dumps(out))
