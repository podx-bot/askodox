"""The owner's own shop photos (blurred before they came, encrypted on the way, never written out): what the plan look
says, three times. Prints words and numbers only."""
import json, os, sys
sys.path.insert(0, "backend")
from app.services import ai_usage_meter, business_kit, camera_eyes, camera_plan_look as cpl
from app.services.universal_image_service import UniversalImageService
ai_usage_meter.install("/tmp/meter.db")
s = UniversalImageService("", "", None, None, client=None, anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])
sub = business_kit.sub("chicken")
opts = cpl.options(camera_eyes.plan_for(sub.get("kind") or "general", sub["flows"], ["chicken"]))
print("OPTIONS", [o["key"] for o in opts])
P = [open(f"/tmp/own/p{i}.jpg", "rb").read() for i in (1, 2, 3)]
def look(pics):
    with ai_usage_meter.collect() as rows:
        payload, _ = s.analyze_with_prompt([(p, "image/jpeg") for p in pics], cpl.prompt_for(len(pics), opts, []))
    return cpl.clean_look(payload, list(range(1, len(pics) + 1)), opts), [(r["input_tokens"], r["output_tokens"]) for r in rows]
for r in range(3):
    print("TOGETHER", r + 1, json.dumps(look(P)))
    for i, p in enumerate(P):
        print("ALONE", r + 1, i + 1, json.dumps(look([p])))
    payload, _ = s.analyze_with_prompt([(open("/tmp/own/digits.jpg", "rb").read(), "image/jpeg")], camera_eyes.ASK_PROMPT)
    print("DIGITS", r + 1, json.dumps(payload), camera_eyes.clean_kg(payload))
