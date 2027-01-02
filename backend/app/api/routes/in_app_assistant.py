from __future__ import annotations

from typing import Any

from fastapi import APIRouter, File, Form, HTTPException, Request, Response, UploadFile
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool

import hashlib
import json
import logging
import re
import time
import os

from app.repositories.hybrid_support_repository import SupportEscalationRepository
from app.services.buyer_guide_gate import wants_buying_guide
from app.services import chat_stages
from app.services.session_tokens import verify_token

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/in-app", tags=["in-app-assistant"])


class AssistantTurn(BaseModel):
    role: str
    text: str


# The app adds facts to the person's words (the Customer Care screen list, what a photo / file holds). Owner phone
# 2026-12-22: the care list grew past 6000 letters, so EVERY "talk to Customer Care" was refused (422) with no answer.
MAX_CHAT_MESSAGE = 16000


class GuidePageIn(BaseModel):
    key: str = Field(min_length=1, max_length=40, pattern=r"^[a-z0-9_.\-]+$")
    name: str = Field(min_length=1, max_length=120)


class PageInFront(BaseModel):
    """The page whose bottom bar these words came from (owner 2026-12-25: one brain for every page's bar)."""
    title: str = Field(default="", max_length=120)
    steps: list[str] = Field(default_factory=list, max_length=12)
    business_id: str = Field(default="", max_length=60)
    # The pages this person can open now (their shop's kit decides): more than the chat's own list of actions.
    pages: list[GuidePageIn] = Field(default_factory=list, max_length=200)


class WorkNow(BaseModel):
    """Where the person stands in the app (owner 2026-12-28): the work chosen on the chat box's button, the shop in view
    and what the app itself has just asked them. Context for the AI, never a limit."""
    agent: str = Field(default="", max_length=30)
    shop: str = Field(default="", max_length=64)
    asked: str = Field(default="", max_length=40)
    # A bill card, a yes / no or a sum is open on the screen: no question of another kind now.
    open: bool = False
    # "asked" = the last answer was the question "for which of them?" / "to buy or to sell?"; "held" = they went back by hand, this talk stays.
    whose: str = Field(default="", max_length=10)


class AssistantRequest(BaseModel):
    message: str = Field(min_length=1, max_length=MAX_CHAT_MESSAGE)
    locale: str = ""
    history: list[AssistantTurn] = Field(default_factory=list)
    # Saved/default location the app already knows for this user, if any.
    # When present, the assistant must not ask the user for location again.
    location: str = Field(default="", max_length=300)
    # What the options on screen were searched for (the brain's facts at that
    # search), so a later detail that does not change them never re-searches.
    searched_for: dict[str, Any] = Field(default_factory=dict)
    # One-time advice memory: concerns already raised in this conversation
    # (the ledger the previous answer returned), so the brain never repeats
    # a warning without new information, an explicit ask or a critical risk.
    advice_given: list[dict[str, Any]] = Field(default_factory=list, max_length=20)
    # What this app build can render (e.g. "meaning_tags"); older builds send
    # nothing and get replies without the new markers.
    capabilities: list[str] = Field(default_factory=list, max_length=40)
    # Set when the words came from a page's bottom bar, not from the chat room.
    page: PageInFront | None = None
    # Sent by apps that know the chosen work (nothing sent = nothing known).
    work: WorkNow | None = None
    # The language the app's own buttons and pages are in; sent by apps that can change it from an answer (screen_language.py).
    screens: str = Field(default="", max_length=12)


class AssistantDecision(BaseModel):
    reply: str
    domain: str
    transactional: bool
    action: str = ""
    # A page's bar cannot draw this (results, a card, a file): the app takes the same words to the Home chat.
    to_chat: bool = False
    # The key of ``page.pages`` the person asked to open; the app opens it.
    open_page: str = ""
    # The in-chat card the AI chose (owner 2026-12-11; only for apps that send capability chat_cards): "" = none.
    chat_card: str = ""
    confidence: float = 0.0
    source: str = "universal_ai"
    entities: dict[str, Any] = Field(default_factory=dict)
    # Decision brain mode: advice (reasoning, no result cards), commerce
    # (search / act), follow_up (about options already shown) or chat.
    mode: str = "chat"
    # Conversation Decision Brain: accumulated state, whether a search is
    # justified now (None = the model gave no readiness; the app keeps its
    # offline rule), the ONE next question and the consolidated search subject.
    state: dict[str, Any] = Field(default_factory=dict)
    search_ready: bool | None = None
    next_question: str | None = None
    search_subject: str | None = None
    ready_reason: str = ""
    new_need: bool = False
    # APK 1305: deterministic conversation-relation layer output. The app
    # retires the active result deck when the subject changed or the turn is
    # a genuine new topic, and answers comparison/result_action turns from
    # the options on screen instead of starting a new search.
    conversation_relation: str = "unknown"
    subject_changed: bool = False
    # Added 2026-09-16 (round 9, roadmap Phase 1: "Reconnect what already
    # works"). BuyerIntelligenceService.build_buying_guide() is a real,
    # tested service that already existed but was only ever wired into the
    # WhatsApp pipeline, which ordinary users can no longer reach. See
    # buyer_guide_gate.py for exactly when this gets filled in -- it is
    # None for every non-buying message, so existing clients that ignore
    # this field see no change at all.
    buying_guide: dict[str, Any] | None = None
    # Present only for time-sensitive questions: whether live web evidence
    # verified the answer, and which sources (never claimed when unverified).
    grounding: dict[str, Any] | None = None
    # Honesty guard (live_lookup.guard_reply) reasons for THIS reply, e.g.
    # unbacked_nonexistence -- recorded as a knowledge gap; [] when none.
    honesty: list[str] = Field(default_factory=list)
    # The concern raised in THIS reply (key, summary, severity, repeated,
    # allowed) and the conversation's updated advice ledger for the app to
    # send back next turn. None / [] for turns that raise no concern.
    advice: dict[str, Any] | None = None
    advice_ledger: list[dict[str, Any]] = Field(default_factory=list)
    # Chat actions (chat_actions.py): ONE app destination the user asked to
    # open / do ({key, route, label}); the app shows a button, the user taps.
    # Only for apps that send the ``app_actions`` capability.
    app_action: dict[str, str] | None = None
    # Buy / sell switch (owner 2026-11-21): "seller" / "buyer" when the brain offers a one-tap switch to the other
    # side of the app (the person asked for that side's work); the app shows a button, the person taps.
    switch_mode: str | None = None
    # ... and which of their businesses the app stands in from this answer on (my_places.py); "" = it stays.
    switch_shop: str = ""
    # What their yes put into the phone's own shelf (a warranty: {id, item, shop, bought_on, until}); the app saves it. Only for apps that send ``keep_on_phone``.
    keep: list[dict[str, Any]] = Field(default_factory=list)
    # The app's own buttons and pages get this language now: a code, "auto" = like the phone, "" = as they are.
    app_language: str = ""
    # The voice that says payments gets this language: on this phone, and in the shop ``payment_voice_shop`` (the server has changed that one). "" = it stays.
    payment_voice: str = ""
    payment_voice_shop: str = ""
    # A shop on ASKODOX named by the person: its menu as a card inside the chat (capability ``shop_menu``).
    shop_menu: dict[str, Any] | None = None
    # Shopping mode ON and no ASKODOX shop had it: the reply is from outside ASKODOX (the app labels the results).
    outside_askodox: bool = False
    # Master command round 2: tax / GST, fraud & market reality and smart
    # tricks attach here (intelligence_gate.py) -- deterministic, sourced,
    # only when the user's own words ask; never a separate bot.
    intelligence: dict[str, Any] | None = None
    # AI Credits (pay-as-you-go, OFF until staff set rates): what this answer cost, or why it was not answered.
    credits: dict[str, Any] | None = None
    # Smart Answer chips (reply_suggestions.py): 2-5 short things the user can tap to say next.
    # Only for apps that send the ``suggestions`` capability; [] otherwise.
    suggestions: list[str] = Field(default_factory=list)
    # One-screen answer card (answer_card.py, owner 2026-11-24): headline + voice, tabs, quick replies with their
    # follow-ups, risk meter for photo / SMS checks. Only for apps that send the ``answer_card`` capability.
    card: dict[str, Any] | None = None
    # The language this answer was written in (the person's own: script or romanized, else the app's locale).
    reply_language: str = ""
    # The answer is still being read again (answer_checker.py, staff and testers): the app asks /answer-check/{id} for its end.
    check_id: str = ""
    # Explainer engine (owner 2026-12-03): one picture per '@@' story slide, [{caption, url}] in slide order --
    # the scene with its part lit, or the step drawn on the person's own photo. Older apps ignore it.
    story_pictures: list[dict[str, str]] = Field(default_factory=list)


# "Near me" words a model may put in entities.location: a relative place, never a town to filter shops by.
_NEAR_WORDS = {"nearby", "near me", "near", "here", "around", "around me", "local", "my area", "this area", "my location",
               "current location", "near my place", "close by", "closeby"}


# Owner 2026-12-06 security check: every chat answer costs ASKODOX real AI money, and an unsigned caller pays nothing,
# so a script could burn the AI budget. Limits per signed-in person, per address for unsigned callers, and one cap
# for ALL unsigned callers together. Normal use stays far below them.
CHAT_LIMITS = {"user_minute": 40, "user_day": 1500, "anon_minute": 30, "anon_day": 400, "anon_all_hour": 3000}


def _chat_guard(request: Request) -> None:
    import os

    from app.services import rate_limit

    def lim(name: str) -> int:
        try:
            return max(1, int(os.getenv(f"ASKODOX_CHAT_LIMIT_{name.upper()}", "") or CHAT_LIMITS[name]))
        except ValueError:
            return CHAT_LIMITS[name]

    user = ""
    if (request.headers.get("authorization") or "").strip():
        try:
            from app.api.routes.in_app_deal import _authenticated_app_user

            user = _authenticated_app_user(request)
        except Exception:
            user = ""
    if user:
        rate_limit.check_key(user, "chat_user", limit=lim("user_minute"))
        rate_limit.check_key(user, "chat_user_day", limit=lim("user_day"), window_seconds=86_400)
        return
    rate_limit.check(request, "chat_anon", limit=lim("anon_minute"))
    rate_limit.check(request, "chat_anon_day", limit=lim("anon_day"), window_seconds=86_400)
    try:
        rate_limit.check_key("*", "chat_anon_all", limit=lim("anon_all_hour"), window_seconds=3600)
    except HTTPException:
        raise HTTPException(status_code=429, detail="Please sign in to keep chatting") from None


@router.post("/assistant", response_model=AssistantDecision)
def assistant_decision(payload: AssistantRequest, request: Request) -> AssistantDecision:
    _chat_guard(request)
    return _checked(payload, request, _assistant_answer(payload, request))


def _held_for(request: Request, tell: Any) -> Any:
    """Staff and testers: an answer with money in it is held from the first figure on until it was read again. None = everybody else."""
    from app.services import answer_checker

    try:
        return answer_checker.Held(tell) if answer_checker.for_them(request.app.state.container, _signed_user(request)) else None
    except Exception:  # noqa: BLE001
        return None


def _checked(payload: AssistantRequest, request: Request, decision: AssistantDecision, held: Any = None) -> AssistantDecision:
    """Staff and testers' turns are read again at once (answer_checker.py): an answer with money in it goes out repaired, any other gets
    its right answer a moment later. Everybody else's, and a check that fails, go out as they are."""
    from app.services import answer_checker, exact_sums

    try:
        container, user = request.app.state.container, _signed_user(request)
        if answer_checker.for_them(container, user):
            facts = payload.message.partition(FACTS_MARK)[2].strip()
            words = _user_words(container.universal_ai_assistant_service, payload.message)
            told = decision.model_dump()
            now = answer_checker.begin(container, user, asked=words[:1000] + (f"\n{FACTS_MARK} {facts[:exact_sums.KEEP_FACTS]}" if facts else ""),
                                       history=[{"role": t.role, "text": t.text} for t in payload.history[-6:]], decision=told, language=decision.reply_language or payload.locale,
                                       cut=len(words) > 1000 or len(facts) > exact_sums.KEEP_FACTS)
            out = answer_checker.put_right(container, now, told, held)
            return decision if out is told else decision.model_copy(update={k: out[k] for k in ("reply", "suggestions", "next_question", "check_id")})
    except Exception:  # noqa: BLE001
        logger.warning("answer check: not done", exc_info=True)
    if held is not None:
        held.let_go()
    return decision


@router.get("/answer-check/{check_id}")
def answer_check_end(check_id: str, request: Request) -> dict:
    """The app asks a few times after an answer that carried ``check_id``: wait | ok | fixed + the words to add to the chat."""
    from app.services import answer_checker

    user = _signed_user(request)
    if not user:
        raise HTTPException(status_code=401, detail="Please sign in")
    return answer_checker.correction(request.app.state.container, user, check_id[:32])


