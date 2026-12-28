"""OpenAI model ids ASKODOX uses, in ONE place.

OpenAI shuts models down on fixed dates (https://developers.openai.com/api/docs/deprecations). A shut-down id answers
404 on every call, so the OpenAI fallback of the chat brain and of picture reading silently stops working.

2026-12-22: ``gpt-5`` was shut down on 2026-12-11 (production logs: ``IMAGE BRAIN provider=openai model=gpt-5 status=failed
404``). OpenAI's listed replacement is ``gpt-6.2-sol`` (same tier: $2 / $10 per million tokens, text + pictures, Responses
API). GPT-4o / GPT-4.1 (shut down 2027-01-14) were never used here.

Change a model: edit ``TEXT_MODEL`` here (or set env ``OPENAI_TEXT_MODEL`` / ``OPENAI_VISION_MODEL`` on Railway), add its
price to ``ai_usage_meter.DEFAULT_PRICES``, and add the old id to ``RETIRED`` once OpenAI shuts it down -- the guard test
``tests/test_openai_models_not_retired.py`` then fails if any code default still names it.
"""

TEXT_MODEL = "gpt-6.2-sol"  # chat brain fallback + picture reading fallback (Responses API, text + images)

# Ids OpenAI has shut down or will shut down soon (exact ids; dated snapshots match by prefix in the guard test).
RETIRED = (
    "gpt-5",            # 2026-12-11 -> gpt-6.2-sol
    "gpt-5-mini",       # 2026-12-11 -> gpt-6.1-terra
    "gpt-5-nano",       # 2026-12-11 -> gpt-6-luna
    "gpt-5-pro",        # 2026-12-11
    "o3",               # 2026-12-11
    "o4-mini",          # 2026-10-23
    "gpt-4o",           # 2027-01-14 -> gpt-6-luna
    "gpt-4o-mini",      # 2027-01-14
    "gpt-4.1",          # 2027-01-14
    "gpt-4.1-mini",     # 2027-01-14
    "gpt-image-1",      # 2026-10-23
    "gpt-image-1-mini", # 2026-12-01
    "gpt-image-1.5",    # 2026-12-01
    "gpt-image-2",      # 2027-02-10 (gpt-image-2.5-sunburst is NOT retired)
    "tts-1",            # 2027-01-06
    "tts-1-hd",         # 2027-01-06
    "whisper-1",        # 2027-02-26
)
