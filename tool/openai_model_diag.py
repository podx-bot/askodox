"""DIAG ONLY (never merged): call each changed OpenAI path against the real API a few times and print answers + time."""
import io, os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "backend"))
from PIL import Image, ImageDraw
from app.services import openai_models
from app.services.universal_ai_assistant_service import UniversalAIAssistantService
from app.services.universal_image_service import UniversalImageService

key = os.environ.get("OPENAI_API_KEY", "").strip()
print("OPENAI_API_KEY set:", bool(key), "| model:", openai_models.TEXT_MODEL, flush=True)
if not key:
    sys.exit(2)

brain = UniversalAIAssistantService(None, api_key="", model="", openai_api_key=key)
def timed(label, fn):
    t = time.monotonic()
    try:
        out = fn()
        print(f"[{label}] {time.monotonic()-t:.1f}s OK -> {str(out)[:400]!r}", flush=True)
    except Exception as e:
        print(f"[{label}] {time.monotonic()-t:.1f}s FAIL -> {type(e).__name__}: {str(e)[:300]}", flush=True)

timed("health", lambda: brain.provider_health_check("openai"))
for q in ["1 kg టమాటా 40 రూపాయలు, 3 kg ఎంత?", "Best time to open a tea shop in a small town?"]:
    timed("json-brain", lambda q=q: brain._call_openai(
        'Answer ONLY JSON {"reply": "<short answer in the user language>"}. User: ' + q))
timed("write_text", lambda: brain.write_text("Telugu lo oka line: chicken shop ki welcome message.", max_tokens=200))
timed("write_text-2", lambda: brain.write_text("Write one short English sentence inviting customers to a xerox shop.", max_tokens=200))

img = Image.new("RGB", (480, 240), "white"); d = ImageDraw.Draw(img)
d.text((20, 30), "BILL  Rice 2 kg  120", fill="black"); d.text((20, 80), "Dal 1 kg  140", fill="black")
d.text((20, 130), "TOTAL 260", fill="black"); buf = io.BytesIO(); img.save(buf, "PNG"); png = buf.getvalue()
vision = UniversalImageService(api_key="", live_capture_service=None, pending_repository=None, openai_api_key=key)
for i in range(2):
    timed(f"vision-{i}", lambda: vision._analyze_openai(
        'Read this bill. Answer ONLY JSON {"items": [{"name": "", "qty": "", "price": 0}], "total": 0}', png, "image/png"))