@router.post("/assistant/stream")
async def assistant_decision_stream(payload: AssistantRequest, request: Request) -> Any:
    """The same answer as ``/assistant``, streamed as JSON lines so the app shows a long
    answer (how-to guide / advice) word by word while it is written:
    ``{"type":"delta","text":...}`` pieces, ``{"type":"reset"}`` when a started answer is
    replaced by a fallback, and ONE final ``{"type":"final","decision":{...}}`` -- exactly
    the ``/assistant`` JSON, which the app treats as the real answer.

    The words come from the writing thread to the event loop: an answer being written holds none of the server's hands
    (app/api/hands.py; before 2026-12-28 forty open chats stopped every bill and order)."""
    await run_in_threadpool(_chat_guard, request)
    import asyncio
    import json
    import threading

    from fastapi.responses import StreamingResponse

    loop = asyncio.get_running_loop()
    pieces: "asyncio.Queue[tuple[str, Any]]" = asyncio.Queue()

    def tell(kind: str, value: Any = None) -> None:
        try:
            loop.call_soon_threadsafe(pieces.put_nowait, (kind, value))
        except RuntimeError:  # the server is closing: nobody reads any more
            pass

    held = await run_in_threadpool(_held_for, request, tell)
    say = held or tell

    def on_text(piece: str | None) -> None:
        say("reset") if piece is None else say("delta", piece)

    # The streamed reply is complete (the rest of the decision is still being written): {"type":"text_done"}.
    # Older apps ignore an unknown type.
    on_text.text_done = lambda: say("text_done")  # type: ignore[attr-defined]
    # A live search is starting: one short "let me check" line the app may say at once ({"type":"hold","text":...}).
    on_text.hold = lambda text: tell("hold", text)  # type: ignore[attr-defined]
    # A real long step starts now (web search, pictures, a file ...): {"type":"stage","stage":name} for the app's status
    # line (owner 2026-12-10). Older apps ignore it.
    on_text.stage = lambda name: tell("stage", name) if name in chat_stages.STAGES else None  # type: ignore[attr-defined]

    def work() -> None:
        try:
            decision = _checked(payload, request, _assistant_answer(payload, request, on_text=on_text), held)
        except Exception:
            logger.exception("in_app_assistant.stream failed")
            decision = AssistantDecision(reply="", domain="UNKNOWN", transactional=False, action="",
                                         confidence=0.0, source="fallback")
        try:
            tell("final", json.dumps({"type": "final", "decision": decision.model_dump()}, ensure_ascii=False))
        finally:
            tell("end")

    from app.services import ai_usage_meter

    threading.Thread(target=ai_usage_meter.carry(work), name="assistant-stream", daemon=True).start()

    async def lines():
        while True:
            kind, value = await pieces.get()
            if kind == "end":
                return
            if kind == "delta":
                yield json.dumps({"type": "delta", "text": value}, ensure_ascii=False) + "\n"
            elif kind == "reset":
                yield '{"type": "reset"}\n'
            elif kind == "text_done":
                yield '{"type": "text_done"}\n'
            elif kind == "hold":
                yield json.dumps({"type": "hold", "text": value}, ensure_ascii=False) + "\n"
            elif kind == "stage":
                yield json.dumps({"type": "stage", "stage": value}) + "\n"
            else:
                yield value + "\n"

    return StreamingResponse(lines(), media_type="application/x-ndjson",
                             headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


def _page_words(page: PageInFront, said: str = "") -> str:
    """The page in front, after the person's own words (``_APP_CONTEXT_MARKERS`` keeps it out of every word check)."""
    from app.services.romanized_language import script_language
    from app.services.universal_ai_assistant_service import _LANGUAGE_NAMES

    # Real check 2026-12-25: a Hindi question on a page was answered in Telugu. The note's last line names the language.
    named = _LANGUAGE_NAMES.get(script_language(said) or "")
    return (
        "\n\nASKODOX page in front: " + (page.title.strip() or "a page of the app") + "\n"
        + ("What this page does: " + " ".join(s.strip()[:300] for s in page.steps if s.strip()) + "\n" if page.steps else "")
        + "They said this on the bar at the bottom of that page. 'This page', 'here' and 'this' mean that page. If they ask what "
        "it is or how to use it, answer from what the page does, in plain words with one everyday example. Any other question "
        "is answered as always; never describe a way through menus."
        + ("\nPAGES (key = name): " + "; ".join(f"{p.key} = {p.name}" for p in page.pages) + "\nOnly when they ask to OPEN, go to or "
           "be SHOWN another page: action open_page with no chat_card and no app_action, say in one short line that you are opening it, and end `reply` "
           "with [[page:KEY]] (a key of this list, chosen by the page THEY name, in any language, not the page they are on; s. = their shop's pages, b. = their own as a customer). "
           "Bill words from a shop mean the page that MAKES a bill (s.bill) unless they say old bills. "
           "Saying you open it without [[page:KEY]] opens nothing: never leave it out." if page.pages else "")
        + (f"\nThe person wrote in {named}: `reply` is in {named}, in its own script." if named else "")
    )


_OPEN_PAGE = re.compile(r"\s*\[+\s*page\s*:\s*([A-Za-z0-9_.\-]+)\s*\]+", re.IGNORECASE)


def _take_open_page(decision: dict, page: PageInFront) -> tuple[dict, str]:
    """The page key off the words; only a page the app offered counts."""
    reply = str(decision.get("reply") or "")
    found = next((k for k in (m.lower() for m in _OPEN_PAGE.findall(reply)) if any(k == p.key for p in page.pages)), "")
    return {**decision, "reply": _OPEN_PAGE.sub("", reply).strip()}, found


def _ask_open_page(service: Any, user_words: str, page: PageInFront) -> str:
    """The AI chose to open a page and did not say which (real check 2026-12-25: "opening it", and nothing opened): ONE tiny
    question for the key."""
    try:
        said = service.write_text(
            "Pages of an app (key = name): " + "; ".join(f"{p.key} = {p.name}" for p in page.pages)
            + f"\nThe person asked: {user_words[:300]}\nWhich page do they want opened? Answer with its key only, or none.", max_tokens=30)
    except Exception:
        logger.exception("page key failed")
        return ""
    words = re.findall(r"[a-z0-9_.\-]+", str(said or "").lower())
    return next((p.key for p in page.pages if p.key in words), "")


def _for_the_chat_room(decision: dict, user_words: str) -> bool:
    """The AI chose something only the chat room can draw or make."""
    from app.services import ai_choice

    # "story" is how the AI marks any how-to answer: on a page's bar that stays a short spoken answer.
    return bool(decision.get("transactional") or decision.get("shop_menu") or decision.get("chat_card")
                or ai_choice.chosen_make(decision, user_words) not in ("", "story"))


def _assistant_answer(payload: AssistantRequest, request: Request, on_text: Any = None) -> AssistantDecision:
    """The chat's answer; around it the language of the app's own buttons (screen_language.py): a plain yes / change / no to our one question about
    it is heard first, what they said about it goes to the app with the answer, and when the question is due it stands under an ordinary answer."""
    from app.services import screen_language

    screens = screen_language.of(payload.screens)
    user = _signed_user(request) if screens and payload.page is None else ""
    words = _user_words(request.app.state.container.universal_ai_assistant_service, payload.message) if user else ""
    told = _screens_answer(request, user, words, payload, screens) if user else None
    if told is not None:
        if on_text is not None:
            on_text(told.reply)
        return told
    spoken = _screens_due(request, user, words, payload, screens) if user else ""
    heard: dict[str, str] = {}
    out = _chat_answer(payload, request, on_text, languages=heard)
    to, pays = heard.get("app", ""), heard.get("pays", "")
    if to or pays:
        print(f"ASKODOX SCREENS: to={to or '-'} on={screens} payments={pays or '-'} shop={int(bool(heard.get('shop')))}", flush=True)
        change = {**({"app_language": to} if to not in ("", screens, screen_language.ASK) else {}),
                  **({"payment_voice": pays, "payment_voice_shop": heard.get("shop", "")} if pays not in ("", screen_language.ASK) else {})}
        if screen_language.ASK in (to, pays) and (out.suggestions or screen_language.asks(out.reply)):
            change["suggestions"] = screen_language.choices(str(out.reply_language or "")[:2], screens if to == screen_language.ASK else "")
        return out.model_copy(update=change) if change else out
    return _screens_ask(request, user, words, out, spoken, screens) if spoken else out


def _screens_answer(request: Request, user: str, words: str, payload: AssistantRequest, screens: str) -> AssistantDecision | None:
    """The answer to a plain yes / change / no; said in other words, the small AI that hears the language hears it (``asked``)."""
    from app.services import screen_language, shop_talk

    try:
        last = payload.history[-1] if payload.history else None
        if last is None or last.role != "assistant" or not screen_language.asks(last.text):
            return None
        kept, key = shop_talk_store(request), user + shop_talk.SCREENS
        state = kept.peek(key)
        said = screen_language.heard(state, words, last.text) if state else ""
        if not said:
            return None
        kept.save(key, None)
        print(f"ASKODOX SCREENS: asked={state['to']} said={said}", flush=True)
        return AssistantDecision(reply=state[{"yes": "yes", "no": "no", "change": "which"}[said]], domain="GENERAL", transactional=False, action="app_language", confidence=1.0,
                                 source="universal_ai", search_ready=False, app_language=state["to"] if said == "yes" else "", reply_language=state["to"],
                                 suggestions=screen_language.choices(state["to"], screens) if said == "change" else [])
    except Exception:
        logger.exception("screens: answer failed")
        return None


def _shop_voice(request: Request, user: str, language: str, shop: str) -> tuple[str, str]:
    """The voice that says payments, in the shop they stand in, or the only shop they own: (the shop whose setting was changed now, why a shop's stays:
    screen_language.STAYS). Only its owner changes it; the phone's own voice is the app's work."""
    if not user:
        return "", ""
    try:
        from app.api.routes import pos
        from app.services.pos_store import PosError

        owned = [b["id"] for b in pos._store(request).my_businesses(user) if b.get("role") == "owner"]
        shop = shop or (owned[0] if len(owned) == 1 else "")
        if not shop:
            return "", "which" if owned else ""
        if shop not in owned:
            return "", "owner"
        try:
            pos._payment_alerts(request).update_settings(shop, user, {"language": language})
            return shop, ""
        except PosError:
            return "", "owner"
    except Exception:
        logger.exception("payment voice: the shop's language")
        return "", ""


def _screens_due(request: Request, user: str, words: str, payload: AssistantRequest, screens: str) -> str:
    """The language to ask about under this answer, or ''."""
    from app.services import screen_language

    try:
        spoken = screen_language.due(str(request.app.state.container.settings.database_path), user, words, screens, screen_language.today())
        # Options, a card or a yes of something else on the screen: not now.
        busy = payload.searched_for or "suggestions" not in payload.capabilities or (payload.work is not None and (payload.work.open or payload.work.asked)) or FACTS_MARK in payload.message
        return "" if busy else spoken
    except Exception:
        logger.exception("screens: due failed")
        return ""


def _screens_ask(request: Request, user: str, words: str, out: AssistantDecision, spoken: str, screens: str) -> AssistantDecision:
    from app.services import crisis_support, prepared, screen_language, shop_talk

    try:
        service, db = request.app.state.container.universal_ai_assistant_service, str(request.app.state.container.settings.database_path)
        if not screen_language.ordinary(out) or str(out.reply_language or "")[:2].lower() != spoken or crisis_support.crises_in(words) or not getattr(service, "any_model", False):
            return out
        import threading

        from app.services.ai_usage_meter import carry

        told: list[Any] = []
        writing = threading.Thread(target=carry(lambda: told.append(screen_language.write(service, words, out.reply, spoken, screens))), name="screens-ask", daemon=True)
        writing.start()
        writing.join(screen_language.WAIT)  # the finished answer waits for nobody longer than this
        said = told[0] if told else None
        screen_language.note(db, user, screen_language.today(), asked=said is not None)
        print(f"ASKODOX SCREENS: due={spoken} asked={int(said is not None)}", flush=True)
        if said is None:
            return out
        shop_talk_store(request).save(user + shop_talk.SCREENS, said)
        return out.model_copy(update={"reply": prepared.joined(out.reply, said["ask"]), "suggestions": said["chips"], "entities": {**out.entities, "asked_screens": spoken}})
    except Exception:
        logger.exception("screens: asking failed")
        return out


def _chat_answer(payload: AssistantRequest, request: Request, on_text: Any = None, languages: dict[str, str] | None = None) -> AssistantDecision:
    from app.services import deep_think, paid_guard

    # The talk so far comes from the phone: only its last part, each turn no longer than a message may be. Cut, never
    # refused: older phones send long talks.
    payload = payload.model_copy(update={"history": [
        turn if len(turn.text) <= MAX_CHAT_MESSAGE else turn.model_copy(update={"text": turn.text[:MAX_CHAT_MESSAGE]})
        for turn in payload.history[-40:]]})
    deep_think.ask_first(lambda: paid_guard.allowed(request, "deep"))
    page = payload.page
    if page is not None:
        payload = payload.model_copy(update={"message": payload.message + _page_words(page, payload.message)})
    container: Any = request.app.state.container
    service = container.universal_ai_assistant_service
    history = [{"role": turn.role, "text": turn.text} for turn in payload.history[-12:]]
    # Command Center switch (Phase 20): with the AI assistant disabled the
    # app keeps working through its deterministic flow (same as model-down).
    decision = None
    metered = None
    preparer: _Preparer | None = None  # what could be kept for them, made ready beside the answer
    from app.services import answer_card, auto_language, romanized_language, voice_tags

    capabilities = [str(c)[:30] for c in payload.capabilities]
    chat_stages.bind(getattr(on_text, "stage", None))  # route hooks below say their real long steps
    user_words = _user_words(service, payload.message)
    # The AI hears the language of every turn itself (auto_language.py, owner 2027-01-01: "as in Claude, it changes by itself"). Here only
    # the language to keep when the words show none, and a first guess for what runs before the AI. A language picked in the menu is the
    # language of the screens ("lang_lock" of older apps means nothing any more).
    typed_script = romanized_language.script_language(user_words)
    # Owner 2026-12-16: "I type in English letters, but I can read only Telugu letters" -- the person's own choice.
    from app.services import read_script
    db_path, reader = str(container.settings.database_path), _signed_user(request)
    about: list[list[str]] = []  # what ASKODOX remembers about them, read once for one question

    def about_them() -> list[str]:
        if not about:
            about.append(_user_memory(request))
        return about[0]

    wish, keep, theirs = auto_language.keep(db_path, reader, history, payload.locale, earlier=about_them)
    sure = auto_language.settled(user_words, keep if theirs else "")
    from app.services import screen_language

    # Their words about the language of the app's own buttons, also right after we asked about it: the same small call hears those.
    screens = screen_language.of(payload.screens)
    last = str(history[-1]["text"]).rstrip().rsplit("\n", 1)[-1][-300:] if screens and history and history[-1]["role"] == "assistant" else ""
    asked = last if screen_language.asks(last) and auto_language.about_language(last) else ""
    hearing = None if read_script.tapped(user_words) else auto_language.listener(service, user_words, history, wished=wish, known=keep if theirs else "", phone=payload.locale, asked=asked)
    from app.services import romanized_reading
    # Owner 2026-11-29 ("kotta" read as Kottayam): an Indian language in English letters goes to the brain in its own script too, so it
    # reads the MEANING (one Sarvam transliteration call, no word lists); asked beside the hearing.
    own_script = romanized_reading.Reading(str(getattr(getattr(container, "settings", None), "sarvam_api_key", "") or ""), user_words,
                                           keep) if _accepts(service.decide, "reading") else None
    # Heard first (about half a second), then everything below is in their language.
    app_language, pays, listening = "", "", time.monotonic()
    spoke = hearing.result() if hearing is not None else {}
    if hearing is not None:
        app_language = screen_language.ASK if spoke.get("app") == screen_language.ASK else screen_language.of(spoke.get("app"))
        pays = screen_language.voice_of(spoke.get("pays")) if "payment_voice" in capabilities and screens else ""
        if app_language or pays:  # about the buttons, or the voice that says payments: no wish for the answers
            hearing.heard = spoke = {**spoke, "wish": ""}
        print(f"ASKODOX HEARD: shows={spoke.get('shows') or '-'} before={spoke.get('before') or '-'} wish={spoke.get('wish') or '-'} keep={keep or '-'} "
              f"known={int(theirs)} meant={int(bool(spoke.get('means')))} ms={int((time.monotonic() - listening) * 1000)}", flush=True)
    locale = (hearing.language(known=theirs) if hearing is not None else "") or wish or sure or typed_script or keep
    if app_language or pays:  # "no, in Hindi" is said in Telugu; only the name of a language: the talk goes on in theirs
        locale = (keep if len(auto_language.words_of(user_words)) < 2 else sure or typed_script) or locale
    app_language = app_language if screens else ""
    shop_here = page.business_id if page is not None else payload.work.shop if payload.work is not None else ""
    voiced, stays = _shop_voice(request, reader, pays, shop_here if "seller_mode" in capabilities else "") if pays not in ("", screen_language.ASK) else ("", "")
    if languages is not None:
        languages.update({"app": app_language, "pays": pays, "shop": voiced})
    auto_language.learn(db_path, reader, sure or spoke.get("shows", ""), user_words, spoke.get("wish"))
    letters = read_script.choice(db_path, reader, user_words, history)
    if read_script.tapped(user_words):
        read_script.save(db_path, reader, letters)
        # the chip is one fixed sentence: the talk so far says which language it is about
        keep = locale = read_script.language_of(user_words if letters == read_script.NATIVE else "", keep) or locale
    capabilities = [c for c in capabilities if c not in ("lang_lock", auto_language.KEEP_LETTERS)]
    if letters:
        capabilities.append(read_script.CAPS[letters])
    elif not sure and auto_language.wrote_native(history):
        capabilities.append(auto_language.KEEP_LETTERS)
    if (letters != read_script.NATIVE and sure and not typed_script and (app_language or pays or not romanized_language.names_a_language(user_words))
            and romanized_language.romanized_language(user_words)):
        capabilities.append("romanized_reply")
    if (app_language or pays) and not spoke.get("more"):  # nothing else was asked: no big call, no page
        line = screen_language.say(service, app_language, screens, str(locale or "")[:2].lower(), letters == read_script.NATIVE or (letters != read_script.LATIN and bool(typed_script)),
                                   pays, stays)
        if on_text is not None:
            on_text(line)
        return AssistantDecision(reply=line, domain="GENERAL", transactional=False, action="app_language", confidence=1.0, source="universal_ai", search_ready=False, reply_language=str(locale or ""))
    work = payload.work
    languages_told = screen_language.line(app_language, screens) + screen_language.voice_line(pays, stays)
    from app.services import poster_shop, work_now

    if page is None and work is not None and "marketing_cards" in capabilities and poster_shop.tapped(user_words) == "post":
        # The chip under the poster: the post card with that very picture (its yes / change / no), no AI asked.
        return AssistantDecision(reply="", domain="GENERAL", transactional=False, action="shop_post", confidence=1.0, source="universal_ai",
                                 chat_card="skill", entities={"skill": "shop_post"}, search_ready=False, reply_language=str(locale or ""))
    if page is None and work is not None and poster_shop.tapped(user_words) == "better" and poster_shop.last(db_path, reader):
        # The same words in the next design: no AI asked, nothing charged.
        card, redone = _with_files(request, container, service, None, {"reply": user_words, "make": "poster", "suggestions": []}, user_words, locale, payload)
        if card:
            return AssistantDecision(reply=str(card.get("headline") or ""), domain="GENERAL", transactional=False, action="create_poster", confidence=1.0,
                                     source="universal_ai", search_ready=False, suggestions=redone["suggestions"], card=card,
                                     reply_language=str(locale or ""))
    if page is None and work is not None:
        photo_step = _photo_asked_for(poster_shop.last(db_path, reader), user_words)
        if photo_step:  # our own chip, or a bare yes / no while the price of the AI photo is the open question
            card, told = _poster_photo(request, container, service, None, {"reply": "", "suggestions": []}, user_words, locale, payload, photo_step)
            return AssistantDecision(reply=str((card or {}).get("headline") or told["reply"]), domain="GENERAL", transactional=False,
                                     action="create_poster", confidence=1.0, source="universal_ai", search_ready=False,
                                     suggestions=told["suggestions"], card=card, reply_language=str(locale or ""))
    standing = work_now.prompt_block(work.agent, seller="seller_mode" in capabilities, asked=work.asked,
                                     poster=poster_shop.last(db_path, reader, within=1800)) if work is not None else ""
    # A shop talk that is going on (dues, stock, prices, bills, orders, staff): their next words go straight there, no routing first.
    # A photo sent now is not something the talk can see: the chat reads it.
    # They went back to Me by hand: the shop talk that was going on does not pull them in again.
    left = work is not None and work.whose == "held" and "buyer_mode" in capabilities
    talked = None
    if not languages_told:  # the app's own language is no matter of any of them
        talked = None if left or "Attachment facts:" in payload.message else _shop_talk(request, service, user_words, locale, history, started=True, in_view=shop_here, capabilities=capabilities)
        talked = talked or _work_talk(request, service, user_words, locale, history, started=True)
        talked = talked or _to_pay(request, service, user_words, locale, history, started=True, message=payload.message, capabilities=capabilities)
        talked = talked or _keep(request, service, user_words, locale, history, started=True, message=payload.message, capabilities=capabilities)
    if talked:
        return talked
    from app.services import exact_sums, prepared, to_pay_talk
    # "Add 123 to it" right after a sum goes straight back to the calculator (real model 2026-12-29: once it went to the advisor instead).
    try:
        summed = "" if FACTS_MARK in payload.message else _sums_go_on(request, service, user_words, payload.message, locale, history)
    except exact_sums.ToPay:  # "save this bill, I pay on Monday": straight there, the planner once answered it with how-to steps
        summed, talked = "", _to_pay(request, service, user_words, locale, history, message=payload.message, capabilities=capabilities)
        if talked:
            return talked
    if summed:
        if on_text is not None:
            on_text(summed)
        return _sum_said(summed, locale)
    # Answers library (owner 2026-11-30): the same general question in the same language -> the answer kept from
    # the first time, no AI cost. Never for personal, live or ongoing-conversation questions (answer_library.py).
    from app.services import answer_library
    lib_key = None
    memory: list[str] | None = None  # read once for one question: here, or below for the model
    try:
        needs_live = bool(getattr(service, "_needs_lookup", lambda _m: True)(user_words))
        from app.services import photo_video

        # Only an answer made from these words ALONE may be kept for the next person: a photo's facts, a place or what is
        # on the screen are not in the key (full audit 2026-12-28).
        alone = " ".join(payload.message.split()) == " ".join(str(user_words).split()) and not payload.searched_for \
            and not payload.location.strip()
        if page is None and not standing and not languages_told and alone and answer_library.eligible(user_words, payload.history, capabilities, needs_live) \
                and not photo_video.asks_to_make(user_words):
            # What ASKODOX remembers about this person goes to the model with the words: such an answer is theirs alone.
            # It is never kept for the next person, and they never get an answer made for somebody else.
            memory = about_them()
            if not memory:
                lib_key = answer_library.key(user_words, locale, capabilities)
                kept = answer_library.library(container).get(lib_key) or answer_library.library(container).similar(
                    user_words, locale, capabilities)
                if kept:
                    return AssistantDecision(**{"reply_language": locale, **kept, "source": "library"})
    except Exception:
        lib_key = None
    if _feature_enabled(container, "ai.assistant"):
        metered = _reserve_credits(request, payload.locale, capabilities,
                                   deep=_asks_bigger_job(user_words, payload.history))
        if metered and metered.get("blocked"):
            return AssistantDecision(reply=metered["reply"], domain="UNKNOWN", transactional=False, action="",
                                     confidence=0.0, source="credits", credits=metered["credits"])
        # searched_for only when the app sent it: other decide() implementations
        # (fallbacks, fakes) keep their older signature.
        extra = {"searched_for": payload.searched_for} if payload.searched_for else {}
        if payload.advice_given:
            extra["advice_given"] = payload.advice_given
        if capabilities:
            extra["capabilities"] = capabilities
        if memory is None:
            memory = about_them()
        # What can be kept for them (prepared.py): for signed-in people in the chat room.
        keeps = page is None and bool(reader) and bool(getattr(service, "anthropic_api_key", "")) and _accepts(service.decide, "keep")
        if memory and _accepts(service.decide, "user_memory"):
            extra["user_memory"] = memory
        # Self-correction: staff-approved corrections about the same thing go to the brain.
        trade = _business_lessons(request)
        if trade:
            lib_key = None  # know-how for this person's own kind of shop: not everybody's answer
        lessons = _lessons(container, payload.message) + trade
        if lessons and _accepts(service.decide, "lessons"):
            extra["lessons"] = lessons
        if own_script is not None:
            reading = romanized_reading.both(own_script.result(str(locale or "").lower().split("-")[0]), spoke.get("means") or "")
            if reading:
                extra["reading"] = reading
        if (standing or languages_told) and _accepts(service.decide, "work_now"):
            extra["work_now"] = (standing or "") + languages_told
        if languages_told and _accepts(service.decide, "app_language"):
            extra["app_language"] = app_language or pays
        from app.services import my_places

        # Their own businesses by name (owner 2027-01-02): the app stands in Me or in one of them and goes along with the words.
        places = _places(request, work.shop if work is not None else "", busy=bool(work is not None and (work.asked or work.open or work.whose))) \
            if page is None and my_places.CAPABILITY in capabilities and _accepts(service.decide, "places") else None
        if places is not None:
            extra["places"] = places
            lib_key = lib_key if not places["rows"] else None  # knows their shops' names: nobody else's answer
        from app.services import ai_choice

        # Chat cards (owner 2026-12-11): only the cards THIS caller may get, only for apps that draw them.
        cards = _chat_cards(request, payload, capabilities)
        if cards and _accepts(service.decide, "chat_cards"):
            extra["chat_cards"] = cards
        if getattr(service, "anthropic_api_key", ""):
            extra["capabilities"] = [*capabilities, exact_sums.CAPABILITY, *([to_pay_talk.CAPABILITY] if _signed_user(request) else []),
                                     *([prepared.CAPABILITY] if keeps else [])]
        if on_text is not None and _accepts(service.decide, "on_text"):
            extra["on_text"] = voice_tags.wrap_on_text(on_text) if voice_tags.enabled() else on_text

        if keeps:
            preparer = _Preparer(request, service, user_words, str(locale or "te")[:2].lower(), history, capabilities, reader,
                                 facts=service.attachment_facts_of(payload.message) if FACTS_MARK in payload.message else "")
            extra["keep"] = preparer.start

        def think() -> Any:
            return service.decide(payload.message, history=history, locale=locale, location=payload.location, **extra)

        photo_facts = service.attachment_facts_of(payload.message) if "Attachment facts:" in payload.message else ""
        decision = think()

        def keep(begin: dict | None = None) -> AssistantDecision | None:
            """The keeping talk answers in place of the brain (None: not for it)."""
            kept = _go_along(_keep(request, service, user_words, locale, history, message=payload.message, capabilities=capabilities, begin=begin), decision)
            if kept:
                _release_credits(request, metered) if metered else None
                if on_text is not None:
                    on_text(None)
                    on_text(kept.reply)
            return kept

        if decision and decision.get("action") == "keep":  # they ask for a reminder, a warranty or a list, or about one that is kept
            if "seller_mode" in capabilities and "shop_talk" in cards and _names_theirs(request, _signed_user(request), user_words):
                # "Gave Lakshmi tablets for 2 months, remind me": she stands in the shop's list, so the shop's books hear it first (they hand back what is not theirs).
                talked = _go_along(_shop_talk(request, service, user_words, locale, history, in_view=shop_here, facts=photo_facts, capabilities=capabilities), decision)
                if talked:
                    _release_credits(request, metered) if metered else None
                    return talked
            talked = keep()
            if talked:
                return talked
            keeps = False
            extra.pop("keep", None)
            preparer.start()  # no wish of theirs after all, but a fact that may be worth keeping
            decision = think()
        if decision and decision.get("to_pay"):
            talked = _to_pay(request, service, user_words, locale, history, message=payload.message, capabilities=capabilities)
            _go_along(talked, decision)  # a bill of their home said on the shop's side: the app goes along
            if talked:
                if on_text is not None:
                    on_text(None)
                    on_text(talked.reply)
                return talked
            extra["capabilities"] = [c for c in extra["capabilities"] if c != to_pay_talk.CAPABILITY]
            decision = think()
        elif to_pay_talk.perhaps(decision) and not (preparer is not None and preparer.result()):  # made ready already: offered under the answer
            talked = _to_pay(request, service, user_words, locale, history, message=payload.message, capabilities=capabilities)
            _go_along(talked, decision)
            if talked:
                if on_text is not None:
                    on_text(None)
                    on_text(talked.reply)
                return talked
            talked = keep() if keeps else None  # no money to pay: an ordinary reminder, kept here and not as a skill
            if talked:
                return talked
        # What a photo sent with these words shows goes along (owner 2026-12-29: the talk answered about a photo it never got).
        if decision and decision.get("chat_card") == "partner_join":  # no form where the talk is on (owner 2026-12-27)
            talked = _work_talk(request, service, user_words, locale, history)
            if talked:
                _release_credits(request, metered) if metered else None
                return talked
        if decision and decision.get("chat_card") == "fare":
            needed = _needed_now(request, decision, user_words, locale, capabilities)
            if needed:
                _release_credits(request, metered) if metered else None
                return needed
        if decision and decision.get("switch_mode") == "buyer" and decision.get("chat_card") in ("shop_talk", "skill"):
            # Buying for themselves AND a card of their own shop: the buyer wins (owner 2026-12-30: "I want chicken" was told that
            # the shop has no broiler rate).
            extra["chat_cards"] = tuple(c for c in cards if c not in ("shop_talk", "skill"))
            decision = think()
        about = str((decision or {}).get("switch_shop") or "") or shop_here  # the business the words are about
        if decision and decision.get("chat_card") == "shop_talk":
            _release_credits(request, metered) if metered else None  # the shop's own books are free for ever
            talked = _shop_talk(request, service, user_words, locale, history, in_view=about, facts=photo_facts, capabilities=capabilities)
            if talked:
                return _go_along(talked, decision)
            # The helper could not: the ordinary cards answer, as for everybody else.
            extra["chat_cards"] = tuple(c for c in cards if c != "shop_talk")
            decision = think()
        elif decision and "shop_talk" in cards and _bought_bill_known(request, decision, payload):
            # The bill was read or told before: the talk saves it, a fresh card would ask for the photo again (owner 2026-12-25).
            talked = _shop_talk(request, service, user_words, locale, history, in_view=about, facts=photo_facts, capabilities=capabilities)
            if talked:
                _release_credits(request, metered) if metered else None
                return _go_along(talked, decision)
        elif decision and "shop_talk" in cards and "seller_mode" in capabilities and not languages_told and (
                ai_choice.unsure_of_shop(decision)
                or (decision.get("action") == "answer_app_question" and decision.get("switch_mode") != "buyer" and _names_theirs(request, _signed_user(request), user_words, items=True))
                or (_REMINDER_ACTION.search(str(decision.get("action") or "").lower()) and _names_theirs(request, _signed_user(request), user_words))):
            # The chat would ask back or open a page ("where did we put the rice?" got the way to the items page, real model 2027-01-02); the helper has the books and may know (it hands back what is not its own).
            talked = _shop_talk(request, service, user_words, locale, history, in_view=about, facts=photo_facts, capabilities=capabilities)
            if talked:
                _release_credits(request, metered) if metered else None
                return _go_along(talked, decision)

        if decision and decision.get("sums"):
            try:
                summed = _sums_talk(service, user_words, payload.message, locale, history, request=request)
            except exact_sums.ToPay:
                summed, talked = "", _to_pay(request, service, user_words, locale, history, message=payload.message, capabilities=capabilities)
                if talked:
                    if on_text is not None:
                        on_text(None)
                        on_text(talked.reply)
                    return talked
            if summed:
                if on_text is not None:
                    on_text(None)  # words of the routing AI already shown are taken back
                    on_text(summed)
                return _sum_said(summed, locale)
            extra["capabilities"] = capabilities  # it could not, or it was no sum: the chat answers itself
            decision = think()
        if page is not None and decision:
            decision, open_page = _take_open_page(decision, page)
            if not open_page and page.pages and decision.get("action") == "open_page" and not decision.get("app_action"):
                open_page = _ask_open_page(service, user_words, page)
            if open_page:
                _release_credits(request, metered) if metered else None
                return AssistantDecision(reply=decision["reply"], domain="GENERAL", transactional=False, action="open_page",
                                         confidence=1.0, source="universal_ai", open_page=open_page, reply_language=str(locale or ""))
        if page is not None and decision and _for_the_chat_room(decision, user_words):
            _release_credits(request, metered) if metered else None  # the chat room's own turn answers (and counts)
            return AssistantDecision(reply="", domain="GENERAL", transactional=False, action=str(decision.get("action") or ""),
                                     source="universal_ai", to_chat=True, reply_language=str(locale or ""))

        from app.services import assistant_health
        assistant_health.observe("conversation_intelligence", decision is not None,
                                 "" if decision is not None else "brain_unavailable_fallback")
        if decision is None:
            _brain_failed(container)
        # The user's message says the last reply was wrong -> it goes to staff review (the brain's own `corrected`
        # flag counts too, so a complaint in any wording is caught), and the wrong answer is never reused.
        _capture_typed_correction(container, request, payload, decision)

    if decision is None and metered:
        _release_credits(request, metered)  # no answer -> nothing spent
    if decision is None:
        # A crisis / illegal ask still gets its fixed help line or refusal when no model answered (owner 2026-11-29).
        from app.services import crisis_support
        safe = crisis_support.safe_reply_when_silent(user_words, locale)
        if safe:
            return AssistantDecision(reply=safe, domain="GENERAL", transactional=False, action="",
                                     confidence=0.5, source="safety")
        # Safe degradation: do not invent an AI action when the model is unavailable.
        # The app can fall back to its existing deterministic flow.
        return AssistantDecision(
            reply="",
            domain="UNKNOWN",
            transactional=False,
            action="",
            confidence=0.0,
            source="fallback",
        )

    # Owner 2026-12-06: the spoken answer carries the feeling of each sentence (Eleven v4 audio tags). The brain may
    # start a sentence with ONE tag; voice_tags.take keeps it off the screen and gives it back to /voice/speak.
    if isinstance(decision.get("reply"), str) and "[" in decision["reply"]:
        decision = {**decision, "reply": voice_tags.take(decision["reply"])}
    entities = decision.get("entities") or {}
    subject = str(entities.get("subject") or "").strip() or None
    buying_guide: dict[str, Any] | None = None
    if wants_buying_guide(
        domain=decision.get("domain", ""),
        action=decision.get("action", ""),
        message=payload.message,
        subject=subject,
    ):
        guide_context = {"location": payload.location} if payload.location else None
        buying_guide = container.buyer_intelligence_service.build_buying_guide(
            subject, guide_context
        )

    intelligence = _intelligence(payload.message, locale, decision)
    override = None
    if intelligence is not None:
        from app.services.intelligence_gate import override_reply

        override = override_reply(intelligence, locale)
    if override:
        decision = {**decision, "reply": override, "mode": "advice", "transactional": False, "search_ready": False}
    decision = _own_shop_order(request, payload, decision)
    from app.services import script_match
    if decision.get("letters") in read_script.CAPS and read_script.really_asked(user_words):  # said in their own words: kept from now on
        letters = decision["letters"]
        read_script.save(db_path, reader, letters)
    if letters == read_script.NATIVE or (not letters and typed_script and typed_script == str(locale)[:2]):
        # ... and a question in Telugu script is never answered in English letters (owner test 2026-12-17)
        if isinstance(decision.get("reply"), str) and not romanized_language.names_a_language(user_words):
            decision = {**decision, "reply": read_script.to_native(service, user_words, locale, decision["reply"])}
    elif isinstance(decision.get("reply"), str) and auto_language.KEEP_LETTERS not in capabilities:
        # Typed in English letters but answered in a native script (the model ignored the SCRIPT RULE, or a fixed
        # Telugu header was added by _own_shop_order above): one rewrite in English letters, only then.
        decision = {**decision, "reply": script_match.rewrite(service, user_words, decision["reply"])}

    if isinstance(decision.get("reply"), str):
        decision = {**decision, "reply": auto_language.without_talk_of_letters(decision["reply"], user_words)}
    if not letters and "suggestions" in capabilities and not any(
            romanized_language.romanized_language(t["text"]) for t in history if t["role"] != "user"):
        # ONE offer, under the first such answer of a chat, until the person has chosen.
        chip = read_script.offer(user_words, locale, str(decision.get("reply") or ""),
                                 heard=str(locale or "")[:2])
        if chip and decision.get("action") != "ask_side":  # "for which of them?" has its own answers and no others
            others = [c for c in decision.get("suggestions") or [] if c != chip]
            decision = {**decision, "suggestions": [chip, *others][:5]}

    _record_knowledge_gap(container, decision, payload)
    _learn_about_me(request, service, user_words)
    decision = _with_idea_check(request, container, service, decision, user_words, locale, payload)
    if not override:
        decision = _with_stock_check(request, container, service, decision, user_words, locale, payload)
    if preparer is not None and (decision.get("app_action") or {}).get("key") in _KEPT_PAGES and preparer.result():
        decision = {k: v for k, v in decision.items() if k != "app_action"}  # the offer under the answer is that very thing, made ready
    decision = _with_skill(request, container, service, decision, user_words, locale, payload)
    if page is None:
        decision = _with_story_pictures(request, container, service, decision, user_words, locale, payload)
    else:
        decision = {**decision, "reply": re.sub(r"(?m)^\s*@@\s*", "", str(decision.get("reply") or ""))}
    decision = _with_photo_video(request, container, service, decision, user_words, locale, payload)
    card = None
    video_url = decision.pop("video_url", None)
    if video_url:
        # Owner phone test 2026-12-05: the photo video WAS made, but the reply went into an answer card that dropped the
        # link -- the video gets its own card with ONE open button (same way as the real-photo button), no card call.
        decision = {**decision, "reply": answer_card.without_mark(decision.get("reply", ""))}
        card = _add_action(None, decision, {"kind": "open_url", "label": _video_button_label(decision),
                                            "value": video_url})
    elif answer_card.chips_mode(capabilities):
        # Owner 2026-12-02: text + chips, no extra card call -- except a shared photo / SMS / file to check (the risk
        # card) and slides / sheet files (their download button lives on a card).
        facts = ""
        if hasattr(service, "attachment_facts_of"):
            try:
                facts = str(service.attachment_facts_of(payload.message) or "")
            except Exception:  # noqa: BLE001
                facts = ""
        if facts.strip():
            card = _answer_card(service, decision, payload.message, user_words)
        if not card or card.get("kind") != "check":
            # Owner test 2026-12-17 (a biscuit packet: "what is this, what does it cost?"): a risk meter "be careful",
            # "what is your situation?" -- the big card is only for judging something; any other photo = plain answer.
            card = None
            decision = {**decision, "reply": answer_card.without_mark(decision.get("reply", ""))}
        card = _with_presentation_file(request, container, service, card, decision, user_words, locale)
        card = _with_sheet_file(request, container, service, card, decision, user_words, locale)
        card, decision = _with_files(request, container, service, card, decision, user_words, locale, payload)
    elif answer_card.wanted(capabilities):
        card = _answer_card(service, decision, payload.message, user_words)
        card = _with_presentation_file(request, container, service, card, decision, user_words, locale)
        card = _with_sheet_file(request, container, service, card, decision, user_words, locale)
        card, decision = _with_files(request, container, service, card, decision, user_words, locale, payload)
    else:
        # An app that cannot draw the card never sees the [[more]] mark.
        decision = {**decision, "reply": answer_card.without_mark(decision.get("reply", ""))}
    decision.pop("card", None)
    decision.pop("reply_language", None)
    ready = preparer.result() if preparer is not None and not card and intelligence is None and buying_guide is None else None
    if ready:
        offered = _offer_to_keep(request, reader, service, decision, ready, user_words, locale, letters)
        decision, lib_key = offered or decision, None if offered else lib_key
    if lib_key and answer_library.keepable(decision) and intelligence is None and buying_guide is None:
        try:
            answer_library.library(container).save(lib_key, user_words, locale, {**decision, "card": card, "reply_language": str(locale or "")},
                                                    capabilities)
        except Exception:
            pass
    return AssistantDecision(**decision, source="universal_ai", buying_guide=buying_guide, intelligence=intelligence,
                             credits=(metered or {}).get("credits"), card=card, reply_language=locale)


def _signed_user(request: Request) -> str:
    """The token-proven caller, or "" (never raises; no rate-limit bucket)."""
    try:
        from app.services.session_tokens import verify_token

        container = request.app.state.container
        header = request.headers.get("authorization") or ""
        bearer = header[7:].strip() if header.lower().startswith("bearer ") else ""
        return str(verify_token(bearer, container.settings.session_token_secret) or "") if bearer else ""
    except Exception:
        return ""


def _places(request: Request, in_view: str, busy: bool = False) -> dict[str, Any]:
    """The person's own businesses for the brain. ``in_view`` = the one the app stands in, or stood in last; ``busy`` = the app waits for
    something it asked: no other question now."""
    from app.api.routes import pos_frontdesk as desk_routes
    from app.services import my_places

    user = _signed_user(request)
    rows = my_places.of(desk_routes._store(request), user) if user else []
    return {"rows": rows, "in_view": in_view if any(r["id"] == in_view for r in rows) else "", "busy": busy}


def _names_theirs(request: Request, user: str, words: str, *, items: bool = False) -> bool:
    """Whether these words name somebody of their own shop's customer list (``items`` = or a thing it sells), in any script (never raises)."""
    try:
        from app.api.routes.pos_frontdesk import _store
        from app.services.name_sound import same, sounds

        store, said = _store(request), sounds(words[:300])
        for shop in store.my_businesses(user)[:8] if said else ():
            names = [c["name"] for c in store.customers(shop["id"], user)] if "customers" in (shop.get("permissions") or []) else []
            names += [p[key] for p in store.products(shop["id"], user) for key in ("name", "name_te") if p.get(key)] if items else []
            if any((name := sounds(one)) and any(same(name[0], word) for word in said) for one in names):
                return True
    except Exception:
        logger.exception("names_theirs failed")
    return False


def _go_along(talked: AssistantDecision | None, decision: dict) -> AssistantDecision | None:
    """Another talk answers in place of the brain: where the app goes is still what the brain heard."""
    if talked is not None:
        talked.switch_mode = decision.get("switch_mode") or talked.switch_mode
        talked.switch_shop = talked.switch_shop or str(decision.get("switch_shop") or "")
    return talked


def _has_shop(request: Request, user: str) -> bool:
    """Whether this person owns or works in a shop (never raises)."""
    try:
        from app.database.reader import read_conn

        return read_conn(request.app.state.container.settings.database_path).execute(
            "SELECT 1 FROM pos_members WHERE app_user_id = ? AND active = 1 LIMIT 1", (user,)).fetchone() is not None
    except Exception:
        return False


def _chat_cards(request: Request, payload: Any, capabilities: list[str]) -> tuple[str, ...]:
    """The in-chat cards this caller may get (design ai-decides-actions §2.3): none for older apps."""
    from app.services import ai_choice

    if ai_choice.CAPABILITY not in capabilities:
        return ()
    user = _signed_user(request)
    assisted = False
    if user:
        try:
            from app.api.routes.assisted_services import _flag_on, _svc

            assisted = bool(_svc(request).can_use(user, _flag_on(request), os.getenv("ASKODOX_OWNER_PHONE") or ""))
        except Exception:
            assisted = False
    open_order = bool((getattr(payload, "searched_for", None) or {}).get("open_order"))
    return ai_choice.allowed_cards(capabilities, signed_in=bool(user), open_order=open_order, assisted_on=assisted,
                                   has_shop=bool(user) and _has_shop(request, user),
                                   shop_talk=bool(user) and shop_talk_on(request, user))


def shop_talk_on(request: Request, user: str) -> bool:
    """The shop's books by talk instead of cards: staff and tester numbers first (owner sees it on his phone before
    everybody gets it); ``ASKODOX_SHOP_TALK`` = all | off changes that. Never raises."""
    mode = (os.getenv("ASKODOX_SHOP_TALK") or "testers").strip().lower()
    if mode == "off" or not user or not _has_shop(request, user):
        return False
    try:
        if not getattr(request.app.state.container.universal_ai_assistant_service, "anthropic_api_key", ""):
            return False
        from app.api.routes.test_runs import who_tests

        return mode == "all" or any(who_tests(request, user))
    except Exception:
        return False


def shop_talk_store(request: Request) -> Any:
    from app.services.shop_talk import TalkStore

    container = request.app.state.container
    kept = getattr(container, "shop_talk_store", None)
    if kept is None or kept.db_path != container.settings.database_path:
        kept = container.shop_talk_store = TalkStore(container.settings.database_path)
    return kept


def _bought_bill_known(request: Request, decision: dict, payload: Any) -> bool:
    """The AI chose the bought-bill card, but nothing has to be photographed: a read waits, or it was all told in words."""
    if decision.get("chat_card") != "skill" or (decision.get("entities") or {}).get("skill") != "shop_purchase_bill" or "Attachment facts:" in payload.message:
        return False
    try:
        if shop_talk_store(request).bill_reads(_signed_user(request)):
            return True
    except Exception:
        return False
    # A photo sent a moment ago and not read yet is still on the phone: the card reads it.
    return not any("Attachment facts:" in str(t.text or "") for t in payload.history[-6:])


def _upi_page(request: Request, business: str, user: str, paise: int) -> str:
    """The page with the shop's own UPI QR for this amount; "" when the shop has no UPI ID (the bill goes on without it)."""
    from app.api.routes import pos

    try:
        made = pos._payment_alerts(request).create_request(business, user, {"amount_paise": paise, "label": "Bill"})
        return str(pos._with_share(request, made).get("share_url") or "")
    except Exception:
        return ""


def _needed_now(request: Request, decision: dict, words: str, locale: str | None, capabilities: list[str]) -> AssistantDecision | None:
    """The AI heard that they want a ride / parcel taken: staff and testers go to the talk that really gets it (demand_real), with their own words;
    everybody else keeps the fare card. Nothing is asked of anybody before their yes there."""
    from app.services import chat_actions

    user = _signed_user(request)
    if not user or not {chat_actions.CAPABILITY, chat_actions.AUTO_OPEN_CAPABILITY} <= set(capabilities):
        return None
    try:
        from app.api.routes.test_runs import who_tests

        if not any(who_tests(request, user)):
            return None
    except Exception:
        return None
    from urllib.parse import quote

    # The app opens only a plain link (askodoxIsInternalRoute): no "+", no "~", no "..".
    said = quote(words[:400], safe="").replace(".", "%2E").replace("~", "%7E")
    lang = str(locale or "te")[:2].lower()
    reply = {"te": "సరే, తెరుస్తున్నాను. వివరాలు చూసి అవును అన్నాకే ఎవరినైనా అడుగుతాను.",
             "hi": "ठीक है, खोल रही हूँ। आपके हाँ कहने के बाद ही किसी से पूछूँगी।"}.get(lang, "All right, opening it. Nobody is asked before you see it and say yes.")
    return AssistantDecision(reply=reply, domain="GENERAL", transactional=False, action="open_page", confidence=1.0, source="universal_ai", search_ready=False,
                             app_action={"key": "needed_now", "route": f"/shopkeeper-talk?mode=demand&real=1&say={said}",
                                         "label": {"te": "రైడ్ / డెలివరీ మాట్లాడదాం", "hi": "सवारी / डिलीवरी"}.get(lang, "Ride / delivery")}, reply_language=str(locale or ""))


FACTS_MARK = "Attachment facts:"


def _sum_said(reply: str, locale: str | None) -> AssistantDecision:
    return AssistantDecision(reply=reply, domain="GENERAL", transactional=False, action="exact_sums", confidence=1.0, source="universal_ai",
                             search_ready=False, reply_language=str(locale or ""))


def _sums_go_on(request: Request, service: Any, words: str, message: str, locale: str | None, history: list[dict]) -> str:
    """The last thing said here was a sum: these words go to the calculator first (it hands back what is no sum). "" = not so."""
    from app.services import shop_talk

    user = _signed_user(request)
    if not user or not history or not getattr(service, "anthropic_api_key", ""):
        return ""
    try:
        state = shop_talk_store(request).get(user + shop_talk.SUMS)
        if not state or not shop_talk.goes_on(state, words, history):
            return ""
    except Exception:
        logger.exception("exact_sums: store failed")
        return ""
    return _sums_talk(service, words, message, locale, history, request=request)


def _sums_talk(service: Any, words: str, message: str, locale: str | None, history: list[dict], request: Request | None = None) -> str:
    """A sum worked out by the calculator, in words; "" = not a sum or it failed (the chat answers)."""
    from app.services import exact_sums, shop_talk, shopkeeper_talk

    begun, code = time.monotonic(), str(locale or "te")[:2].lower()
    try:
        said = exact_sums.turn(words, ask=shopkeeper_talk.asker(service), facts=service.attachment_facts_of(message), before=history,
                               language=shop_talk._LANG.get(code, "the language they write in, in its own script."), script=shop_talk._SCRIPT.get(code)) or ""
    except exact_sums.ToPay:
        if request is not None and _signed_user(request):
            shop_talk_store(request).save(_signed_user(request) + shop_talk.SUMS, None)
            raise
        said = ""
    except Exception:
        logger.exception("exact_sums: turn failed")
        said = ""
    if request is not None and (user := _signed_user(request)):
        try:
            shop_talk_store(request).save(user + shop_talk.SUMS, {"last": said} if said else None)
        except Exception:
            logger.exception("exact_sums: store failed")
    print(f"ASKODOX SUMS: ok={bool(said)} ms={int((time.monotonic() - begun) * 1000)}", flush=True)
    return said


def _shop_talk(request: Request, service: Any, words: str, locale: str | None, history: list[dict],
               started: bool = False, in_view: str = "", facts: str = "", capabilities: Any = ()) -> AssistantDecision | None:
    """One turn of the shop talk, or None (not for it / it failed: the chat goes on as before). ``started`` = only when a talk
    is going on and these words follow it."""
    from app.services import chat_actions, my_places, shop_talk, shopkeeper_talk

    user = _signed_user(request)
    if not user:
        return None
    try:
        kept = shop_talk_store(request)
        state = kept.get(user)
        if started and (not state or not shop_talk.goes_on(state, words, history)):
            return None
        if not shop_talk_on(request, user):
            return None
        from app.api.routes import pos_frontdesk as desk_routes
        from types import SimpleNamespace

        from app.api.routes.notices import Reach
        from app.api.routes.shop_cameras import _service as camera_service
        from app.services import camera_jobs, runs_out
        from app.api.routes.pos import _bill_photo, _online_sync

        shop = in_view or (state.get("hint") or {}).get("shop") or state.get("shop") or ""
        desk = shop_talk.Desk(user, store=desk_routes._store(request), bills=desk_routes._bills(request),
                              attendance=desk_routes._att(request), dues=desk_routes._dues_with_auto(request), front=desk_routes._desk(request),
                              in_view=shop, after=lambda business, items: _online_sync(request, business, items),
                              qr=lambda business, paise: _upi_page(request, business, user, paise), buys=_bill_photo(request), reads=kept, reach=Reach(request, user),
                              eyes=SimpleNamespace(jobs=camera_jobs.service(request.app.state.container), cameras=camera_service(request)),
                              out=runs_out.RunsOut(desk_routes._store(request)))
        desk.fills = chat_actions.SHOP_READY in (capabilities or ())
        # Words from another part of the chat are no part of this talk.
        if not shop_talk.goes_on({**state, "hint": None}, words, history):
            state = {}
        begun = time.monotonic()
        done = shop_talk.turn(state, words, desk, ask=shopkeeper_talk.asker(service), language=str(locale or "te")[:2].lower(),
                              before=history, facts=facts)
        done = runs_out.also(done, desk, str(locale or "te")[:2].lower()) if done else done
        print(f"ASKODOX SHOP TALK: calls={done['calls'] if done else 0} ms={int((time.monotonic() - begun) * 1000)} "
              f"waits={bool(done and done['state']['waiting'])} wrote={done['wrote'] if done else 0} left={done is None}", flush=True)
        kept.save(user, {**done["state"], "shop": shop} if done else None)
        if not done:
            return None
    except Exception:
        logger.exception("shop_talk: turn failed")
        return None
    if done.get("page"):  # a page of its own does this one: the app opens it with the line
        return AssistantDecision(reply=done["reply"], domain="GENERAL", transactional=False, action="open_app_screen", confidence=1.0, source="universal_ai",
                                 app_action=chat_actions.resolve(done["page"], str(locale or "te").startswith("te"), chat_actions.keys_for(capabilities) or False),
                                 search_ready=False, suggestions=[], reply_language=str(locale or ""))
    return AssistantDecision(reply=done["reply"], domain="GENERAL", transactional=False, action="shop_talk", confidence=1.0,
                             source="universal_ai",  # the app shows only the sources it knows as the AI's answer
                             chat_card="shop_talk", search_ready=False, suggestions=done["chips"],
                             entities={**({"billed_shop": done["billed"]} if done.get("billed") else {}),  # made now, on this phone
                                       **({"made_bills": done["bills"]} if done.get("bills") else {}),  # the app draws the paper
                                       **({"wrote": str(done["wrote"])} if done.get("wrote") else {}),
                                       **({"waits": "yes"} if done["state"].get("waiting") else {})},  # the page in front reads again
                             switch_shop=done["business"] if done["business"] != in_view and my_places.CAPABILITY in (capabilities or ()) else "",
                             reply_language=str(locale or ""))


def _work_talk(request: Request, service: Any, words: str, locale: str | None, history: list[dict], started: bool = False) -> AssistantDecision | None:
    """One turn of joining to work (driver, delivery, work at homes), or None: the join card comes as before. Staff and testers first."""
    from fastapi import HTTPException

    from app.services import shop_talk, shopkeeper_talk, work_talk
    from app.services.pos_store import PosError

    user = _signed_user(request)
    if not user:
        return None
    try:
        kept = shop_talk_store(request)
        key = f"{user}{shop_talk.WORK}"
        state = kept.get(key)
        if started and (not state or not shop_talk.goes_on(state, words, history)):
            return None
        mode = (os.getenv("ASKODOX_WORK_TALK") or "testers").strip().lower()
        from app.api.routes.test_runs import who_tests

        if mode == "off" or not getattr(service, "anthropic_api_key", "") or not (mode == "all" or any(who_tests(request, user))):
            return None
        from app.api.routes import delivery

        def said(call: Any, *args: Any) -> Any:
            try:
                return call(*args)
            except HTTPException as error:
                detail = error.detail if isinstance(error.detail, dict) else {"message": str(error.detail)}
                raise PosError(error.status_code, str(detail.get("code") or "work"), str(detail.get("message") or "")) from None

        class Work:
            def record(self) -> Any:
                return delivery.my_partner(request)["partner"]

            def send(self, data: dict) -> Any:
                return said(delivery.update_partner if self.record() else delivery.apply_partner, delivery.PartnerBody(**data), request)

            def switch(self, on: bool) -> Any:
                return said(delivery.set_availability, delivery.AvailabilityBody(available=on), request)

        if not shop_talk.goes_on(state, words, history):
            state = {}
        done = work_talk.turn(state, words, Work(), ask=shopkeeper_talk.asker(service), language=str(locale or "te")[:2].lower(), before=history)
        print(f"ASKODOX WORK TALK: calls={done['calls'] if done else 0} wrote={done['wrote'] if done else 0} left={done is None}", flush=True)
        kept.save(key, done["state"] if done else None)
        if not done:
            return None
    except Exception:
        logger.exception("work_talk: turn failed")
        return None
    return AssistantDecision(reply=done["reply"], domain="GENERAL", transactional=False, action="work_talk", confidence=1.0, source="universal_ai",
                             chat_card="shop_talk", search_ready=False, suggestions=done["chips"], reply_language=str(locale or ""))


def _to_pay(request: Request, service: Any, words: str, locale: str | None, history: list[dict], started: bool = False,
            message: str = "", capabilities: tuple[str, ...] | list[str] = (), begin: bool = False) -> AssistantDecision | None:
    """One turn about what they have to pay (keep it, remind, paid), or None: not for it, or it failed and the chat goes on."""
    from datetime import datetime, timezone

    from app.api.routes import due_reminders
    from app.services import one_setup, shop_talk, shopkeeper_talk, to_pay_talk

    user = _signed_user(request)
    if not user or not getattr(service, "anthropic_api_key", ""):
        return None
    try:
        kept, key = shop_talk_store(request), user + shop_talk.TO_PAY
        state = kept.get(key)
        goes_on = bool(state) and shop_talk.goes_on(state, words, history)
        if started and not goes_on:
            return None
        done = to_pay_talk.turn(state if goes_on or begin else {}, words, due_reminders.service(request.app.state.container), user, ask=shopkeeper_talk.asker(service),
                                language=str(locale or "te")[:2].lower(), now=datetime.now(timezone.utc), before=history,
                                facts=service.attachment_facts_of(message) if FACTS_MARK in message else "",
                                way=one_setup.way(one_setup.TO_PAY, str(locale or "te"), capabilities) or one_setup.way(one_setup.TO_PAY, "en", capabilities), begin=begin)
        print(f"ASKODOX TO PAY: wrote={done['wrote'] if done else 0} waits={bool(done and done['state']['waiting'])} left={done is None}", flush=True)
        kept.save(key, done["state"] if done else None)
    except Exception:
        logger.exception("to_pay: turn failed")
        return None
    if not done:
        return None
    return AssistantDecision(reply=done["reply"], domain="GENERAL", transactional=False, action="to_pay", confidence=1.0, source="universal_ai",
                             app_action=one_setup.button(one_setup.TO_PAY, str(locale or "te"), capabilities) if done.get("page") else None,
                             search_ready=False, suggestions=done["chips"], reply_language=str(locale or ""))


# A page or a maker of the same things: the AI points at it, ASKODOX has it ready instead.
_KEPT_PAGES = {"skill_make", "my_skills", "bills_vault", "family_list", "to_pay_list", "where_b_duephoto", "where_s_topay", "where_b_vault"}


class _Preparer:
    """Makes ready, beside the answer, what could be kept for them (keep_talk.prepare): started by the plan of the answer, asked for at its end. Never
    raises, never holds the answer up for more than a moment."""

    def __init__(self, request: Request, service: Any, words: str, language: str, history: list[dict], capabilities: Any, user: str, facts: str = "") -> None:
        self.request, self.service, self.words, self.language, self.history = request, service, words, language, history
        self.capabilities, self.user, self.facts = tuple(capabilities), user, facts
        self.thread: Any = None
        self.ready: dict | None = None

    def start(self) -> None:
        import threading
        from datetime import datetime, timezone

        from app.services import ai_usage_meter, prepared

        if self.thread is not None or _offers(self.request).resting(self.user, prepared.today(datetime.now(timezone.utc))):
            return
        self.thread = threading.Thread(target=ai_usage_meter.carry(self._work), name="askodox-prepare", daemon=True)
        self.thread.start()

    def _work(self) -> None:
        from datetime import datetime, timezone

        from app.api.routes import due_reminders
        from app.services import keep_talk, prepared, shopkeeper_talk

        began = time.monotonic()
        try:
            now = datetime.now(timezone.utc)
            rows = due_reminders.service(self.request.app.state.container).mine(self.user)
            kept, offered = prepared.known(rows, _offers(self.request).rows(self.user), prepared.today(now))
            ready = keep_talk.prepare(self.words, self.history, ask=shopkeeper_talk.asker(self.service), language=self.language, now=now, kept=kept, offered=offered, facts=self.facts,
                                      may=lambda kind: prepared.may(kind, self.capabilities))
            self.ready = {**ready, "names": [str(r["title"]) for r in rows]} if ready else None
            print(f"ASKODOX READY: kind={ready['kind'] if ready else '-'} ms={int((time.monotonic() - began) * 1000)}", flush=True)
        except Exception:
            logger.warning("prepared: not made ready", exc_info=True)

    def result(self) -> dict | None:
        if self.thread is not None:
            self.thread.join(3.0)
        return self.ready


def _offers(request: Request) -> Any:
    from app.services.prepared import Offers

    container = request.app.state.container
    kept = getattr(container, "prepared_offers", None)
    if kept is None or kept.db_path != container.settings.database_path:
        kept = container.prepared_offers = Offers(container.settings.database_path)
    return kept


def _offer_to_keep(request: Request, user: str, service: Any, decision: dict, ready: dict, words: str, locale: str | None, letters: str) -> dict | None:
    """The answer with "I have this ready for you, will you look?" as its last line, or None: not now. What they say next goes to ``_keep``."""
    from datetime import datetime, timezone

    from app.services import prepared, read_script, script_match, shop_talk

    reply, why = str(decision.get("reply") or ""), ""
    if not user or decision.get("transactional") or decision.get("search_ready") or decision.get("unsafe") or decision.get("chat_card") or decision.get("app_action") \
            or decision.get("make") or decision.get("action") in ("ask_side", "clarify_need"):
        why = "busy:" + ",".join(k for k in ("transactional", "search_ready", "unsafe", "chat_card", "make") if decision.get(k)) + str((decision.get("app_action") or {}).get("key") or "")
    elif prepared.asks(reply) or not reply.strip():
        why = "asks"
    try:
        today = prepared.today(datetime.now(timezone.utc))
        why = why or _offers(request).why_not(user, ready["kind"], ready["about"], today, ready["names"])
        print(f"ASKODOX PREPARED: kind={ready['kind']} offered={int(not why)} why={why or '-'}", flush=True)
        if why:
            return None
        line = ready["line"]
        if letters == read_script.NATIVE:
            line = read_script.to_native(service, words, locale, line)
        elif hasattr(service, "write_text") and getattr(service, "any_model", False):
            line = script_match.rewrite(service, words, line)
        show, no = prepared.chips(str(locale or "te"))
        row = _offers(request).offered(user, ready["kind"], ready["about"], today)
        shop_talk_store(request).save(user + shop_talk.KEEP, {"offer": {"kind": ready["kind"], "about": ready["about"], "line": line, "row": row}, "last": line, "waiting": ready["waiting"]})
        others = [c for c in decision.get("suggestions") or [] if c not in (show, no)]
        return {**decision, "reply": prepared.joined(reply, line), "suggestions": [show, no, *others][:4],
                "entities": {**(decision.get("entities") or {}), "offered_to_keep": ready["kind"]}}
    except Exception:
        logger.exception("prepared: offer failed")
        return None


def _keep(request: Request, service: Any, words: str, locale: str | None, history: list[dict], started: bool = False, message: str = "",
          capabilities: tuple[str, ...] | list[str] = (), begin: dict | None = None) -> AssistantDecision | None:
    """One turn about what ASKODOX keeps for them (keep_talk.py), or None: not for it, or it failed and the chat goes on. ``started`` = only when they answer
    an offer, or such a talk is going on."""
    from datetime import datetime, timezone

    from app.api.routes import due_reminders, family_lists
    from app.services import keep_talk, one_setup, prepared, shop_talk, shopkeeper_talk

    user = _signed_user(request)
    if not user or not getattr(service, "anthropic_api_key", ""):
        return None
    language = str(locale or "te")[:2].lower()
    try:
        kept, key = shop_talk_store(request), user + shop_talk.KEEP
        state = kept.get(key) or {}
        offer = state.get("offer") or {}
        last = next((str(t.get("text") or "") for t in reversed(history or []) if t.get("role") == "assistant"), "")
        goes_on = bool(state) and not (offer.get("line") and state.get("last") == offer["line"]) and shop_talk.goes_on(state, words, history)
        if offer and not goes_on and not begin and shop_talk._bare(offer.get("line") or "-") in shop_talk._bare(last):  # the offer is the last thing they read
            show, no = prepared.chips(language)
            said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
            if said in shop_talk._NO | {no.casefold()}:
                _offers(request).answer(user, offer.get("row"), "no")
                kept.save(key, None)
                return AssistantDecision(reply={"te": "సరే.", "hi": "ठीक है।"}.get(language, "Okay."), domain="GENERAL", transactional=False, action="keep", confidence=1.0,
                                         source="universal_ai", search_ready=False, reply_language=str(locale or ""))
            if said in shop_talk._YES | _SHOW | {show.casefold()}:
                begin = offer
        if started and not goes_on and not begin:
            return None
        if begin and begin.get("kind") == "to_pay":
            _offers(request).answer(user, begin.get("row"), "yes")
            kept.save(key, None)
            kept.save(user + shop_talk.TO_PAY, {"waiting": state.get("waiting") or [], "last": ""})
            return _to_pay(request, service, words, locale, history, message="", capabilities=capabilities, begin=True)
        from app.services.universal_ai_assistant_service import _LANGUAGE_NAMES

        def own(line: str) -> str:
            told = str(service.write_text("Say this to a person in " + (_LANGUAGE_NAMES.get(language) or language) + ", simple and spoken, in that language's own letters. Keep every number, "
                                          "date, name and ** mark. Only the sentence itself:\n" + line, max_tokens=500) or "").strip()
            # It explained itself, or lost a number: the plain line stays.
            same = sorted(re.findall(r"\d+", told)) == sorted(re.findall(r"\d+", line)) and told.count("**") == line.count("**")
            return told if same and len(told) <= 2.5 * len(line) + 40 and told.startswith("**") == line.startswith("**") else ""

        try:
            done = keep_talk.turn(state if goes_on or begin else {}, words, due_reminders.service(request.app.state.container), family_lists._lists(request), user,
                                  ask=shopkeeper_talk.asker(service), language=language, now=datetime.now(timezone.utc), before=history,
                                  facts=service.attachment_facts_of(message) if FACTS_MARK in message else "", begin=begin if begin else None,
                                  on_phone=prepared.ON_PHONE in capabilities, list_open=prepared.HOME_LIST in capabilities, own=own,
                                  shop_side="seller_mode" in capabilities and shop_talk_on(request, user))
        except keep_talk.ToPay:
            kept.save(key, None)
            return _to_pay(request, service, words, locale, history, message=message, capabilities=capabilities)
        print(f"ASKODOX KEEP: wrote={done['wrote'] if done else 0} waits={bool(done and done['state']['waiting'])} left={done is None}", flush=True)
        kept.save(key, done["state"] if done else None)
        if offer.get("row") and done and (begin or done["wrote"] or done.get("refused")):
            _offers(request).answer(user, offer["row"], "no" if done.get("refused") else "yes")
    except Exception:
        logger.exception("keep: turn failed")
        return None
    if not done:
        return None
    button = {"reminder": lambda: one_setup.button(one_setup.TO_PAY, str(locale or "te"), capabilities), "warranty": lambda: one_setup.button("b.vault", str(locale or "te"), capabilities),
              "list": lambda: {"key": "where_b_family", "route": "/me/family-list", "label": {"te": "ఇంటి లిస్ట్", "hi": "घर की लिस्ट"}.get(language, "Home list"), "stay": "yes"}
              }.get(done["page"], lambda: None)()
    if button and done["keep"]:  # the bill's photo goes to this very paper
        button = {**button, "route": f"/me/vault?paper={done['keep'][0]['id']}&photo=camera", "label": _PHOTO_LABEL.get(language, "Photo of the bill")}
    return AssistantDecision(reply=done["reply"], domain="GENERAL", transactional=False, action="keep", confidence=1.0, source="universal_ai", app_action=button,
                             keep=done["keep"] or [], search_ready=False, suggestions=done["chips"], reply_language=str(locale or ""))


_SHOW = {"show", "show me", "చూపించు", "చూపించండి", "చూస్తా", "చూస్తాను", "chupinchu", "chupinchandi", "chustanu", "दिखाओ", "दिखाइए", "dikhao"}
_PHOTO_LABEL = {"te": "బిల్లు ఫోటో పెట్టు", "hi": "बिल की फ़ोटो रखें"}


def _user_words(service: Any, message: str) -> str:
    """The person's own words of this turn (the app's "options already shown" context removed)."""
    try:
        return str(service.split_app_context(message)[0] or message)
    except Exception:
        return str(message or "")


def _with_presentation_file(request: Request, container: Any, service: Any, card: dict | None, decision: dict,
                            user_words: str, locale: Any) -> dict | None:
    """Owner phone 2026-11-28: "make a presentation" gave a slide outline and no file. When the person asked for a
    presentation / PPT, the slides are drawn into a real .pptx and the card gets a download button."""
    from app.services import ai_choice, presentation_file

    try:
        if ai_choice.chosen_make(decision, user_words) != "slides":
            return card  # owner 2026-12-11: only when the AI chose it ("presentation ela ivvali?" is a question)
        writer = None
        if hasattr(service, "write_text") and getattr(service, "any_model", False):
            writer = lambda prompt: service.write_text(prompt, max_tokens=3500)  # noqa: E731
        chat_stages.say("make_file")
        action = presentation_file.make_download(
            writer, container.settings.database_path, str(request.base_url), user_words,
            str(decision.get("reply") or ""), telugu=str(locale or "").startswith("te"))
        if action is None:
            return card
        card = dict(card) if card else {
            "v": 1, "kind": "answer", "label": "", "headline": answer_card_headline(decision), "speak": "",
            "risk": None, "risk_label": "", "seen": None, "tabs": [], "donts": [], "replies": [], "primary": None,
            "actions": [], "share": False}
        if not card.get("primary"):
            card["primary"] = action
        else:
            card["actions"] = [*(card.get("actions") or []), action][:2]
        return card
    except Exception:
        logger.exception("in_app_assistant: presentation file failed")
        return card


def _with_sheet_file(request: Request, container: Any, service: Any, card: dict | None, decision: dict,
                     user_words: str, locale: Any) -> dict | None:
    """Owner 2026-12-01: an Excel / spreadsheet ask gets a real .xlsx (sheet_file.py) as a download button."""
    from app.services import ai_choice, sheet_file

    try:
        if ai_choice.chosen_make(decision, user_words) != "sheet":
            return card  # owner 2026-12-11: only when the AI chose it
        writer = None
        if hasattr(service, "write_text") and getattr(service, "any_model", False):
            writer = lambda prompt: service.write_text(prompt, max_tokens=4000)  # noqa: E731
        chat_stages.say("make_file")
        action = sheet_file.make_download(
            writer, container.settings.database_path, str(request.base_url), user_words,
            str(decision.get("reply") or ""), telugu=str(locale or "").startswith("te"))
        if action is None:
            return card
        card = dict(card) if card else {
            "v": 1, "kind": "answer", "label": "", "headline": answer_card_headline(decision), "speak": "",
            "risk": None, "risk_label": "", "seen": None, "tabs": [], "donts": [], "replies": [], "primary": None,
            "actions": [], "share": False}
        if not card.get("primary"):
            card["primary"] = action
        else:
            card["actions"] = [*(card.get("actions") or []), action][:2]
        return card
    except Exception:
        logger.exception("in_app_assistant: sheet file failed")
        return card


_NO_STORY_ACTIONS = {"search", "search_videos", "find_local", "order", "book", "clarify_need", "answer_app_question"}
_STORY_TOKEN = re.compile(r"\[\[story:([0-9a-f]{32})\]\]")


def _story_video_link(explainer: Any, base: str, token: str, te: bool) -> str:
    return f"[▶ {explainer.VIDEO_LINE['te' if te else 'en']}]({explainer.video_url(base, token)})"


def _earlier_story(explainer: Any, db: str, payload: Any, lang: str) -> str:
    """The token of the latest picture story in this chat (found by the person's earlier question), or ''."""
    for turn in reversed(list(getattr(payload, "history", None) or [])[-12:]):
        if str(getattr(turn, "role", "")) != "user":
            continue
        found = explainer.story_for_question(db, str(getattr(turn, "text", "") or ""), lang)
        if found:
            return found[0]
    return ""


def _with_story_pictures(request: Request, container: Any, service: Any, decision: dict, user_words: str,
                         locale: Any, payload: Any) -> dict:
    """Owner 2026-12-03 / 12-04: an explaining answer (how / why / how to / what happens ...) is SHOWN as a picture
    story -- big cartoon pictures, the part being talked about lit, one sentence under each. The same question from
    anyone shows the SAME kept story again (no new AI call). A video only when the person asks for one ("వీడియోగా
    చూపించు"), made when tapped and kept. The person never sees which AI or tool made it."""
    from app.services import ai_choice, explainer

    try:
        reply = explainer.split_glued(_STORY_TOKEN.sub("", str(decision.get("reply") or ""))).strip()
        decision = {**decision, "reply": reply}
        if decision.get("story_pictures"):
            return decision
        db, base = container.settings.database_path, str(request.base_url)
        lang = str(decision.get("reply_language") or locale or "en")[:5]
        typed_te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or ""))
        te = typed_te or str(locale or "").startswith("te")
        # Owner 2026-12-11: the AI's own choice (make = story / story_video), never a word list.
        chosen = ai_choice.chosen_make(decision, user_words)
        video_asked = chosen == "story_video"
        made = None
        found = _STORY_TOKEN.search(str(getattr(payload, "message", "") or ""))
        if found and (story := explainer.load_story(db, found.group(1))):
            if len(explainer.slides_of(reply)) < 2:  # the brain left the steps out: put the drawn ones back
                reply = (reply + "\n\n" + explainer.story_lines(story)).strip()
            slides = explainer.slides_of(reply)
            made = {"token": found.group(1), "pictures": [
                {"caption": s["caption"], "url": u} for s, u in zip(slides, story["pictures"])]}
        elif reused := ((chosen == "story" or len(explainer.slides_of(reply)) >= 2)
                        and decision.get("action") not in _NO_STORY_ACTIONS
                        and explainer.story_for_question(db, user_words, lang)):
            # Same question as before (anyone's): the kept story, its own lines so every caption finds its picture.
            token, story = reused
            body = "\n".join(line for line in reply.splitlines() if not re.match(r"^\s*@@", line)).strip()
            reply = (body + "\n\n" + explainer.story_lines(story)).strip()
            made = {"token": token, "pictures": [
                {"caption": s["caption"], "url": u} for s, u in zip(story["slides"], story["pictures"])]}
            print(f"ASKODOX EXPLAINER: reused slides={len(story['slides'])}", flush=True)
        else:
            writer = None
            if hasattr(service, "write_text") and getattr(service, "any_model", False):
                writer = lambda prompt: service.write_text(prompt, max_tokens=1500)  # noqa: E731
            added = False
            # Owner 2026-12-03 (cooker whistle came as text only): a how-it-works / how-to question whose answer
            # has no picture story gets one made from the answer itself (one small cheap call), then drawn.
            if len(explainer.slides_of(reply)) < 2 and chosen == "story" \
                    and len(reply) >= 120 and decision.get("action") not in _NO_STORY_ACTIONS:
                chat_stages.say("draw")
                lines = explainer.story_from_reply(writer, user_words, reply)
                if lines:
                    reply, added = (reply + "\n\n" + lines).strip(), True
            if explainer.slides_of(reply):  # one line too: a lone step showed an icon of nothing (a weighing scale, 2026-12-17)
                chat_stages.say("draw")
                made = explainer.pictures_for_story(
                    writer, db, base, reply, lang, question=user_words,
                    scene_writer=writer and (lambda prompt: service.write_text(prompt, max_tokens=5000)))
            print(f"ASKODOX EXPLAINER: slides={len(explainer.slides_of(reply))} added={added} "
                  f"pictures={len(made['pictures']) if made else 0}", flush=True)
        if not made or not made["pictures"]:
            # "Show it as a video" about the story shown before: the video of THAT story (made when tapped, kept).
            if video_asked and (token := _earlier_story(explainer, db, payload, lang)):
                line = "ఇదిగో వీడియో. నొక్కితే ఇక్కడే ప్లే అవుతుంది." if te else "Here is the video. Tap to play it here."
                print("ASKODOX EXPLAINER: video asked for an earlier story", flush=True)
                return {**decision, "reply": line + "\n\n" + _story_video_link(explainer, base, token, te)}
            if len(explainer.slides_of(reply)) == 1:  # no picture came: its words stay, not a card with a stray icon
                reply = re.sub(r"(?m)^\s*@@\s*(?:[^|\n]*\|\s*)?([^|\n]+)\|\s*(.+)$", r"\1: \2", reply)
            return {**decision, "reply": reply}
        # Owner 2026-12-04: the slides ARE the answer -- no video link under every story (each video costs voice);
        # a video only when the person asked for it.
        if video_asked:
            reply = reply + "\n\n" + _story_video_link(explainer, base, made["token"], te)
        # Owner 2026-12-04: NO "engineer level / PhD / 3D ..." chips under a story ("why put chips like that at all?").
        # The answer already fits the person's own level of asking; another level only when THEY ask for it
        # (typed or spoken "ఇంజనీర్ లెవెల్లో చెప్పు" -> the planner's redo re-answers). The brain's own chips stay.
        return {**decision, "reply": reply, "story_pictures": made["pictures"]}
    except Exception:
        logger.exception("in_app_assistant: story pictures failed")
        return decision


