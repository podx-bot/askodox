"""Files the app downloads on first use instead of carrying them in the Play bundle (speed fix 7, 2026-12-11).

The app keeps only what every user needs on day one. These files are fetched once, stored on the phone, and the
app falls back to the phone's own font / the light companion when a fetch fails:

* ``NotoSans<Script>-Regular.ttf`` / ``-Bold.ttf`` -- letters for the 8 scripts beyond Telugu, Devanagari, Ol Chiki and Meetei Mayek
  (SIL Open Font License, ``OFL.txt`` beside them).
* ``companion-engine.html`` -- the Human HD companion page (three.js + three-vrm).
* ``buddy-<animal>-<pose>-v1.webp`` -- the talking friend's pictures (owner 2026-12-12, docs/designs/askodox-buddy).
* ``pet-brownie-<action>-v1.mp4`` -- Brownie's sample pet videos (owner 2026-12-17).
* ``askodox-detect-v1.tflite`` / ``askodox-sound-v1.tflite`` -- the Camera AI object finder and sound finder (Google's
  EfficientDet-Lite0 and YAMNet, Apache 2.0, ``camera-ai-models-NOTICE.txt``); the app checks their sha256.

Public, read-only, fixed list: a name outside the list is a 404, so nothing else on disk can be reached.
"""
from __future__ import annotations

import os

from fastapi import APIRouter, HTTPException
from fastapi.responses import FileResponse

router = APIRouter(prefix="/api/app-files", tags=["app-files"])

APP_FILES_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
                             "assets", "app_files")

DOWNLOADED_FONT_FAMILIES = (
    "NotoSansBengali", "NotoSansGujarati", "NotoSansKannada", "NotoSansMalayalam", "NotoSansOriya",
    "NotoSansGurmukhi", "NotoSansTamil", "NotoSansArabic",
)

# The new look's letters (owner 2026-12-27, docs/designs/new-look; SIL Open Font License).
LOOK_FONT_FAMILIES = ("AnekTelugu",)

_TYPES = {".ttf": "font/ttf", ".html": "text/html; charset=utf-8", ".txt": "text/plain; charset=utf-8",
          ".tflite": "application/octet-stream", ".webp": "image/webp", ".mp4": "video/mp4", ".bin": "application/octet-stream"}

# Camera AI models (owner 2026-12-11, docs/designs/camera-ai-modes). A new model gets a NEW name (-v2), never the same
# name with other bytes: phones keep the file and check it against the sha256 in the app.
CAMERA_AI_MODELS = ("askodox-detect-v1.tflite", "askodox-sound-v1.tflite")

# The talking friend (docs/designs/askodox-buddy): 4 animals x 6 poses, transparent WebP. A changed picture gets a NEW
# name (-v2): phones keep the file they fetched.
BUDDY_ANIMALS = ("chick", "calf", "puppy", "elephant")
BUDDY_POSES = ("idle", "talk", "eat", "laugh", "sleepy", "cheer")
BUDDY_FILES = tuple(f"buddy-{animal}-{pose}-v1.webp" for animal in BUDDY_ANIMALS for pose in BUDDY_POSES)

# Brownie's sample pet videos (owner 2026-12-17: his own dog, AI-made from its photo, free for everyone). The app's list
# is lib/features/buddy/pet_videos.dart. A changed clip gets a NEW name (-v2).
PET_VIDEOS = ("biscuit", "milk", "chicken", "rice", "walk", "party", "hospital", "vaccine")
# Brownie as a talking friend (owner 2026-12-17, docs/designs/brownie-talks): short loops with no sound, cut from the clips
# above. A better talking loop goes in as pet-brownie-talk-v2.mp4: the app asks for -v2 first, so it needs no patch.
BROWNIE_LOOPS = ("idle", "talk", "laugh")
PET_VIDEO_FILES = tuple(f"pet-brownie-{name}-v1.mp4" for name in PET_VIDEOS + BROWNIE_LOOPS)
# Things Brownie does when asked, touched or left alone (owner 2026-12-17). A name here whose file is not in the folder
# yet is simply not there (404; `buddy_acts` never offers it): adding the file is enough, no patch.
BROWNIE_ACTS = ("tickle", "tail", "shake", "hungry", "joy", "sleep", "sing", "speech", "dance", "pat", "shy", "angry")
# A clip made better goes in as -v2; the app asks for -v2 of these first (brownie_face.dart).
BROWNIE_BETTER = ("talk", "chicken", "biscuit", "tickle")
BROWNIE_ACT_FILES = tuple(f"pet-brownie-{name}-v1.mp4" for name in BROWNIE_ACTS) + tuple(
    f"pet-brownie-{name}-v2.mp4" for name in BROWNIE_BETTER)
BROWNIE_STILLS = tuple(f"buddy-puppy-{pose}-v2.webp" for pose in BUDDY_POSES)

# One saree shape for every saree (owner 2026-12-25, docs/designs/saree-360) and the owner's two sarees: cloth + front picture. A changed file
# gets a NEW name (-v2).
SAREE_FILES = ("saree-drape-v1.bin",) + tuple(f"saree-{name}{kind}-v1.webp" for name in ("wine", "blue") for kind in ("", "-front"))

# The opening pages (owner 2027-01-02, docs/designs/opening-pages): the app's list is `askodoxOpeningPictures` (opening_look.dart). A
# changed picture gets a NEW name (-v2).
OPENING_FILES = tuple(f"opening-{name}-v1.webp" for name in ("welcome", "buy", "sell", "join", "code", "bag", "owner", "voice")) + (
    # A small bag, so that the name stands out (owner 2027-01-02); phones without the newest patch still ask for v1.
    "opening-welcome-v2.webp", "opening-bag-v2.webp")

ALLOWED = frozenset(
    [f"{family}-{weight}.ttf" for family in DOWNLOADED_FONT_FAMILIES + LOOK_FONT_FAMILIES for weight in ("Regular", "Bold")]
    + ["companion-engine.html", "OFL.txt"]
    + list(CAMERA_AI_MODELS) + ["camera-ai-models-NOTICE.txt"]
    + list(BUDDY_FILES) + list(BROWNIE_STILLS) + list(PET_VIDEO_FILES)
    + list(BROWNIE_ACT_FILES) + list(SAREE_FILES) + list(OPENING_FILES)
)


@router.get("/{name}")
def app_file(name: str) -> FileResponse:
    if name not in ALLOWED:
        raise HTTPException(status_code=404, detail="Not found")
    path = os.path.join(APP_FILES_DIR, name)
    if not os.path.isfile(path):
        raise HTTPException(status_code=404, detail="Not found")
    # Fonts never change under the same name; the page may, so it is re-checked daily.
    max_age = 86400 if name.endswith(".html") else 30 * 86400
    headers = {"Cache-Control": f"public, max-age={max_age}", "X-Content-Type-Options": "nosniff",
               "Access-Control-Allow-Origin": "*"}
    if name.endswith(".html"):
        # The app reads the page's text and runs it in its own WebView; a browser opening this URL on the API
        # domain gets it sandboxed (no scripts, no cookies of this origin).
        headers["Content-Security-Policy"] = "sandbox"
    return FileResponse(path, media_type=_TYPES[os.path.splitext(name)[1]], headers=headers)