def _real_story(container: Any, decision: dict, writer: Any, user: str, use_id: str, ref: str, credits: Any,
                service: Any, scenes: list[dict[str, str]], context: str, lines: dict, base: str, say: Any) -> tuple:
    """The last picture story again, each scene as a photo-like picture (the first use is already reserved; each
    further scene takes one more 'image' use, silently; a scene that fails gives its use back)."""
    from app.api.routes.image_studio import _finish
    from app.services import diagram_file, explainer, real_photo
    from app.services.ai_credits import CreditsError

    pictures = []
    for index, scene in enumerate(scenes):
        scene_ref = ref if index == 0 else f"{ref}:{index}"
        if index:
            try:
                credits.reserve(user, "image", scene_ref)
            except CreditsError:
                break
        result, reason = getattr(service, "generate_fast", service.generate)(real_photo.prompt_for(
            writer, f"{scene['title']}: {scene['caption']}", context))
        if result is None:
            credits.release(user, scene_ref)
            logger.warning("chat real story scene failed: %s", reason)
            continue
        pictures.append({"caption": scene["caption"],
                         "url": diagram_file.url_for(base, diagram_file.store(container.settings.database_path,
                                                                              result.data))})
    _finish(container, use_id, "ok" if pictures else "failed")
    if not pictures:
        return None, say("failed")
    shown = [s for s in scenes if any(p["caption"] == s["caption"] for p in pictures)]
    story = "\n".join(f"@@ {i + 1} | {s['title']} | {s['caption']}" for i, s in enumerate(shown))
    token = explainer.save_story(container.settings.database_path, shown, [p["url"] for p in pictures], "")
    print(f"ASKODOX REAL PHOTO: story={len(pictures)}", flush=True)
    te = lines is real_photo.LINES["te"]
    link = f"[▶ {explainer.VIDEO_LINE['te' if te else 'en']}]({explainer.video_url(base, token)})"
    return None, {**decision, "reply": story + "\n\n" + link, "story_pictures": pictures}


def _with_photo_video(request: Request, container: Any, service: Any, decision: dict, user_words: str,
                      locale: Any, payload: Any) -> dict:
    """Owner 2026-12-05: photos + "make a video of this" -> a short video from the person's OWN photos
    (photo_video.py). The photos come from this turn's attachment facts, else the person's last turns. Never a
    search or a deal (transactional false, no entities). One silent AI Credits 'image' use, given back when nothing
    came out. The person never sees which AI or tool made it."""
    from app.services import ai_choice, photo_video

    if ((decision.get("app_action") or {}).get("key") or "") == "reel_machine":
        return decision  # a scheduled / shop-items reel = the Reel Machine page, not a one-off photo video
    if ai_choice.chosen_make(decision, user_words) != "video":
        return decision  # owner 2026-12-11: only when the AI chose it, never on the words
    lang = photo_video.lang_of(user_words, str(locale or ""))
    lines = photo_video.LINES[lang]
    quiet = {**decision, "transactional": False, "action": "make_video", "mode": "chat", "entities": {},
             "search_ready": False, "next_question": None, "search_subject": None}
    quiet.pop("story_pictures", None)

    def say(key: str, extra: str = "") -> dict:
        print(f"ASKODOX PHOTO VIDEO: {key}", flush=True)
        return {**quiet, "reply": (lines[key] + extra).strip(), "suggestions": []}

    try:
        db = container.settings.database_path
        earlier = [str(getattr(t, "text", "") or "") for t in reversed(list(payload.history or [])[-6:])
                   if str(getattr(t, "role", "") or "") == "user"]
        tokens = photo_video.photo_tokens(payload.message) or next(
            (found for text in earlier if (found := photo_video.photo_tokens(text))), [])
        tokens = [t for t in tokens if photo_video.load_photo(db, t) is not None]
        if not tokens:
            return say("need_photos")
        from app.api.routes.ai_credits import ai_credits
        from app.services import rate_limit
        from app.services.ai_credits import CreditsError
        from app.services.session_tokens import verify_token

        header = request.headers.get("authorization") or ""
        bearer = header[7:].strip() if header.lower().startswith("bearer ") else ""
        user = verify_token(bearer, container.settings.session_token_secret) if bearer else None
        if not user:
            return say("sign_in")
        rate_limit.check(request, "photo_video", limit=6)
        notes = ""
        if hasattr(service, "attachment_facts_of"):
            try:
                notes = str(service.attachment_facts_of(payload.message) or "")
            except Exception:  # noqa: BLE001
                notes = ""
        writer = getattr(service, "write_text", None)
        chat_stages.say("video")
        scenes = photo_video.write_scenes(writer, user_words, notes or "\n".join(earlier[:1]), lang, len(tokens))
        if not scenes:
            return say("failed")
        credits = ai_credits(container)
        ref = f"photovideo:{tokens[0]}:{int(time.time())}"
        try:
            credits.reserve(user, "image", ref)
        except CreditsError as error:
            return say("credits" if error.code == "insufficient" else "failed")
        job = photo_video.save_job(db, {"photos": tokens, "scenes": scenes, "lang": lang})

        def done(made: bool) -> None:
            if not made:
                try:
                    credits.release(user, ref)
                except Exception:  # noqa: BLE001
                    pass

        photo_video.make_soon(container, db, job, on_done=done)
        url = photo_video.video_url(str(request.base_url), job)
        print(f"ASKODOX PHOTO VIDEO: job photos={len(tokens)} scenes={len(scenes)}", flush=True)
        return {**say("making", f"\n\n[{lines['watch']}]({url})"), "video_url": url}
    except Exception as error:  # noqa: BLE001
        if getattr(error, "status_code", None) == 429:
            return say("failed")
        logger.exception("in_app_assistant: photo video failed")
        return say("failed")


def _video_button_label(decision: dict) -> str:
    from app.services import photo_video

    reply = str(decision.get("reply") or "")
    for lang in ("te", "hi"):
        if photo_video.LINES[lang]["making"][:12] in reply:
            return photo_video.LINES[lang]["watch"]
    return photo_video.LINES["en"]["watch"]


@router.get("/photo-video/{token}/video")
def photo_video_file(token: str, request: Request):
    """The photo video as an MP4 (made in the background when the answer went out; a tap waits for it), 24 h."""
    from fastapi import HTTPException
    from app.api.ranged import ranged
    from app.services import photo_video

    container = request.app.state.container
    data = photo_video.make_video(container, container.settings.database_path, token)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    return ranged(request, data, "video/mp4", {"Content-Disposition": 'inline; filename="askodox-video.mp4"'})


@router.get("/explain/{token}/video")
def explain_video(token: str, request: Request):
    """The picture story as an MP4, made the first time it is opened (voice per caption) and kept 24 h."""
    from fastapi import HTTPException
    from app.api.ranged import ranged
    from app.services import explainer

    container = request.app.state.container
    data = explainer.make_video(container, container.settings.database_path, token)
    print(f"ASKODOX EXPLAINER VIDEO: made={data is not None}", flush=True)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    return ranged(request, data, "video/mp4", {"Content-Disposition": 'inline; filename="askodox-explainer.mp4"'})


def _with_stock_check(request: Request, container: Any, service: Any, decision: dict, user_words: str,
                      locale: Any, payload: Any) -> dict:
    """Owner 2026-12-24: "should I keep this item?" -> prices and reviews from OUTSIDE ASKODOX, the sum worked out in
    code, a careful verdict and the next step as chips (stock_check.py). Only when the AI chose it."""
    from app.services import ai_choice, listing_quality, rate_limit, stock_check

    if (ai_choice.chosen_make(decision, user_words) != "stock_check" or decision.get("unsafe")
            or decision.get("action") == "refuse" or not getattr(service, "any_model", False)
            or not hasattr(service, "write_text")):
        return decision
    typed_te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or ""))
    language = "te" if typed_te or str(locale or "").startswith("te") else str(locale or "en")[:2]
    quiet = {**decision, "mode": "advice", "transactional": False, "search_ready": False, "action": "stock_check",
             "entities": {}, "next_question": None, "search_subject": None, "chat_card": "", "app_action": None}
    try:
        rate_limit.check(request, "stock_check", limit=6)
        repo = None
        try:
            from app.api.routes.platform import platform

            repo = platform(container).repo
        except Exception:
            repo = None
        photo = str(service.attachment_facts_of(payload.message) or "") if hasattr(service, "attachment_facts_of") else ""
        turns = list(payload.history or [])[-6:]
        said = [str(getattr(t, "text", "") or "") for t in turns if str(getattr(t, "role", "") or "") == "user"]
        chat_stages.say("web")
        check = stock_check.run(
            lambda prompt, size=900: service.write_text(prompt, max_tokens=size), user_words, language=language,
            context="\n".join(f"{getattr(t, 'role', '')}: {str(getattr(t, 'text', '') or '')[:500]}" for t in turns),
            said=[user_words, *said], photo=photo, location=str(payload.location or ""),
            own_shop=", ".join(_own_kinds(request)[:3]).replace("_", " "),
            chain=getattr(container, "web_search_chain", None), maps=getattr(container, "google_maps_service", None),
            prohibited=listing_quality.prohibited_terms(repo) if repo is not None else listing_quality.DEFAULT_PROHIBITED,
            stage=lambda: chat_stages.say("web"))
    except Exception:
        logger.exception("in_app_assistant: stock check failed")
        check = None
    print(f"ASKODOX STOCK CHECK: {check['verdict'] if check else 'none'}", flush=True)
    if check is None:
        return {**quiet, "reply": stock_check.words(language)["failed"], "suggestions": []}
    seller = "seller_mode" in (payload.capabilities or [])
    return {**quiet, "reply": stock_check.render(check, language),
            "suggestions": stock_check.chips(check, language, seller=seller)}


def _with_idea_check(request: Request, container: Any, service: Any, decision: dict, user_words: str,
                     locale: Any, payload: Any) -> dict:
    """Owner 2026-12-03 (Founder-skill video): "I want to start X in Y" -> the idea tested with REAL local data
    (ASKODOX searches in that area, similar places nearby), a 100-buyer AI panel, the money sum, a verdict and a
    30-day launch plan, plus a PDF of it. Two Haiku calls; the answer says plainly it is an estimate."""
    from app.services import ai_choice, document_file, idea_check

    if ai_choice.chosen_make(decision, user_words) != "idea_check":
        return decision  # owner 2026-12-11: only when the AI chose it, never on the words
    try:
        writer = None
        if hasattr(service, "write_text") and getattr(service, "any_model", False):
            writer = lambda prompt: service.write_text(prompt, max_tokens=2500)  # noqa: E731
        context = "\n".join(str(getattr(t, "text", "") or "") for t in list(payload.history or [])[-6:])
        typed_te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or ""))
        language = "te" if typed_te or str(locale or "").startswith("te") else str(locale or "en")[:2]
        repo = None
        try:
            from app.api.routes.platform import platform

            repo = platform(container).repo
        except Exception:
            repo = None
        chat_stages.say("idea")
        check = idea_check.run(writer, user_words, context, language,
                               maps=getattr(container, "google_maps_service", None), repo=repo)
        print(f"ASKODOX IDEA CHECK: made={check is not None}", flush=True)
        if check is None:
            return decision
        text = idea_check.render(check, language)
        labels = idea_check.LABELS["te" if language == "te" else "en"]
        try:
            db = container.settings.database_path
            data = document_file.build_pdf(document_file.clean(idea_check.pdf_doc(check, language)))
            token = document_file.store(db, data, "pdf")
            base = str(request.base_url).rstrip("/")
            if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
                base = "https://" + base[len("http://"):]
            text += f"\n\n[📄 {labels['pdf']}]({base}/api/in-app/files/pdf/{token})"
        except Exception:
            logger.exception("in_app_assistant: idea check pdf failed")
        return _chip({**decision, "reply": text}, labels["chip"])
    except Exception:
        logger.exception("in_app_assistant: idea check failed")
        return decision


# Owner 2026-12-11 (10 Dec, 14:30: "market holidays reminder pettu, chupinchu" -> the brain answered with its own
# action names set_reminder / answer_reminder_status and NO app_action, so nothing was made and nothing could be
# shown). The brain's OWN action name (never the person's words) decides here: a reminder / alert / schedule it chose
# becomes the skill maker (one draft, అవును / సరిచెయ్యి / కాదు); asking what is set opens My skills. Only when this app can
# open chat actions and the key is allowed for its build, and never over an app_action the brain already chose.
_REMINDER_ACTION = re.compile(r"remind|alarm|(?:set|create|add|make)_(?:\w+_)?alert|alert_me|notify_me|price_alert|recurring_task")
_REMINDER_LIST_ACTION = re.compile(r"status|list|show|view|my_|check_(?:my|set)|saved")


def _reminder_by_action(decision: dict, payload: Any, user_words: str, locale: Any) -> dict:
    if decision.get("app_action") or decision.get("transactional"):
        return decision
    name = str(decision.get("action") or "").strip().lower()
    if not name or not _REMINDER_ACTION.search(name):
        return decision
    from app.services import chat_actions

    caps = [str(c)[:30] for c in (getattr(payload, "capabilities", None) or [])]
    if chat_actions.CAPABILITY not in caps:
        return decision
    te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or "")) or str(locale or "").startswith("te")
    key = "my_skills" if _REMINDER_LIST_ACTION.search(name) else "skill_make"
    target = chat_actions.resolve(key, te, chat_actions.keys_for(caps) or False)
    if not target:
        return decision
    print(f"ASKODOX REMINDER BY ACTION action={name[:40]} key={key}", flush=True)
    return {**decision, "app_action": target}


# Owner 2026-12-22: his bill photo + "enter it in my chicken shop" came back as talk; the brain had named the job itself
# ("record_stock_in") with no card and no page. The brain's OWN action name (never the person's words) opens the job.
_PURCHASE_ACTION = re.compile(r"(?:record|enter|add|upload|save|create|log|import)_(?:new_|the_|shop_|goods_)?"
                              r"(?:purchase|supplier|stock)(?:_(?:in|bill|invoice|entry|photo))*")
_BILL_FACTS = re.compile(r"\bbill\b|invoice|receipt|DOCUMENT|బిల్లు|రసీదు|बिल", re.IGNORECASE)


def _purchase_by_action(decision: dict, payload: Any, user_words: str, locale: Any) -> dict:
    caps = [str(c)[:30] for c in (getattr(payload, "capabilities", None) or [])]
    te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or "")) or str(locale or "").startswith("te")
    if (decision.get("chat_card") == "skill" and "purchase_bill_card" not in caps
            and str((decision.get("entities") or {}).get("skill") or "") == "shop_purchase_bill"):
        # An app from before this card: its camera page reads the same photo.
        from app.services import chat_actions

        target = chat_actions.resolve("shop_purchase_bill", te, chat_actions.keys_for(caps) or False)
        return {**decision, "chat_card": "", **({"app_action": target} if target else {})}
    if decision.get("app_action") or decision.get("chat_card") or decision.get("transactional"):
        return decision
    name = str(decision.get("action") or "").strip().lower()
    if not _PURCHASE_ACTION.fullmatch(name):
        return decision
    from app.services import chat_actions

    if chat_actions.CAPABILITY not in caps:
        return decision
    told = [str(getattr(payload, "message", "") or "")]
    told += [str(getattr(t, "text", "") or "") for t in list(getattr(payload, "history", None) or [])[-6:]]
    # A photo that looks like a bill (this message or just before it); a selfie sent earlier is not one.
    facts = [text.split("Attachment facts:", 1)[1] for text in told if "Attachment facts:" in text]
    photo = any(_BILL_FACTS.search(fact) for fact in facts)
    key = "shop_purchase_bill" if photo or "stock" not in name else "shop_stock_in"
    target = chat_actions.resolve(key, te, chat_actions.keys_for(caps) or False)
    if not target:
        return decision
    print(f"ASKODOX PURCHASE BY ACTION action={name[:40]} key={key}", flush=True)
    return {**decision, "app_action": target}


def _with_skill(request: Request, container: Any, service: Any, decision: dict, user_words: str,
                locale: Any, payload: Any) -> dict:
    """Owner 2026-12-04 (Skill Engine): the brain picked ``skill_make`` / ``kit_make`` = no page does this -> ONE
    draft skill is made now (ASKODOX pays the build) and the button opens its preview, where the person only says
    అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). Nothing runs before that yes."""
    decision = _reminder_by_action(decision, payload, user_words, locale)
    decision = _purchase_by_action(decision, payload, user_words, locale)
    action = decision.get("app_action") if isinstance(decision.get("app_action"), dict) else None
    if not action or action.get("key") not in ("skill_make", "kit_make"):
        return decision
    typed_te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or ""))
    te = typed_te or str(locale or "").startswith("te")
    language = "te" if te else str(locale or "en")[:2]
    try:
        from app.api.routes.in_app_deal import _authenticated_app_user

        user = _authenticated_app_user(request)
    except Exception:
        return decision  # not signed in: the button opens My skills, which asks to sign in
    from app.api.routes.skills import engine, writer_of
    from app.services.skill_engine import SkillError

    context = "\n".join(str(getattr(t, "text", "") or "") for t in list(payload.history or [])[-4:])
    chat_stages.say("skill")
    try:
        made = engine(container).draft(user, user_words, writer_of(service), context=context, language=language)
    except SkillError as error:
        print(f"ASKODOX SKILL ENGINE: draft refused code={error.code}", flush=True)
        if error.code == "known":  # the kit already knows this business: the normal shop setup does it
            return decision
        if error.code == "none":
            reason, _, page = error.message.partition("|page:")
            from app.services import chat_actions

            target = chat_actions.resolve(page, te) if page else None
            out = {**decision, "reply": reason}
            if target:
                out["app_action"] = target
            else:
                out.pop("app_action", None)
            return out
        return decision
    except Exception:
        logger.exception("in_app_assistant: skill draft failed")
        return decision
    print(f"ASKODOX SKILL ENGINE: draft kind={made.get('kind')}", flush=True)
    head = ("మీ కోసం ఆటో పని సిద్ధం చేశాను" if made.get("kind") != "kit" else "మీ వ్యాపారం కోసం కొత్త పేజీలు సిద్ధం చేశాను") \
        if te else ("I made a new skill for you" if made.get("kind") != "kit" else "I made a kit for your business")
    lines = "\n".join(f"• {line}" for line in (made.get("lines") or [])[:6])
    tail = "చూసి అవును / సరిచెయ్యి / కాదు చెప్పండి." if te else "Have a look and say yes / change / no."
    return {**decision, "reply": f"{head}: {made.get('title', '')}\n{lines}\n{tail}", "mode": "advice",
            "transactional": False, "search_ready": False,
            "app_action": {"key": action["key"], "route": f"/skills/{made['id']}",
                           "label": "చూసి అవును చెప్పండి" if te else "See it and say yes"}}


def _empty_card(decision: dict) -> dict:
    return {"v": 1, "kind": "answer", "label": "", "headline": answer_card_headline(decision), "speak": "",
            "risk": None, "risk_label": "", "seen": None, "tabs": [], "donts": [], "replies": [], "primary": None,
            "actions": [], "share": False}


def _add_action(card: dict | None, decision: dict, action: dict) -> dict:
    card = dict(card) if card else _empty_card(decision)
    if not card.get("primary"):
        card["primary"] = action
    else:
        card["actions"] = [*(card.get("actions") or []), action][:2]
    return card


def _chip(decision: dict, text: str) -> dict:
    chips = [str(c) for c in (decision.get("suggestions") or []) if str(c).strip()]
    if text not in chips:
        chips = [text, *chips][:5]
    return {**decision, "suggestions": chips}


def _with_files(request: Request, container: Any, service: Any, card: dict | None, decision: dict,
                user_words: str, locale: Any, payload: Any) -> tuple[dict | None, dict]:
    """Owner 2026-12-03: whatever the person asks for, hand it over -- cheap first (Haiku writes, the server draws a
    PDF / Word / drawing / chart), and a photo-like picture only when they want it real (one 'image' use from their
    AI Credits, silently). The person never sees which AI or tool made it, nor what it cost."""
    from app.services import ai_choice, diagram_file, document_file, poster_file, poster_photo, poster_shop

    try:
        # Owner 2026-12-11: the AI's own choice (make) or a tapped chip ASKODOX showed -- never the words.
        better = poster_shop.tapped(user_words) == "better"
        chosen = "poster" if better else ai_choice.chosen_make(decision, user_words)
        context = "\n".join(str(getattr(turn, "text", "") or "") for turn in list(payload.history or [])[-6:])
        writer = None
        if hasattr(service, "write_text") and getattr(service, "any_model", False):
            writer = lambda prompt: service.write_text(prompt, max_tokens=4000)  # noqa: E731
        reply = str(decision.get("reply") or "")
        typed_te = bool(re.search(r"[\u0c00-\u0c7f]", user_words or ""))
        te_locale = str(locale or "").startswith("te")
        telugu = typed_te or te_locale
        db, base = container.settings.database_path, str(request.base_url)

        work_here = getattr(payload, "work", None)
        if chosen == "real_photo" and work_here is not None and work_here.agent == "marketing":
            fresh = poster_shop.last(db, _signed_user(request), within=1800)
            if fresh:  # a real photo asked for while their poster is on the screen = the photo behind that poster
                return _poster_photo(request, container, service, card, decision, user_words, locale, payload,
                                     "make" if poster_shop.photo_asked(fresh) is not None else "ask")
        if chosen == "real_photo":
            from app.services import explainer

            earlier = [str(getattr(t, "text", "") or "") for t in list(payload.history or [])
                       if str(getattr(t, "role", "")) != "user"]
            scenes = explainer.slides_of(earlier[-1]) if earlier else []
            chat_stages.say("draw")
            card, decision = _real_photo(request, container, card, decision, writer, user_words, context,
                                         "te" if telugu else "en", scenes=scenes[:3] if len(scenes) >= 2 else [])
            return card, decision
        if chosen == "poster":
            # Owner phone test 2026-12-04: the brain promised "the poster is below" and nothing came. Any poster /
            # price board / offer / greeting / status picture is drawn here; never a promise without the picture.
            chat_stages.say("draw")
            user, work = _signed_user(request), getattr(payload, "work", None)
            lang = "te" if telugu else str(locale or "en")[:2].lower()
            shop = poster_shop.shop_of(db, user, work.shop if work is not None else "", lang)
            said = "\n".join([str(getattr(t, "text", "") or "") for t in list(payload.history or [])[-6:]
                              if str(getattr(t, "role", "user")) == "user"] + [user_words])
            action = poster_file.make_poster(writer, db, base, user_words, reply, context, telugu=telugu, user=user, shop=shop,
                                             said=said, better=better, photo=str(decision.get("poster_photo") or ""))
            print(f"ASKODOX POSTER: made={action is not None} action={decision.get('action') or ''}", flush=True)
            if action is not None:
                size, made = action.pop("format", "square"), action.pop("poster", {})
                photo_wanted = action.pop("photo_wanted", False)
                # the chips speak the reply's own letters (owner 2026-12-16: half Telugu, half English letters)
                from app.services import reply_suggestions

                shown = str(decision.get("reply") or "")
                typed_te = bool(re.search(r"[\u0c00-\u0c7f]", shown)) and reply_suggestions.native_script(shown)
                decision = {**decision, "suggestions": [
                    c for c in decision.get("suggestions") or []
                    if not typed_te or reply_suggestions.native_script(c)]}
                # The picture is there: the top line never says "I am making it" (phone test 2026-12-17).
                done = ("మీ పోస్టర్ సిద్ధం" if typed_te else "Mee poster ready" if te_locale and not telugu
                        else "Your poster is ready")
                if shop and made.get("shop") and not made.get("phone"):  # said once, where it can be answered at once
                    done += (". ఫోన్ నంబర్ కూడా కావాలంటే నంబర్ చెప్పండి." if typed_te else ". Phone number kavalante number cheppandi."
                             if te_locale and not telugu else ". To add a phone number, just say it.")
                if not te_locale and not typed_te and locale and not str(locale).startswith("en"):
                    done = ""  # another language: the brain's own line stays
                if made.get("photo") and decision.get("poster_photo"):  # said once, when the photo has just been made
                    done = poster_photo.line("ready", lang)
                card = _add_action(card, decision, action)
                if card and done:
                    card = {**card, "headline": done}
                if size != "story":
                    decision = _chip(decision, ai_choice.chip("poster_story", typed_te, te_locale))
                if size != "a4":
                    decision = _chip(decision, ai_choice.chip("poster_a4", typed_te, te_locale))
                if work is not None:  # an app that knows the chips under a poster
                    letters = "te" if typed_te or telugu else lang
                    if _photo_ready(container, user) and (shop is None or shop["owner"]):
                        decision = _chip(decision, poster_shop.chip("photo_again" if made.get("photo") else "photo", letters))
                    if shop and shop["owner"] and made.get("shop"):
                        decision = _chip(decision, poster_shop.chip("post", letters))
                    decision = _chip(decision, poster_shop.chip("better", letters))
                    if photo_wanted and _photo_ready(container, user):  # the drawn one is there; the photo waits for a yes to its price
                        _, told = _poster_photo(request, container, service, None, {"reply": "", "suggestions": []}, user_words, locale, payload, "ask")
                        if card:
                            card = {**card, "headline": f"{card.get('headline') or ''} {told['reply']}".strip()}
                        for chip in reversed(told["suggestions"]):
                            decision = _chip(decision, chip)
                return card, decision
            # The answer stays; one sorry line is ADDED (owner 2026-12-11: never swap the answer away). Only the
            # sentences that promise the poster go (the AI chose to make it, so they name it).
            kept = [part for part in re.split(r"(?<=[.!?।])\s+|\n+", reply)
                    if part.strip() and not re.search(r"poster|flyer|banner|పోస్టర్|पोस्टर", part, re.I)]
            reply = " ".join(kept)
            sorry = ("క్షమించండి, పోస్టర్ ఇప్పుడు తయారు కాలేదు. ఒక్క నిమిషం తర్వాత మళ్ళీ అడగండి." if typed_te else
                     ("Sorry, poster ippudu tayaru kaaledu. Konchem sepu tarvata malli adagandi." if te_locale else
                      "Sorry, the poster could not be made just now. Please ask again in a minute."))
            decision = {**decision, "reply": (reply.rstrip() + "\n\n" + sorry).strip(), "make_failed": True}
            return card, decision
        if chosen in ("pdf", "word"):
            chat_stages.say("make_file")
            ext = "docx" if chosen == "word" else "pdf"
            action = document_file.make_file(writer, db, base, user_words, reply, context, telugu=telugu, kind=ext)
            print(f"ASKODOX DOCUMENT: made={action is not None} kind={ext}", flush=True)
            if action is not None:
                return _add_action(card, decision, action), decision
        if chosen == "picture":
            chat_stages.say("draw")
            action = diagram_file.make_picture(writer, db, base, user_words, reply, context, telugu=telugu)
            print(f"ASKODOX PICTURE: drawn={action is not None}", flush=True)
            if action is not None:
                drawn = action.pop("drawn", "diagram")
                card = _add_action(card, decision, action)
                if drawn != "chart":
                    decision = _chip(decision, ai_choice.chip("real_photo", typed_te, te_locale))
                return card, decision
        elif diagram_file.offer_picture(user_words, reply):
            decision = _chip(decision, ai_choice.chip("picture", typed_te, te_locale))  # an offer: a tap decides
        return card, decision
    except Exception:
        logger.exception("in_app_assistant: files failed")
        return card, decision


def _photo_asked_for(last: dict | None, user_words: str) -> str:
    """"ask" / "make" / "keep" for an AI photo behind the last poster, "" = these words are not about it."""
    from app.services import poster_photo, poster_shop

    if not last:
        return ""
    tap = {"photo": "ask", "photo_again": "ask", "photo_yes": "make", "photo_no": "keep"}.get(poster_shop.tapped(user_words), "")
    if tap or poster_shop.photo_asked(last) is None:
        return tap
    return {"yes": "make", "no": "keep"}.get(poster_photo.answer(user_words), "")


def _photo_ready(container: Any, user: str) -> bool:
    from app.services import platform_settings

    return bool(user and getattr(getattr(container, "openai_image_service", None), "configured", False)
                and int(platform_settings.get("image_edit.daily_per_user")) > 0)


def _poster_photo(request: Request, container: Any, service: Any, card: dict | None, decision: dict, user_words: str,
                  locale: Any, payload: Any, step: str) -> tuple[dict | None, dict]:
    """The AI photo behind the last poster (owner 2026-12-29): "ask" tells the price, "make" makes ONE photo after their yes
    (a dearer price than the one told asks again), "keep" leaves the poster as it is."""
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.image_studio import _finish, _start, left_today
    from app.services import diagram_file, platform_settings, poster_photo, poster_shop
    from app.services.ai_credits import CreditsError

    db, user = container.settings.database_path, _signed_user(request)
    lang = "te" if re.search(r"[\u0c00-\u0c7f]", user_words or "") or str(locale or "").startswith("te") else str(locale or "en")[:2].lower()

    def say(key: str, chips: tuple[str, ...] = (), text: str = "") -> tuple[dict | None, dict]:
        print(f"ASKODOX POSTER PHOTO: {key}", flush=True)
        return card, {**decision, "reply": text or poster_photo.line(key, lang), "suggestions": [poster_shop.chip(c, lang) for c in chips]}

    last = poster_shop.last(db, user)
    if not user:
        return say("sign_in")
    if last is None:
        return say("failed")
    again = "photo_again" if last.get("photo") else "photo"
    shop_id = poster_shop.shop_id_of_last(db, user)
    if step == "keep":
        poster_shop.keep(db, user, last, shop_id)
        return say("kept", ("post", "better") if shop_id else ("better", again))
    if not _photo_ready(container, user):
        return say("failed")
    shop = poster_shop.shop_of(db, user, shop_id, lang) if shop_id else None
    if shop_id and (shop is None or shop["id"] != shop_id or not shop["owner"]):
        return say("owner")
    credits, cap = ai_credits(container), int(platform_settings.get("image_edit.daily_per_user"))
    paise = credits.price("image")
    left = left_today(container, user, cap)
    if paise <= 0 and left <= 0:
        return say("limit")
    told = poster_shop.photo_asked(last)
    if step == "ask" or told is None or paise > told:
        poster_shop.keep(db, user, last, shop_id, asked=paise)
        return say("asked", ("photo_yes", "photo_no"), poster_photo.price_line(paise, left, lang))

    poster_shop.keep(db, user, last, shop_id)  # one yes = one photo: a second tap asks again
    chat_stages.say("draw")
    use_id, _used = _start(container, user, "poster_photo", 0, None if paise > 0 else cap)
    if not use_id:
        return say("limit")
    ref = f"image:{use_id}"
    try:
        credits.reserve(user, "image", ref, business_id=shop_id)
    except CreditsError as error:
        _finish(container, use_id, "refused", reason=error.code)
        return say("credits" if error.code == "insufficient" else "failed")
    writer = None
    if hasattr(service, "write_text") and getattr(service, "any_model", False):
        writer = lambda prompt: service.write_text(prompt, max_tokens=600)  # noqa: E731
    images = container.openai_image_service
    try:
        result, reason = getattr(images, "generate_fast", images.generate)(poster_photo.prompt_for(writer, last, shop))
    except Exception as error:  # noqa: BLE001 - never a charge without a photo
        result, reason = None, type(error).__name__
    out: tuple[dict | None, dict] | None = None
    if result is not None:
        token = diagram_file.store(db, result.data)
        out = _with_files(request, container, service, card, {**decision, "make": "poster", "poster_photo": token}, user_words, locale, payload)
        if not (poster_shop.last(db, user) or {}).get("photo") == token:
            out, reason = None, "the poster could not be drawn"
        else:
            out[1].pop("poster_photo", None)
    if out is None:
        credits.release(user, ref)
        _finish(container, use_id, "failed", reason=reason)
        logger.warning("poster photo failed: %s", reason)
        return say("failed", (again, "better"))
    _finish(container, use_id, "ok", model=result.model)
    print("ASKODOX POSTER PHOTO: made", flush=True)
    return out


def _real_photo(request: Request, container: Any, card: dict | None, decision: dict, writer: Any, user_words: str,
                context: str, lang: str, scenes: list[dict[str, str]] | None = None) -> tuple[dict | None, dict]:
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.image_studio import _finish, _start
    from app.services import diagram_file, platform_settings, real_photo
    from app.services.ai_credits import CreditsError
    from app.services.session_tokens import verify_token

    lines = real_photo.LINES[lang]

    def say(key: str) -> dict:
        print(f"ASKODOX REAL PHOTO: {key}", flush=True)
        return {**decision, "reply": (str(decision.get("reply") or "").rstrip() + "\n\n" + lines[key]).strip()}

    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    user = verify_token(token, container.settings.session_token_secret) if token else None
    if not user:
        return card, say("sign_in")
    service = getattr(container, "openai_image_service", None)
    cap = int(platform_settings.get("image_edit.daily_per_user"))
    if service is None or not getattr(service, "configured", False) or cap <= 0:
        return card, say("failed")
    credits = ai_credits(container)
    pricing = credits.settings()
    pay_as_you_go = bool(pricing["charging"]) and int(pricing["rates_paise"].get("image", 0)) > 0
    use_id, _used = _start(container, user, "chat_photo", 0, None if pay_as_you_go else cap)
    if not use_id:
        return card, say("limit")
    ref = f"image:{use_id}"
    try:
        credits.reserve(user, "image", ref)
    except CreditsError as error:
        _finish(container, use_id, "refused", reason=error.code)
        return card, say("credits" if error.code == "insufficient" else "failed")
    if scenes:
        return _real_story(container, decision, writer, user, use_id, ref, credits, service, scenes, context, lines,
                           str(request.base_url), say)
    result, reason = getattr(service, "generate_fast", service.generate)(real_photo.prompt_for(writer, user_words, context))
    if result is None:
        credits.release(user, ref)
        _finish(container, use_id, "failed", reason=reason)
        logger.warning("chat real photo failed: %s", reason)
        return card, say("failed")
    _finish(container, use_id, "ok", model=result.model)
    stored = diagram_file.store(container.settings.database_path, result.data)
    action = {"kind": "open_url", "label": lines["label"],
              "value": diagram_file.url_for(str(request.base_url), stored)}
    print("ASKODOX REAL PHOTO: made", flush=True)
    return _add_action(card, decision, action), say("ready")


def answer_card_headline(decision: dict) -> str:
    from app.services import answer_card

    return answer_card.spoken_part(str(decision.get("reply") or ""))[:140] or "Presentation"


@router.get("/files/xlsx/{token}")
def download_sheet(token: str, request: Request):
    """The Excel file made for one answer: unguessable token, kept 24 h."""
    from fastapi import HTTPException
    from fastapi.responses import Response
    from app.services import sheet_file

    data = sheet_file.read(request.app.state.container.settings.database_path, token)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    return Response(content=data, media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    headers={"Content-Disposition": 'attachment; filename="askodox-sheet.xlsx"'})


@router.get("/files/png/{token}")
def open_picture(token: str, request: Request):
    """The picture drawn for one answer: unguessable token, kept 24 h, shown in the browser."""
    from fastapi import HTTPException
    from fastapi.responses import Response
    from app.services import diagram_file

    data = diagram_file.read(request.app.state.container.settings.database_path, token)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    kind = "jpeg" if data[:3] == b"\xff\xd8\xff" else "png"
    return Response(content=data, media_type=f"image/{kind}",
                    headers={"Content-Disposition": f'inline; filename="askodox-picture.{"jpg" if kind == "jpeg" else "png"}"'})


@router.get("/files/pdf/{token}")
def download_pdf(token: str, request: Request):
    """A PDF made for one answer: unguessable token, kept 24 h, opens in the browser."""
    return _document_response("pdf", token, request)


@router.get("/files/docx/{token}")
def download_docx(token: str, request: Request):
    """A Word file made for one answer: unguessable token, kept 24 h."""
    return _document_response("docx", token, request)


def _document_response(ext: str, token: str, request: Request):
    from fastapi import HTTPException
    from fastapi.responses import Response
    from app.services import document_file

    data = document_file.read(request.app.state.container.settings.database_path, token, ext)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    mime = "application/pdf" if ext == "pdf" else \
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    disposition = "inline" if ext == "pdf" else "attachment"
    return Response(content=data, media_type=mime,
                    headers={"Content-Disposition": f'{disposition}; filename="askodox-document.{ext}"'})


@router.get("/files/ppt/{token}")
def download_presentation(token: str, request: Request):
    """The deck made for one answer: unguessable token, kept 24 h."""
    from fastapi import HTTPException
    from fastapi.responses import Response
    from app.services import presentation_file

    data = presentation_file.read(request.app.state.container.settings.database_path, token)
    if data is None:
        raise HTTPException(status_code=404, detail="expired")
    return Response(content=data, media_type="application/vnd.openxmlformats-officedocument.presentationml.presentation",
                    headers={"Content-Disposition": 'attachment; filename="askodox-presentation.pptx"'})


def _answer_card(service: Any, decision: dict, message: str, user_words: str) -> dict | None:
    """The one-screen card for this answer (never fails the answer: no card -> the app shows the text)."""
    from app.services import answer_card

    try:
        facts = ""
        if hasattr(service, "attachment_facts_of"):
            facts = str(service.attachment_facts_of(message) or "")
        writer = None
        if hasattr(service, "write_text") and getattr(service, "any_model", False):
            writer = lambda prompt: service.write_text(prompt, max_tokens=1600)  # noqa: E731
        return answer_card.build(writer, reply=str(decision.get("reply") or ""), user_text=user_words,
                                 facts=facts, suggestions=list(decision.get("suggestions") or []))
    except Exception:
        logger.exception("in_app_assistant: answer card failed")
        return None


def _shop_in_conversation(request: Request, payload: "AssistantRequest", decision: dict, user_words: str) -> list:
    """Owner 2026-11-18: after talking about an ASKODOX shop, a short follow-up ("menu", "order", "మెనూ చూపించు")
    must open THAT shop's menu -- not an unrelated search. The shop counts only when the latest turns of this chat
    named it AND the brain's own reply names it too (data match, no keyword lists)."""
    from app.api.routes.pos_frontdesk import _desk

    if len(user_words.split()) > 4:
        return []
    desk = _desk(request)
    in_reply = {s["id"] for s in desk.find_shops(str(decision.get("reply") or ""), 2)}
    if not in_reply:
        return []
    for turn in list(payload.history or [])[-4:][::-1]:
        named = desk.find_shops(str(getattr(turn, "text", "") or ""), 2)
        if named:
            return [s for s in named if s["id"] in in_reply][:1]
    return []


_COMMERCE_ACTIONS = frozenset({"order", "book", "find_local", "search", "act_on_option", "order_shop"})


def _menu_chip(name: str, te: bool) -> str:
    return f"{name} మెనూ చూపించు" if te else f"Show {name}'s menu"


def _menu_chip_tapped(user_words: str) -> bool:
    """The person's whole message is our own "show <shop>'s menu" chip (a tap = their choice to buy there)."""
    said = " ".join(str(user_words or "").split())
    return bool(re.fullmatch(r".{1,60} మెనూ చూపించు|Show .{1,60}'s menu", said))


def _own_shop_order(request: Request, payload: "AssistantRequest", decision: dict) -> dict:
    """A shop that is on ASKODOX (open, with a menu) and was NAMED by the person is ordered from ASKODOX, never sent
    to Swiggy / Zomato (owner 2026-11-16). The brain's text yields to a real button that opens that shop's menu."""
    try:
        if "app_actions" not in (payload.capabilities or []):
            return decision
        from app.api.routes.pos_frontdesk import _desk

        user_words = str(payload.message or "").split("\n\n")[0]
        from app.services import make_intent

        if make_intent.asks_visual(user_words):
            # "<shop> కి ధరల పోస్టర్ తయారు చేయి" (owner 2026-12-03): the person wants a poster / photo / design, not
            # that shop's menu -- no menu card, no order button; the brain's own answer stays.
            return decision
        shops = _desk(request).find_shops(user_words, 1)
        if not shops:
            shops = _shop_in_conversation(request, payload, decision, user_words)
        te = str(payload.locale or "").lower().startswith("te")
        # Owner 2026-12-11 (the AI decides): a shop's menu / order button REPLACES the answer only when the AI chose
        # to buy / find / order (or the person tapped our "show its menu" chip). Otherwise the AI's answer stays.
        commerce = bool(decision.get("transactional") or decision.get("mode") == "commerce"
                        or str(decision.get("action") or "") in _COMMERCE_ACTIONS or _menu_chip_tapped(user_words))
        # Shopping mode switch ON in the chat (owner 2026-11-19): every turn looks in ASKODOX-registered shops first;
        # nothing there -> the normal answer, clearly labelled as from outside ASKODOX.
        shopping = "shopping_mode" in (payload.capabilities or [])
        if not shops and "seller_mode" in (payload.capabilities or []) and decision.get("switch_mode") != "buyer" and not decision.get("buys_here"):
            # Seller side of the app (owner 2026-11-21): an item + quantity is the person's OWN shop work, so other
            # shops' menus are not offered unless a shop was named.
            return decision
        if not shops:
            # Not named: but when the person is asking for something to buy / order, the ASKODOX shops whose own menu
            # has it come FIRST, with their menu prices (the search for other sources goes on beside it).
            wants = bool(commerce or decision.get("search_ready"))
            if not wants:
                return decision  # shopping mode too: a recipe / how-to question never gets shop menus (AI decides)
            # The place the person named ("biryani in Hyderabad"), not the phone's own location.
            place = str((decision.get("entities") or {}).get("location") or "").strip()
            if place and (place.lower() in _NEAR_WORDS or not _desk(request).in_place(user_words, place)
                          or (payload.location and _desk(request).in_place(payload.location, place))):
                # Only a town the person really NAMED filters: the model writes "nearby" for "దగ్గర్లో" (probe
                # 2026-11-26: every shop vanished) or copies the known location -- those keep every shop as before.
                place = ""
            found = _desk(request).find_items(user_words, 3, place=place, but=_signed_user(request))
            if not found:
                if shopping and wants:
                    # Never promise "these are outside results" unless a search really runs this turn (a reply that only
                    # asks "how many plates?" has no results -- owner phone test 2026-11-19).
                    searching = bool(decision.get("search_ready"))
                    if te:
                        note = "ASKODOX షాపుల్లో దొరకలేదు, బయట వెతుకుతున్నాను:" if searching else "ASKODOX షాపుల్లో దొరకలేదు."
                    else:
                        note = "Not found in ASKODOX shops, searching outside:" if searching else "Not found in ASKODOX shops."
                    old = str(decision.get("reply") or "").strip()
                    return {**decision, "reply": note + ("\n\n" + old if old else ""), "outside_askodox": True}
                return decision
            best = found[0]

            def rupees(paise: int) -> str:
                return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"

            lines = [f"{s['name']}: " + ", ".join(f"{i['name']} {rupees(i['price_paise']) if i['price_paise'] > 0 else ('ధర షాప్‌ని అడగండి' if te else 'ask the shop for the price')}" for i in s["items"]) for s in found]
            head = "ASKODOX లో ఉన్నాయి (మెనూ ధరలు):" if te else "On ASKODOX (menu prices):"
            tail = "కింద బటన్‌తో ఇక్కడే ఆర్డర్ చేయండి." if te else "Tap below to order here."
            reply = head + "\n" + "\n".join(lines) + "\n" + tail
            old_reply = str(decision.get("reply") or "").strip()
            return {**decision, "reply": reply + ("\n\n" + old_reply if old_reply else ""), "app_action": {
                "key": "order_shop", "route": f"/order-desk?code={best['code']}",
                "label": f"{best['name']} ఆర్డర్" if te else f"{best['name']} order"}}
        shop = shops[0]
        reply = (f"{shop['name']} ASKODOX లో ఉంది. కింద బటన్ నొక్కి మెనూ చూసి ఇక్కడే ఆర్డర్ చేయండి."
                 if te else f"{shop['name']} is on ASKODOX. Tap below to see its menu and order here.")
        # Owner 2026-11-19: a question about the shop (hours / address / delivery / price ...) gets the shop's OWN data.
        facts = _desk(request).shop_answer(shop["id"], user_words, te)
        if not commerce:
            # Not a buy: the shop's own facts (never the AI's memory) when asked about it, and ONE chip to open its
            # menu -- never an order button (it would open the page by itself on today's apps).
            chip = _menu_chip(shop["name"], te)
            kept = [c for c in (decision.get("suggestions") or []) if c != chip][:4]
            return {**decision, **({"reply": f"{shop['name']}:\n{facts}"} if facts else {}),
                    "suggestions": kept + [chip]}
        if facts:
            reply = f"{shop['name']}:\n{facts}"
        out = {**decision, "reply": reply, "mode": "advice", "transactional": False, "search_ready": False, "app_action": {
            "key": "order_shop", "route": f"/order-desk?code={shop['code']}",
            "label": f"{shop['name']} ఆర్డర్" if te else f"{shop['name']} order"}}
        if "shop_menu" in (payload.capabilities or []):
            # Newer apps: the menu itself in the chat. The person's own words may already be an order ("2 biryani",
            # "the usual") -> it comes PREPARED and waits for one "send" tap; nothing is placed by the assistant.
            try:
                from app.api.routes.in_app_deal import _authenticated_app_user

                caller = _authenticated_app_user(request)
            except Exception:
                caller = ""
            card = _desk(request).chat_card(shop["id"], caller, user_words, te, limit=150)
            out["shop_menu"] = card
            if facts:
                out["reply"] = f"{shop['name']}:\n{facts}"
            elif not card["open"]:
                out["reply"] = card["message"]
            elif card["prepared"]:
                out["reply"] = (f"{shop['name']} కి ఆర్డర్ సిద్ధం చేశాను. కింద చూసి \"సరే, పంపు\" నొక్కండి."
                                if te else f"I prepared your order for {shop['name']}. Check it below and tap Send.")
            else:
                out["reply"] = (f"{shop['name']} మెనూ ఇదిగో. కావలసినవి + నొక్కి ఆర్డర్ పంపండి, లేదా చెప్పండి."
                                if te else f"Here is {shop['name']}'s menu. Tap + for what you want, or just say it.")
        return out
    except Exception:
        logger.exception("in_app_assistant: own-shop order lookup failed")
        return decision


def _corrections_platform(container: Any) -> Any:
    from app.api.routes.platform import platform

    return platform(container)


def _lessons(container: Any, message: str) -> list[str]:
    """Approved corrections for this question (self-correction). Never raises."""
    try:
        from app.services import answer_corrections

        return answer_corrections.lessons_for(_corrections_platform(container), str(message or "").split("\n\n")[0])
    except Exception:
        return []


def _own_kinds(request: Request) -> list[str]:
    """The kinds (templates) of the signed-in person's own shops; [] for guests or on any trouble."""
    try:
        import sqlite3

        container: Any = request.app.state.container
        header = request.headers.get("authorization") or ""
        token = header[7:].strip() if header.lower().startswith("bearer ") else ""
        user_id = verify_token(token, container.settings.session_token_secret) if token else None
        if not user_id:
            return []
        with sqlite3.connect(container.settings.database_path) as conn:
            return [str(r[0]) for r in conn.execute(
                "SELECT DISTINCT b.template FROM pos_members m JOIN pos_businesses b ON b.id = m.business_id WHERE"
                " m.app_user_id = ? AND m.active = 1 AND b.template IS NOT NULL", (user_id,)).fetchall() if r[0]]
    except Exception:
        return []


def _business_lessons(request: Request) -> list[str]:
    """ASKODOX know-how for the caller's own kinds of business (owner 2026-12-01): staff-approved lessons learned from
    many shops, used when they help the answer -- never naming or counting other shops. Never raises."""
    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        return []
    container: Any = request.app.state.container
    try:
        import sqlite3

        from app.services.shop_cameras import ShopCameras

        user_id = verify_token(token, container.settings.session_token_secret)
        if not user_id:
            return []
        db = container.settings.database_path
        with sqlite3.connect(db) as conn:
            kinds = [str(r[0]) for r in conn.execute(
                "SELECT DISTINCT b.template FROM pos_members m JOIN pos_businesses b ON b.id = m.business_id WHERE"
                " m.app_user_id = ? AND m.active = 1 AND b.template IS NOT NULL", (user_id,)).fetchall() if r[0]]
        if not kinds:
            return []
        rows = ShopCameras(db, None).approved_for(kinds)
        from app.services.answer_corrections import KNOW_HOW_PREFIX

        return [f"{KNOW_HOW_PREFIX} {r['en']} | {r['te']}" for r in rows]
    except Exception:
        return []


def _brain_failed(container: Any) -> None:
    try:
        from app.services import answer_corrections

        answer_corrections.brain_failed(_corrections_platform(container))
    except Exception:
        pass


def _user_ref(request: Request) -> str:
    import hashlib

    try:
        user = _optional_app_user(request)
    except Exception:
        user = ""
    if not user or user == "guest":
        return ""
    return hashlib.sha256(f"acr:{user}".encode()).hexdigest()[:16]


def _capture_typed_correction(container: Any, request: Request, payload: Any, decision: Any = None) -> None:
    """Owner 2026-12-05: a complaint about the last answer ("idi kaadu", "that's not what I asked") -> a staff-review
    report for the night correction agent + the complained-about question is forgotten by the answer library. The
    brain answers the complaint itself in the same turn (COMPLAINT_FIX_RULES)."""
    try:
        from app.services import answer_corrections

        brain_says = bool(isinstance(decision, dict) and decision.get("corrected") is True)
        if isinstance(decision, dict) and not brain_says:
            return  # the AI answered and read no complaint: a word ("idi kaadu" in a new question) never reports
        reported = answer_corrections.capture_typed(
            _corrections_platform(container), message=payload.message, history=list(payload.history or []),
            language=payload.locale[:10], user_ref=_user_ref(request), force=brain_says)
        if reported:
            question = answer_corrections.question_before_last_answer(list(payload.history or []))
            if question:
                from app.services import answer_library

                answer_library.library(container).forget(question)
            print(f"ASKODOX COMPLAINT FIX: reported=1 by_brain={int(brain_says)}", flush=True)
    except Exception:
        pass


class AnswerFeedbackIn(BaseModel):
    question: str = Field(default="", max_length=2000)
    answer: str = Field(min_length=1, max_length=6000)
    reason: str = Field(default="wrong", pattern="^(wrong|outdated|not_helpful|other)$")
    note: str = Field(default="", max_length=1000)
    locale: str = Field(default="", max_length=10)


@router.post("/answer-feedback")
def answer_feedback(body: AnswerFeedbackIn, request: Request) -> dict[str, Any]:
    """The 'Wrong answer' button on a reply (self-correction): masked question + reply go to staff
    review (Command Center -> Wrong answers & corrections). Anyone may report; a few per minute."""
    from app.services import answer_corrections, rate_limit

    rate_limit.check(request, "answer_feedback", limit=10)
    container: Any = request.app.state.container
    if body.question:
        try:  # a reported answer is never given again from the answers library
            from app.services import answer_library
            answer_library.library(container).forget(body.question)
        except Exception:
            pass
    row = answer_corrections.report(_corrections_platform(container), question=body.question, answer=body.answer,
                                    reason=body.reason, note=body.note, language=body.locale,
                                    source="button", user_ref=_user_ref(request))
    return {"ok": True, "reference": row.get("id")}


def _record_knowledge_gap(container: Any, decision: dict[str, Any], payload: Any) -> None:
    """A turn the AI could not confirm, or that the user corrected, becomes a
    ``knowledge_gap`` event (subject + reasons + language only -- no identity,
    no message text) for Command Center -> Demand Intelligence. Never raises."""
    try:
        from app.api.routes.platform import platform
        from app.services import live_lookup

        user_text = str(payload.message or "").split("\n\n")[0]
        reasons = live_lookup.gap_reasons(decision, user_text)
        if not reasons:
            return
        subject = live_lookup.model_phrase(user_text)
        if not subject:
            for turn in reversed(list(payload.history or [])[-6:]):
                if turn.role == "user":
                    subject = live_lookup.model_phrase(turn.text)
                    if subject:
                        break
        if not subject:
            subject = str((decision.get("entities") or {}).get("subject") or (decision.get("grounding") or {})
                          .get("query") or "")[:80]
        if not subject:
            return
        platform(container).repo.record_event(
            "knowledge_gap", detail={"subject": subject[:80], "reasons": reasons[:6],
                                     "mode": (decision.get("grounding") or {}).get("mode")},
            language=str(payload.locale or "")[:12], source="assistant")
    except Exception:
        logger.debug("knowledge gap not recorded", exc_info=True)


def chat_is_free_on_side(capabilities: Any) -> bool:
    """Owner 2026-12-04: the plain Me-side chat is the free, generous one; the My Business side (and an app that
    sends no side) keeps spending the 'chat' use. Heavy tools (video, files, deep think) charge on their own."""
    caps = capabilities or ()
    return "buyer_mode" in caps and "seller_mode" not in caps


def _asks_bigger_job(words: str, history: Any) -> bool:
    """The person said yes to ASKODOX's own "shall I do it fully?" (the one paid chat use, owner 2026-12-16)."""
    from app.services import deep_think

    turns = [t if isinstance(t, dict) else {"role": getattr(t, "role", ""), "text": getattr(t, "text", "")}
             for t in (history or [])]
    return deep_think.chip_or_yes(words, turns)


def _reserve_credits(request: Request, locale: str | None, capabilities: Any = None, *,
                     deep: bool = False) -> dict[str, Any] | None:
    """AI Credits: reserve one 'chat' use ('reasoning' for a bigger job, on both sides of the app) for a signed-in caller BEFORE the model runs (atomic, never below zero).
    Charging off / not signed in / any credits problem -> None (the assistant behaves exactly as before)."""
    import uuid

    from app.api.routes.ai_credits import ai_credits
    from app.services.ai_credits import CreditsError

    container = request.app.state.container
    if "seller_mode" in (capabilities or ()) and "buyer_mode" not in (capabilities or ()):
        from app.services import ai_usage_meter

        ai_usage_meter.note_side("business")  # usage report: this chat turn is shop work
    if deep:
        from app.services import ai_usage_meter

        ai_usage_meter.note_deep()  # the cost book keeps the bigger job apart: it has its own rate
    if not deep and chat_is_free_on_side(capabilities):
        return None
    try:
        service = ai_credits(container)
        if not service.settings()["charging"]:
            return None
        from app.api.routes.in_app_deal import _authenticated_app_user

        user = _authenticated_app_user(request)
    except Exception:
        return None
    ref = (request.headers.get("x-askodox-request-id") or "").strip()[:60] or uuid.uuid4().hex
    ref = f"{user}:{ref}"
    try:
        result = service.reserve(user, "reasoning" if deep else "chat", ref)
    except CreditsError as error:
        if error.code != "insufficient":
            return None
        te = str(locale or "").lower().startswith("te")
        reply = ("ఈ రోజు ఉచిత AI భాగం అయిపోయింది. రేపు మళ్ళీ ఉచితంగా వస్తుంది, లేదా ఇప్పుడే Profile → AI Credits "
                 "లో రీఛార్జ్ చేసుకోవచ్చు. 'నేను' వైపు మామూలు చాట్, వెతకడం, ఆర్డర్లు, POS, పేమెంట్ వాయిస్, "
                 "బిల్లులు, బాకీ ఎప్పటిలాగే పనిచేస్తాయి." if te else
                 "Today's free AI part is used up. It refills tomorrow. Recharge now in Profile → AI Credits. "
                 "Everyday chat on the Me side, search, orders, POS, payment voice, bills and dues keep working.")
        if deep:
            reply = ("ఈ పెద్ద పనికి AI Credits కావాలి. Profile → AI Credits లో రీఛార్జ్ చేస్తే పూర్తిగా చేసి "
                     "ఇస్తాను. టైప్ చేసి అడిగే మామూలు ప్రశ్నలు ఎప్పటిలాగే ఉచితం." if te else
                     "This bigger job needs AI Credits. Recharge in Profile → AI Credits and I will do it fully. "
                     "Ordinary typed questions stay free.")
        return {"blocked": True, "reply": reply,
                "credits": {"status": "insufficient", "needed_paise": error.detail.get("needed_paise"),
                            "balance_paise": error.detail.get("balance")}}
    except Exception:
        return None
    return {"user": user, "ref": ref,
            "credits": {"status": "charged" if result.get("charged") else ("free" if result.get("free") else "none"),
                        "paise": result.get("paise", 0), "mode": result.get("mode"),
                        "balance_paise": service.balance(user)}}


def _release_credits(request: Request, metered: dict[str, Any]) -> None:
    try:
        from app.api.routes.ai_credits import ai_credits

        if metered.get("user") and metered.get("ref"):
            ai_credits(request.app.state.container).release(metered["user"], metered["ref"])
    except Exception:
        pass


def _accepts(fn: Any, name: str) -> bool:
    import inspect

    try:
        return name in inspect.signature(fn).parameters
    except (TypeError, ValueError):
        return False


def _learn_about_me(request: Request, service: Any, words: str) -> None:
    """About-you memory (owner 2026-12-01): a message that talks about the person is read for facts in a background
    thread (one small model call, never delays the answer). Signed-in only; memory switched off = nothing."""
    from app.services import memory_facts

    if not memory_facts.about_me(words) or not hasattr(service, "write_text"):
        return
    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        return
    container: Any = request.app.state.container
    try:
        user_id = verify_token(token, container.settings.session_token_secret)
        db = container.settings.database_path
        from app.services import profile_memory
        if not user_id or not profile_memory.enabled(db, user_id):
            return
        import threading
        from app.services import ai_usage_meter

        def run() -> None:
            memory_facts.learn(db, user_id, words, lambda prompt: service.write_text(prompt, max_tokens=300))

        threading.Thread(target=ai_usage_meter.carry(run), daemon=True, name="askodox-memory-facts").start()
    except Exception:
        logger.exception("in_app_assistant: about-you memory not started")


def _signed_user(request: Request) -> str:
    """The signed-in caller's id, "" for a guest. Never raises."""
    try:
        header = request.headers.get("authorization") or ""
        token = header[7:].strip() if header.lower().startswith("bearer ") else ""
        return str(verify_token(token, request.app.state.container.settings.session_token_secret) or "") if token else ""
    except Exception:  # noqa: BLE001
        return ""


def _user_memory(request: Request) -> list[str]:
    """The signed-in caller's own earlier requests (profile memory, when they allow it, + backed-up chat titles).
    No token / invalid token / memory off -> nothing (the assistant works the same, just less personal)."""
    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        return []
    container: Any = request.app.state.container
    try:
        user_id = verify_token(token, container.settings.session_token_secret)
        if not user_id:
            return []
        from app.services import home_for_you

        return home_for_you.told(container.settings.database_path, user_id)
    except Exception:
        logger.exception("in_app_assistant: user memory unavailable")
        return []


class GuideAskIn(BaseModel):
    # The pages this person can open right now (owner 2026-12-16: "open the bill page" on the bar only got talk).
    pages: list[GuidePageIn] = Field(default_factory=list, max_length=160)
    question: str = Field(min_length=1, max_length=600)
    screen: str = Field(default="", max_length=120)
    steps: list[str] = Field(default_factory=list, max_length=12)
    guides: list[str] = Field(default_factory=list, max_length=60)
    locale: str = Field(default="", max_length=10)
    # "page" (owner 2026-12-07, the eye on the bottom bar): ONE short line that says what this page is for and the
    # first thing to tap, in the person's language. Fixed per page + language, so it is kept (`_GUIDE_PAGE_LINES`).
    mode: str = Field(default="", pattern="^(|simpler|page|say)$")
    # The shop whose page is in front (owner 2026-12-18): its own items and prices answer "what does X cost here".
    business_id: str = Field(default="", max_length=60)
    # The phone has the one-setup layout (owner 2026-12-22): directions follow it.
    one_setup: bool = False
    # ... with one name on top (owner 2027-01-02).
    place_on_top: bool = False


def _guide_shop_items(request: Request, business_id: str) -> str:
    """THIS shop's own items for the page help (owner 2026-12-18, the desk said "tea is usually Rs 20-30" while the
    shop sells it at Rs 10). Only for the shop's owner / staff (signed token); "" otherwise. Never another shop's."""
    business_id = (business_id or "").strip()
    if not business_id:
        return ""
    user = _signed_user(request)
    if not user:
        return ""
    try:
        import sqlite3

        from app.services.pos_menu_voice import rupees

        db = request.app.state.container.settings.database_path
        with sqlite3.connect(db) as conn:
            mine = conn.execute(
                "SELECT 1 FROM pos_businesses WHERE id = ? AND owner_user_id = ? UNION SELECT 1 FROM pos_members"
                " WHERE business_id = ? AND app_user_id = ? AND active = 1", (business_id, user, business_id, user)).fetchone()
            if not mine:
                return ""
            rows = conn.execute("SELECT name, name_te, price_paise FROM pos_products WHERE business_id = ? AND active = 1"
                                " ORDER BY name LIMIT 120", (business_id,)).fetchall()
    except Exception:  # noqa: BLE001 -- the help still answers, just without the list
        logger.exception("guide shop items failed")
        return ""
    lines = [f"{r[0]}{' / ' + r[1] if r[1] else ''} = {rupees(int(r[2] or 0))}" for r in rows]
    return (
        "THIS SHOP'S OWN ITEMS AND PRICES (name = price):\n" + ("\n".join(lines) if lines else "(no items yet)") + "\n"
        "A question about the price or stock of an item is about THIS shop: answer ONLY from this list (match by "
        "meaning in any language: chai / టీ = Tea). Never give a usual, market or other shops' price for it. An item "
        "not on the list = say it is not in this shop's items yet and that the owner can add it on the Items page.\n")


# One "what is this page" line per page + language, made once and kept in this process (small, a few hundred pages).
_GUIDE_PAGE_LINES: dict[tuple[str, ...], str] = {}


_GUIDE_PAGE_TAG = re.compile(r"\[\s*page\s*:\s*([A-Za-z0-9_.\-]+)\s*(?::\s*(open|button)\s*)?\]", re.IGNORECASE)


def _guide_pages_block(pages: list[GuidePageIn]) -> str:
    """The AI picks the page by meaning (never a word list); the app opens it."""
    # Keys: s. / t. = the shop in view, b. = the person's own side (the app's page ids).
    shop = [f"{p.key} = {p.name}" for p in pages if not p.key.startswith("b.")]
    own = [f"{p.key} = {p.name}" for p in pages if p.key.startswith("b.")]
    # Live check 2026-12-16: "open my bill page" from a shop owner opened the bills shops had sent to him.
    shop_first = (
        "This person has a shop, so words that fit both lists ('my bill page', 'bill', 'invoice', 'orders', 'my QR') "
        "mean the SHOP'S page: 'my bill page' / 'open bill' = the page that MAKES a bill; 'old bills' / 'invoices' = "
        "the shop's bill history. Choose a personal page only when they clearly speak as a customer (bills a shop "
        "sent to me, things I bought, my home).\n")
    return (
        "PAGES THE APP CAN OPEN FOR THEM NOW (key = name):\n"
        + ("THEIR OWN SHOP'S pages (they run or work in this shop):\n" + "\n".join(shop) + "\n" if shop else "")
        + ("Their PERSONAL pages (as a customer / at home):\n" + "\n".join(own) + "\n" if own else "")
        + (shop_first if shop and own else "")
        + "If they ask to open, go to, or be SHOWN a page, or to be shown how / where to do a job that is done on one "
        "of these pages, the app opens it by itself: say in one short line that you are opening that page, then (if "
        "they asked how) the first thing to tap there, and write as the very LAST line exactly [page:KEY:open]. The same "
        "when they ASK YOU TO DO a job that is done on another page of this list ('upload this purchase bill', 'enter "
        "the stock', 'add a customer'): open that job's own page, never the shop details page, and do not explain it "
        "first. If they "
        "only ask a question and one of these pages is where it is done, answer it and end with the last line "
        "[page:KEY:button]. Use only a key from this list; none fits = no such line. Never tell them to look for a page "
        "of this list in Profile, a menu or the three lines: you open it for them. Say the page's name exactly "
        "as listed, in their language.\n")


def _guide_take_page(text: str, pages: list[GuidePageIn]) -> tuple[str, dict[str, Any] | None]:
    """The AI's page line off the words; only a page the app offered counts."""
    found = None
    known = {p.key: p for p in pages}
    for match in _GUIDE_PAGE_TAG.finditer(text):
        key = match.group(1).lower()
        if key in known:
            found = {"key": key, "open": (match.group(2) or "button").lower() == "open"}
    return _GUIDE_PAGE_TAG.sub("", text).strip(), found


def _guide_language(locale: str) -> str:
    """The reply language rule for the page guide: the person's own language, in its own script."""
    from app.services.universal_ai_assistant_service import _LANGUAGE_NAMES

    code = (locale or "").lower().split("-")[0].split("_")[0]
    name = _LANGUAGE_NAMES.get(code)
    if code == "te":
        return "Reply in simple Telugu (Telugu script).\n"
    if not name or code == "en":
        return "Reply in simple English.\n"
    return f"Reply in simple {name}, written in its own script.\n"


class GuideFeedbackIn(BaseModel):
    path: str = Field(min_length=1, max_length=120)
    step: str = Field(pattern="^(understood|not_understood|simpler|shown|told)$")


def _guide_feedback(container: Any):
    store = getattr(container, "guide_feedback", None)
    if store is None:
        from app.services.guide_feedback import GuideFeedback

        store = GuideFeedback(container.settings.database_path)
        try:
            container.guide_feedback = store
        except Exception:
            pass
    return store


@router.post("/guide/feedback")
def guide_feedback(payload: GuideFeedbackIn, request: Request) -> dict:
    """Understood / not understood on a page guide (counted per page + day, no person)."""
    from app.services import rate_limit

    rate_limit.check(request, "guide_feedback", limit=60)
    return {"recorded": _guide_feedback(request.app.state.container).record(payload.path, payload.step)}


@router.post("/guide/ask")
def guide_ask(payload: GuideAskIn, request: Request) -> dict:
    """The on-screen guide answers a question about using the app, grounded on the screen's own help text
    and the list of guides. Plain text; "" when no model answered (the app says so honestly)."""
    from app.services import paid_guard

    paid_guard.allow(request, "ask")
    container: Any = request.app.state.container
    service = container.universal_ai_assistant_service
    # Owner 2026-11-24 ("I did not understand" -- no sales executive should have to explain): say it again in the
    # simplest words with one everyday example, from the same screen help only.
    simpler = payload.mode == "simpler"
    page = payload.mode == "page"
    # The line is written from the steps the CALLER sends: they are part of the key, or a stranger's made-up steps would
    # be told to everybody who opens this page (full audit 2026-12-28).
    page_key = (payload.screen.strip()[:120], (payload.locale or "en").lower()[:10],
                hashlib.sha256(json.dumps(payload.steps, ensure_ascii=False).encode()).hexdigest()[:24])
    if page and page_key in _GUIDE_PAGE_LINES:
        return {"answer": _GUIDE_PAGE_LINES[page_key], "source": "kept"}
    # "say" (owner 2026-12-07: "why only Telugu and English?"): a line the eye speaks (something did not go through,
    # what to write in a box) put into the person's own language. Kept per line + language.
    if payload.mode == "say":
        say_key = ("say:" + payload.question.strip()[:600], (payload.locale or "en").lower()[:10])
        if say_key in _GUIDE_PAGE_LINES:
            return {"answer": _GUIDE_PAGE_LINES[say_key], "source": "kept"}
        prompt = ("Put this short message from the ASKODOX app into the language below, simple spoken words, same "
                  "meaning, nothing added, keep names, numbers and amounts exactly. Plain text only.\n"
                  + _guide_language(payload.locale) + f"Message: {payload.question.strip()[:600]}")
        try:
            said = service.write_text(prompt, max_tokens=300) if hasattr(service, "write_text") else ""
        except Exception:
            logger.exception("guide_say failed")
            said = ""
        said = said.strip()
        if said:
            if len(_GUIDE_PAGE_LINES) > 3000:
                _GUIDE_PAGE_LINES.clear()
            _GUIDE_PAGE_LINES[say_key] = said
        return {"answer": said, "source": "ai" if said else "none"}
    if page:
        task = ("The person just opened this screen for the first time. In ONE short spoken sentence (two at most) say "
                "what this screen is for and the ONE first thing to tap. Warm and plain, like a helper standing next to "
                "them.")
    elif simpler:
        task = ("The person heard this screen's guide and said they DID NOT UNDERSTAND. Explain again what this screen is "
                "for and the ONE first thing to tap, in 2-3 very short sentences, much simpler words than before, with one "
                "everyday shop example. Do not repeat the guide word for word.")
    else:
        task = ("Answer the question about USING THE ASKODOX APP in 2-4 very short, simple sentences, step by step, like "
                "speaking to them. A question about THIS screen itself -- what it is, what it is for, what its name "
                "means, what use it is -- is ALWAYS answered from 'What this screen does' in your own simple words with "
                "one everyday example of when it helps; never say you are not sure about this screen (owner 2026-12-07: "
                "'My tickets -- what is it for?' got 'I cannot say').")
    if page or simpler:
        grounding = (" Use ONLY the screen help and guide list below; if they do not cover it, say you are not "
                     "sure, and START that reply with the tag [unsure]. Never invent buttons or features.")
        app_block = ""
    else:
        # Owner 2026-12-08: "ఏం అడిగినా తెలియదు అంటే కన్ను ఎందుకు, దండగ" -- the eye answers EVERY question: this screen
        # first, then the whole app (its real pages), then plain general knowledge. Never "I do not know, ask the chat".
        grounding = (" Answer ANY question: about this screen from 'What this screen does'; about another part of the "
                     "app from the ASKODOX facts below (name the page to open); anything else (a word, a price idea, "
                     "a how-to, business advice) from your own general knowledge, short and practical. Never say you "
                     "cannot help, never send them to the chat. Never invent a button. If they ask you to FILL or DO "
                     "something on this screen, say plainly what to tap or what to say, with one example from their "
                     "kind of business. Start with [unsure] ONLY if you truly have no useful answer.")
        try:
            from app.services import askodox_self

            app_block = askodox_self.prompt_block()
        except Exception:
            app_block = ""
        app_block += _guide_shop_items(request, payload.business_id)
        from app.services import one_setup

        app_block += one_setup.prompt_block((one_setup.CAPABILITY, *([one_setup.PLACE_ON_TOP] if payload.place_on_top else [])) if payload.one_setup else (), tell=False)
        app_block += one_setup.page_list() if payload.one_setup else ""
    prompt = (
        "You are the friendly ASKODOX app guide talking to a shop owner or customer in India who may not read well. "
        + task + grounding + " No markdown, no lists symbols."
        + ' Never write the word "ఆపు"; the answers are అవును / సరిచెయ్యి / కాదు (కాదు already means stop).\n'
        + app_block
        + (_guide_pages_block(payload.pages) if payload.pages and not page and not simpler else "")
        + _guide_language(payload.locale)
        + f"Current screen: {payload.screen[:120]}\n"
        + "What this screen does: " + " ".join(s[:300] for s in payload.steps[:12]) + "\n"
        + "Guides the app has: " + "; ".join(g[:80] for g in payload.guides[:60]) + "\n"
        + f"Question: {payload.question[:600]}"
    )
    try:
        text = service.write_text(prompt, max_tokens=400) if hasattr(service, "write_text") else ""
    except Exception:
        logger.exception("guide_ask failed")
        text = ""
    text, target = _guide_take_page(text.strip(), payload.pages)
    if target:
        if text.lower().startswith("[unsure]"):
            text = text[len("[unsure]"):].strip()
        logging.getLogger("uvicorn.error").info("ASKODOX GUIDE PAGE key=%s open=%s", target["key"], target["open"])
        return {"answer": text, "source": "ai", "page": target}
    if text.lower().startswith("[unsure]") or not text:
        # Owner 2026-12-07: the cloud must learn where the eye could not help -- one eye report (page + question,
        # masked, no person), read from the deploy log `ASKODOX EYE REPORT`.
        text = text[len("[unsure]"):].strip() if text.lower().startswith("[unsure]") else text
        if not page and not simpler:
            try:
                from app.services import eye_reports

                saved = eye_reports.service(container).record(
                    "/screen:" + (payload.screen.strip()[:80] or "?"), "unsure_answer" if text else "no_answer",
                    payload.question, lang=(payload.locale or "")[:10])
                if saved:
                    logging.getLogger("uvicorn.error").info("ASKODOX EYE REPORT page=%s kind=%s count=%s msg=%s", saved["page"], saved["kind"],
                                saved["count"], saved["message"])
            except Exception:
                logger.exception("eye report failed")
    if page and text and page_key[0]:
        if len(_GUIDE_PAGE_LINES) > 3000:
            _GUIDE_PAGE_LINES.clear()
        _GUIDE_PAGE_LINES[page_key] = text
    return {"answer": text, "source": "ai" if text else "none"}


def _intelligence(message: str, locale: str, decision: dict | None = None) -> dict[str, Any] | None:
    """The refusal (stop words OR the AI's ``unsafe``) or the card the AI chose (``info_card``); owner 2026-12-11:
    a word never starts a card. Never lets the intelligence layer break the main conversation."""
    try:
        from app.services.intelligence_gate import build

        decision = decision or {}
        return build(message, locale, unsafe=str(decision.get("unsafe") or ""),
                     info_card=str(decision.get("info_card") or ""))
    except Exception:
        logging.getLogger(__name__).exception("intelligence gate failed")
        return None


class SpeakRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2500)
    locale: str = ""
    voice: str = Field(default="automatic", pattern="^(automatic|male|female|male2|female2)$")
    # Owner 2026-11-21 ("2 voices"): a long reply is spoken in parts; once the first part came from one engine the app
    # asks for that SAME engine for the rest. "elevenlabs" = ElevenLabs only (waits longer, never Sarvam); "sarvam" =
    # skip ElevenLabs. Empty = ElevenLabs first, Sarvam when it fails (older apps, the first part).
    engine: str = Field(default="", pattern="^(|elevenlabs|sarvam)$")
    # "guide" = a fixed page-guide line: recorded once on the server and played to everyone after that.
    purpose: str = Field(default="", pattern="^(|guide)$")
    # The new look's phones ask for it (owner 2026-12-27: his phone first): Telugu money, weights, times said as words.
    words: bool = False


# ElevenLabs eleven_v3 sometimes needs > 8 s for a long Telugu part; a part asked for with engine=elevenlabs is
# fetched while the previous part plays, so it may wait this long instead of switching voices.
LOCKED_ELEVENLABS_TIMEOUT_S = 20.0


def _voice_letters(request: Request, payload: SpeakRequest) -> Any:
    """Counts the letters the voice company is paid for (full audit 2026-12-28). A kept line costs nothing and is never
    counted, so a new phone may still fetch its whole pack of payment sounds. Every phone in use asks without its
    sign-in, so the count is by address until it sends one. The payment voice and the new page lines have their own rows
    (paid_guard.py says why, and how many letters a busy counter speaks)."""
    from app.services import paid_guard

    job = "guide" if payload.purpose == "guide" else "pay" if paid_guard.payment_voice(
        request, text=payload.text, engine=payload.engine, voice=payload.voice, purpose=payload.purpose, words=payload.words) else ""

    def ask(letters: int) -> None:
        paid_guard.allow(request, job or ("say_short" if letters <= paid_guard.SHORT_LINE else "say"), letters)

    return ask


@router.post("/voice/speak")
def speak_in_app_reply(payload: SpeakRequest, request: Request) -> Response:
    """Main Chat reply voice through the existing Sarvam Bulbul v3 pipeline
    (SarvamTTSVoiceAssistantService.synthesize, until now used only by the
    WhatsApp webhook). Returns audio only when Sarvam actually produced it;
    any other path is a 503 so the app can fall back to device TTS and say
    so honestly."""
    container: Any = request.app.state.container
    if not _feature_enabled(container, "voice.sarvam_tts"):
        raise HTTPException(status_code=503, detail="TTS_DISABLED")
    # Human-sounding ElevenLabs voice first (owner 2026-10-28); Sarvam below is
    # the fallback, then device TTS in the app.
    locked = payload.engine == "elevenlabs"
    if payload.engine != "sarvam" and _feature_enabled(container, "voice.elevenlabs_tts"):
        eleven = _elevenlabs(container)
        if eleven.configured:
            import time as _time

            started = _time.monotonic()
            # Owner 2026-11-23: ONE voice for every reply / payment, every language (elevenlabs_tts.APP_VOICE). Older
            # apps still send Profile / payment-alert choices (male, female2 ...): ignored, the header below echoes them
            # so those apps keep accepting the audio.
            try:
                from app.services import elevenlabs_tts
                from app.services.elevenlabs_tts import KEEP_MODEL
                extra = {"keep": True, "model_override": KEEP_MODEL} if payload.purpose == "guide" else {}
                from app.services import voice_tags
                # A chat sentence the brain gave a feeling (voice_tags.take) gets it back here; guide lines and
                # payment parts were never recorded, so they stay plain.
                from app.services.speech_words import for_voice
                said = payload.text
                if payload.purpose != "guide" and voice_tags.speaks_tags(getattr(eleven, "model", "")):
                    said = voice_tags.for_speech(payload.text)
                said = for_voice(said, payload.locale)  # "షాప్ / టేబుల్" is said "షాప్ లేదా టేబుల్", never "slash"
                # Guide lines are recorded once: their words must not change. ASKODOX_NUMBERS_ALOUD=all = every phone.
                everyone = (os.getenv("ASKODOX_NUMBERS_ALOUD") or "").strip().lower() == "all"
                if payload.purpose != "guide" and (payload.words or everyone):
                    from app.services.voice_numbers import aloud
                    said = aloud(said, payload.locale)  # "₹1,280" is said "వెయ్యి రెండు వందల ఎనభై రూపాయలు"
                # Owner 2026-12-09: no Sarvam voice any more, so a long line waits longer instead of switching.
                wait = LOCKED_ELEVENLABS_TIMEOUT_S if (locked or len(said) > 150 or payload.purpose == "guide") else None
                with elevenlabs_tts.before_paying(_voice_letters(request, payload)):
                    spoken = eleven.synthesize(said, voice="automatic", locale=payload.locale,
                                               timeout_seconds=wait, **extra)
            except TypeError:  # a test double without the timeout argument
                spoken = eleven.synthesize(said, voice="automatic", locale=payload.locale)
            _observe_elevenlabs(spoken)
            # Where a spoken turn's time goes (owner 2026-11-16: talk felt slow). print(): app loggers at INFO never
            # reached Railway, so the fallback reason was invisible (owner 2026-11-21). chars + ms + status, no text.
            print(f"ASKODOX VOICE SPEAK path=elevenlabs chars={len(payload.text)} "
                  f"ms={int((_time.monotonic() - started) * 1000)} ok={bool(spoken.get('success'))} "
                  f"status={spoken.get('status')} locked={locked} cache={bool(spoken.get('cache_hit'))}", flush=True)
            if spoken.get("success") and spoken.get("content"):
                return Response(
                    content=bytes(spoken["content"]),
                    media_type="audio/mpeg",
                    headers={
                        "X-ASKODOX-TTS-Path": "elevenlabs",
                        "X-ASKODOX-TTS-Model": str(spoken.get("model") or ""),
                        "X-ASKODOX-TTS-Language": str(spoken.get("language_code") or ""),
                        "X-ASKODOX-TTS-Voice": payload.voice,
                        # Owner 2026-11-23: the phone keeps payment-voice parts per voice; a new voice id makes it drop
                        # the old parts so a sentence is never put together from two voices (not a secret).
                        "X-ASKODOX-TTS-Voice-Id": str(spoken.get("voice_id") or ""),
                    },
                )
            if locked or not _sarvam_voice_allowed():  # never a second voice mid-reply; Sarvam voice is off
                raise HTTPException(status_code=503, detail=str(spoken.get("status") or "ELEVENLABS_FAILED"))
    if locked or not _sarvam_voice_allowed():
        raise HTTPException(status_code=503, detail="ELEVENLABS_UNAVAILABLE")
    synthesize = getattr(container.voice_assistant_service, "synthesize", None)
    if not callable(synthesize):
        raise HTTPException(status_code=503, detail="TTS_UNAVAILABLE")
    # Owner 2026-11-23: the app voice is female in every language, so the Sarvam fallback is always its female
    # speaker, whatever an older app still asks for.
    gender = "female"
    try:
        result = synthesize(payload.text, voice=gender) or {}
    except TypeError:  # an engine without voice choice speaks its own voice (there is no user choice any more)
        result = synthesize(payload.text) or {}
    path = str(result.get("tts_path") or "")
    audio = result.get("content")
    if not result.get("success") or not path.startswith("sarvam") or not audio:
        raise HTTPException(status_code=503, detail=str(result.get("status") or "SARVAM_TTS_UNAVAILABLE"))
    return Response(
        content=bytes(audio),
        media_type=str(result.get("mime_type") or "audio/ogg"),
        headers={
            "X-ASKODOX-TTS-Path": path,
            "X-ASKODOX-TTS-Model": str(result.get("model") or ""),
            "X-ASKODOX-TTS-Language": str(result.get("language_code") or ""),
            "X-ASKODOX-TTS-Voice": payload.voice,
        },
    )


def _sarvam_voice_allowed() -> bool:
    """Owner 2026-12-09: the Sarvam reply voice "does not sound good at all" -- removed. When ElevenLabs cannot speak,
    the app uses the phone's own voice. ASKODOX_SARVAM_VOICE=yes brings the old fallback back (listening / speech-to-text
    on Sarvam is not touched)."""
    return os.getenv("ASKODOX_SARVAM_VOICE", "").strip().lower() in {"1", "yes", "true", "on"}


def _elevenlabs(container: Any) -> Any:
    """One ElevenLabs client per process (its cache keeps repeated guide lines instant)."""
    service = getattr(container, "elevenlabs_tts", None)
    if service is None:
        from app.services.elevenlabs_tts import ElevenLabsTTS

        cache_dir = None
        try:
            cache_dir = os.path.join(os.path.dirname(os.path.abspath(container.settings.database_path)), "tts_cache")
        except Exception:
            pass
        service = ElevenLabsTTS(cache_dir=cache_dir)
        try:
            container.elevenlabs_tts = service
        except Exception:
            pass
    return service


def _observe_elevenlabs(result: dict[str, Any]) -> None:
    """Provider health from the real answer (quota / auth / errors), never key presence."""
    try:
        from app.services import provider_health

        if result.get("cache_hit") or result.get("status") in ("ELEVENLABS_UNSUPPORTED_LANGUAGE", "EMPTY_TTS_TEXT"):
            return  # no call was made
        provider_health.record("elevenlabs_tts", ok=bool(result.get("success")),
                               status_code=result.get("status_code"), reason=str(result.get("status") or ""))
    except Exception:
        pass


_AUDIO_MIME_BY_SUFFIX = {
    ".m4a": "audio/mp4",
    ".mp4": "audio/mp4",
    ".aac": "audio/aac",
    ".wav": "audio/wav",
    ".ogg": "audio/ogg",
    ".opus": "audio/opus",
    ".mp3": "audio/mpeg",
    ".webm": "audio/webm",
}


def _audio_mime_type(content_type: str | None, filename: str | None) -> str:
    """Multipart clients often send application/octet-stream; Sarvam needs
    the real audio type, so fall back to the file extension."""
    declared = str(content_type or "").split(";", 1)[0].strip().lower()
    if declared.startswith("audio/"):
        return declared
    name = str(filename or "").lower()
    for suffix, mime in _AUDIO_MIME_BY_SUFFIX.items():
        if name.endswith(suffix):
            return mime
    return "audio/mp4"


MAX_VOICE_BYTES = 10 * 1024 * 1024  # about ten minutes of a phone's recording


@router.post("/voice/transcribe")
def transcribe_in_app_voice(
    request: Request,
    audio: UploadFile = File(...),
    locale: str = Form(default=""),
) -> dict[str, Any]:
    """Transcribe the app mic. Owner 2026-12-09: ElevenLabs (Scribe) only -- Sarvam is stopped; it listens again only
    when ASKODOX_SARVAM_STT=yes (emergency switch)."""
    from app.services import paid_guard

    container: Any = request.app.state.container
    paid_guard.allow(request, "listen")
    audio_bytes = audio.file.read(MAX_VOICE_BYTES + 1)
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="Empty audio upload")
    if len(audio_bytes) > MAX_VOICE_BYTES:
        raise HTTPException(status_code=413, detail="This recording is too long -- please say it in parts")
    from app.services import auto_language

    return hear_words(container, audio_bytes, audio.content_type, audio.filename, auto_language.usual_of(request) or locale)


def hear_words(container: Any, audio_bytes: bytes, content_type: str | None, filename: str | None, locale: str = "") -> dict[str, Any]:
    """The one speech reader, for the app's mic and for the owner's AI team meeting (company_meeting.py). Never keeps the audio."""
    mime = _audio_mime_type(content_type, filename)
    from app.services import elevenlabs_stt

    result = elevenlabs_stt.transcribe(audio_bytes, mime_type=mime, locale=locale)
    print(f"ASKODOX VOICE LISTEN path=elevenlabs ok={bool(result.get('success'))} status={result.get('status')} "
          f"code={result.get('status_code', '')} reason={result.get('reason', '')} model={result.get('model', '')} "
          f"heard={result.get('language_code', '')} sure={result.get('sure', '')} asked_again={bool(result.get('asked_again'))} "
          f"bytes={len(audio_bytes)}", flush=True)
    if not result.get("success") and elevenlabs_stt.sarvam_listening_allowed():
        svc = container.voice_assistant_service
        result = getattr(svc, "inner", svc).transcribe(audio_bytes=audio_bytes, mime_type=mime)
    transcript = str((result or {}).get("transcript") or (result or {}).get("text") or "").strip()
    if not transcript:
        raise HTTPException(status_code=422, detail="Voice transcription failed")
    # Owner 2026-11-20: the app's own name is written right ("class codex" / "ఆక్సోడెక్స్" -> ASKODOX).
    from app.services.askodox_self import fix_spoken_name

    transcript = fix_spoken_name(transcript)
    # Safe diagnostics only: sizes and counts, never audio or transcript text.
    diagnostics = {
        "upload_bytes": len(audio_bytes),
        "audio_seconds": (result or {}).get("audio_seconds"),
        "segments": (result or {}).get("segments"),
        "path": (result or {}).get("transcription_path"),
        "transcript_chars": len(transcript),
        "transcript_words": len(transcript.split()),
    }
    logger.info("in_app_voice_transcribe %s", " ".join(f"{k}={v}" for k, v in diagnostics.items()))
    return {
        "transcript": transcript,
        "locale": locale,
        "provider": str((result or {}).get("provider") or "elevenlabs"),
        "diagnostics": diagnostics,
    }


# ------------------------------------------------------------------ support --
# 2026-09-26: ASKODOX AI is first-line support. The app escalates only when
# the AI could not resolve an issue (or earlier for critical issues such as
# payments, disputes or safety). The case carries the full context so the
# Support/Admin Command Center never asks the user to repeat themselves.


class SupportTurn(BaseModel):
    role: str
    text: str = Field(max_length=4000)


class SupportEscalationRequest(BaseModel):
    issue: str = Field(min_length=1, max_length=2000)
    category: str = "GENERAL"  # every text here is cut to a size in the route, never refused: old phones send long ones
    critical: bool = False
    conversation: list[SupportTurn] = Field(default_factory=list)
    requirement: dict[str, Any] = Field(default_factory=dict)
    deal_id: str | None = None
    counterpart: str | None = None
    actions_tried: list[str] = Field(default_factory=list)
    status: str = ""
    active_role: str = ""
    locale: str = ""


def _feature_enabled(container: Any, key: str) -> bool:
    # Lazy import keeps this module importable on its own; never raises.
    try:
        from app.api.routes.command_center import feature_enabled

        return feature_enabled(container, key)
    except Exception:
        return True


def _support_repository(container: Any) -> SupportEscalationRepository:
    repository = getattr(container, "support_escalation_repository", None)
    if repository is None:
        repository = SupportEscalationRepository(container.settings.database_path)
        container.support_escalation_repository = repository
    return repository


def _optional_app_user(request: Request) -> str:
    """Signed-in user when a valid token is sent; guests can still escalate."""
    container: Any = request.app.state.container
    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if token:
        user = verify_token(token, container.settings.session_token_secret)
        if user:
            return user
    return "guest"


def support_channels(case_id: Any = None) -> dict[str, Any]:
    whatsapp = "".join(ch for ch in os.getenv("SUPPORT_WHATSAPP_NUMBER", "") if ch.isdigit())
    phone = os.getenv("SUPPORT_PHONE_NUMBER", "").strip()
    # The case reference travels with the WhatsApp message so the agent opens
    # the full context in the Command Center (one-way: WhatsApp replies are
    # not synced back into the app; staff respond via the case).
    text = f"?text=ASKODOX%20support%20case%20%23{case_id}" if whatsapp and case_id else ""
    return {
        "chat": True,
        "whatsapp_url": f"https://wa.me/{whatsapp}{text}" if whatsapp else None,
        "call_uri": f"tel:{phone}" if phone else None,
    }


def _cut_text(value: Any, size: int) -> str:
    return str(value or "")[:size]


def _small_json(value: dict[str, Any], size: int) -> dict[str, Any]:
    """The person's need as sent, unless it is far bigger than any real one: then its short values only."""
    import json

    if len(json.dumps(value, default=str)) <= size:
        return value
    short = {_cut_text(k, 60): _cut_text(v, 200) for k, v in list(value.items())[:40]}
    return {**short, "cut": True}


def _support_guard(request: Request) -> None:
    """Each ticket is an e-mail and a notification to our team (full audit 2026-12-28): a script must not bury the real
    ones. A person who really writes stays far below."""
    from app.services import paid_guard, rate_limit

    user = paid_guard.person(request)
    if user:
        rate_limit.check_key(user, "support_escalate", limit=6, window_seconds=600)
        rate_limit.check_key(user, "support_escalate_day", limit=30, window_seconds=86_400)
        return
    rate_limit.check(request, "support_escalate", limit=6, window_seconds=600)
    rate_limit.check(request, "support_escalate_day", limit=30, window_seconds=86_400)
    rate_limit.check_key("*", "support_escalate_all", limit=60, window_seconds=3600)


@router.post("/support/escalate")
def escalate_to_support(payload: SupportEscalationRequest, request: Request) -> dict[str, Any]:
    container: Any = request.app.state.container
    if not _feature_enabled(container, "support.escalation"):
        raise HTTPException(status_code=503, detail="SUPPORT_ESCALATION_DISABLED")
    _support_guard(request)
    cut = _cut_text
    payload.category = cut(payload.category, 80)
    context = {
        "conversation": [{"role": cut(turn.role, 20), "text": cut(turn.text, 2000)} for turn in payload.conversation[-30:]],
        "requirement": _small_json(payload.requirement, 20_000),
        "deal_id": cut(payload.deal_id, 80) or None,
        "counterpart": cut(payload.counterpart, 80) or None,
        "actions_tried": [cut(a, 200) for a in payload.actions_tried[-20:]],
        "status": cut(payload.status, 80),
        "active_role": cut(payload.active_role, 80),
        "locale": cut(payload.locale, 20),
        # The in-app AI answered first; the ticket records that it tried.
        "ai_attempted": any(turn.role != "user" for turn in payload.conversation),
    }
    from app.services import support_handoff

    context["handoff"] = support_handoff.build(issue=payload.issue, category=payload.category, context=context)
    case = _support_repository(container).create(
        _optional_app_user(request), payload.issue, payload.category, payload.critical, context
    )
    if case.get("id") and _feature_enabled(container, "notifications.admin"):
        # One Command Center notification per case (event_key is unique), so a
        # retried escalation never double-notifies staff.
        try:
            from app.api.routes.command_center import command_center

            command_center(container).notify_once(
                f"escalation:{case['id']}",
                "escalation_critical" if payload.critical else "escalation",
                f"{payload.category or 'Support'}: {payload.issue[:80]}",
                str(case["id"]),
            )
        except Exception:
            pass
    # Owner 2026-11-15 (pani D): every team ticket also reaches the owner by email + phone notification.
    from app.services import support_alerts

    support_alerts.notify_ticket(container, case, category=payload.category, issue=payload.issue,
                                 critical=payload.critical)
    return {"case_id": case.get("id"), "status": case.get("status"), "channels": support_channels(case.get("id")),
            "summary": context["handoff"]["summary"]}


@router.get("/support/cases")
def my_support_cases(request: Request) -> dict[str, Any]:
    """The signed-in customer's own tickets (token-proven, never by id guess)."""
    container: Any = request.app.state.container
    user = _optional_app_user(request)
    if not user or user == "guest":
        raise HTTPException(status_code=401, detail="Sign in to see your support requests")
    return {"items": [{"case_id": c["id"], "issue": c["issue"][:160], "status": c["status"],
                       "category": c["category"], "updated_at": c["updated_at"]}
                      for c in _support_repository(container).list_for_user(user)]}


def _own_case(request: Request, case_id: int) -> tuple[str, dict[str, Any]]:
    container: Any = request.app.state.container
    user = _optional_app_user(request)
    case = _support_repository(container).get(case_id)
    # "guest" is shared by every signed-out caller: never an owner proof.
    if not user or user == "guest" or not case or str(case.get("requester_user_id") or "") != user:
        raise HTTPException(status_code=404, detail="Support case not found")
    return user, case


@router.get("/support/cases/{case_id}")
def support_case_status(case_id: int, request: Request) -> dict[str, Any]:
    """Customer Care's reply comes back into the same ASKODOX conversation:
    the requester (token-proven) sees status, resolution and the public
    messages -- never internal notes or which staff member replied."""
    _, case = _own_case(request, case_id)
    return {
        "case_id": case["id"],
        "status": case.get("status"),
        "assigned": bool(case.get("assigned_to")),
        "resolution_note": case.get("resolution_note"),
        "updated_at": case.get("updated_at"),
        "messages": _support_repository(request.app.state.container).thread(case_id, public_only=True),
        "can_reply": case.get("status") != "CLOSED",
    }


class SupportReply(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    attachments: list[str] = Field(default_factory=list, max_length=5)


_ATTACHMENT_REF = __import__("re").compile(r"^[A-Za-z0-9_\-:.]{1,120}$")


@router.post("/support/cases/{case_id}/reply")
def reply_to_support_case(case_id: int, payload: SupportReply, request: Request) -> dict[str, Any]:
    """The customer answers staff in the app. A resolved ticket reopens; a
    CLOSED one does not (start a new request)."""
    from app.services import rate_limit

    rate_limit.check(request, "support_reply", limit=30)
    container: Any = request.app.state.container
    user, case = _own_case(request, case_id)
    if case.get("status") == "CLOSED":
        raise HTTPException(status_code=409, detail="This request is closed. Please start a new one.")
    refs = [a for a in payload.attachments if _ATTACHMENT_REF.match(a)]  # references only, never raw content
    repo = _support_repository(container)
    repo.add_message(case_id, author_kind="customer", author="customer", body=payload.message, attachments=refs)
    if case.get("status") == "RESOLVED":
        repo.set_status(case_id, "OPEN", actor="customer", action="reopened")
    elif case.get("status") == "WAITING_FOR_USER":
        repo.set_status(case_id, "IN_PROGRESS", actor="customer")
    try:
        from app.api.routes.command_center import command_center

        count = len([m for m in repo.thread(case_id, public_only=True) if m.get("from") == "customer"])
        command_center(container).notify_once(f"support_reply:{case_id}:{count}", "support_reply",
                                              f"Customer replied on ticket #{case_id}", str(case_id))
    except Exception:
        pass
    return support_case_status(case_id, request)


support_admin_router = APIRouter(prefix="/admin/support", tags=["admin-support"])


@support_admin_router.get("/escalations")
def list_support_escalations(request: Request, key: str = "", limit: int = 50) -> dict[str, Any]:
    """Support/Admin Command Center feed (same ADMIN_SEED_KEY gate as
    /admin/products; 404 when the key is wrong so the path isn't advertised)."""
    container: Any = request.app.state.container
    import hmac as _hmac

    from app.services import owner_otp

    expected = str(getattr(container.settings, "admin_seed_key", "") or "").strip()
    # The bare key in a link is single-factor: when the owner turned on the phone code, use the Command Center.
    if not expected or owner_otp.required() or not _hmac.compare_digest(key, expected):
        raise HTTPException(status_code=404)
    return {"items": _support_repository(container).list_open(limit=limit)}


# ------------------------------------------------- question localization --
# Deal questions are written once (English) in the category schema; the
# conversation can be in any language the model supports. Translated once
# per (text, language) and cached; the app keeps its own fallback.
_LOCALIZED: dict[tuple[str, str], str] = {}
_LOCALIZED_MAX = 2000


class LocalizeRequest(BaseModel):
    text: str = Field(min_length=1, max_length=300)
    language: str = Field(min_length=2, max_length=35)


def _localizer(container: Any):
    custom = getattr(container, "question_localizer", None)
    if custom is not None:
        return custom
    ai = getattr(container, "universal_ai_assistant_service", None)
    client = getattr(ai, "client", None)
    if client is None:
        return None

    def call(prompt: str) -> dict[str, Any]:
        response = ai._generate_with_retry(client, prompt, None)
        return ai._parse_json(getattr(response, "text", "") or "")

    return call


@router.post("/assistant/localize")
def localize_question(payload: LocalizeRequest, request: Request) -> dict:
    """One short customer-facing question in the conversation language."""
    from app.services import paid_guard

    paid_guard.allow(request, "ask")
    language = payload.language.strip()
    text = " ".join(payload.text.split())
    if language.lower().split("-")[0] == "en":
        return {"text": text, "language": language, "localized": False}
    key = (text, language.lower())
    if key in _LOCALIZED:
        return {"text": _LOCALIZED[key], "language": language, "localized": True}
    call = _localizer(request.app.state.container)
    if call is None:
        raise HTTPException(status_code=503, detail="LOCALIZE_UNAVAILABLE")
    prompt = (
        "Translate this short question for a shopping assistant into the language with BCP-47 tag "
        f"'{language}'. Keep product words customers normally say in that language (English loanwords "
        "are fine when that is how people speak). Reply ONLY with JSON {\"text\": \"...\"}.\n"
        f"Question: {text}"
    )
    try:
        out = str((call(prompt) or {}).get("text") or "").strip()
    except Exception:
        out = ""
    if not out or len(out) > 400:
        raise HTTPException(status_code=503, detail="LOCALIZE_FAILED")
    if len(_LOCALIZED) >= _LOCALIZED_MAX:
        _LOCALIZED.clear()
    _LOCALIZED[key] = out
    return {"text": out, "language": language, "localized": True}
