"""The answer comes in the language the person is speaking; there is no setting for it.

Owner 2027-01-01, on his phone: "frize konali" (Telugu: I want to buy a fridge) and "dep frezee" were answered in English. "In Claude the
language changes by itself; put it in that mode, then everybody can speak in the language they want."

Before, a word table or the language picked in the menu decided. Now an AI hears it: one very small call of its own (``Hearing``), before the
others, only for words code cannot be sure of (an Indian script, a clear table hit and a whole English sentence need none). It also says what
was meant ("dep frezee" = deep freezer), which the writer of the answer gets. The big answering call was asked first; that one has forty
thousand words to follow and forgot this one (real model: 20 of 32 right).

What was heard is remembered as the person's usual language (codes of their last turns, never their words), so words that show none
("dep frezee", "Samsung 253L", "ok") keep it, in a new chat too; a wish said in words ("always answer in Hindi") is kept until they say
otherwise. The phone's language is the last resort.
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
from contextlib import closing
from typing import Any, Iterable, Mapping

from app.services import romanized_language

KEEP_LETTERS = "keep_letters"  # told to the writer: a name or a number typed in a talk in Telugu letters does not change the letters
NAMES = {"en": "English", "te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali", "mr": "Marathi",
         "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu", "as": "Assamese", "mni": "Manipuri", "sat": "Santali"}
TURNS_KEPT = 12
AUTO = "auto"
WAIT = 2.5  # seconds an answer may wait to know its language
_SHARED = {"hi": ("mr",), "bn": ("as",)}  # one script, two languages
_BARE = {"ok", "okay", "k", "yes", "no", "hi", "hii", "hello", "hey", "thanks", "thank", "you", "hmm", "good", "super", "bye"}


def words_of(text: Any) -> list[str]:
    """Words of two letters and more, in any script (a Telugu or Hindi word is letters AND signs; no numbers)."""
    return [w for w in re.findall(r"[^\s.,!?;:()\[\]{}\"'`/\\|_+=*&#@₹-]{2,}", str(text or "").lower()) if not w[0].isdigit()]


def code(value: Any) -> str:
    """'te-IN' / 'Telugu' / 'TE' -> 'te'; anything else -> ''."""
    text = str(value or "").strip().lower()
    short = re.split(r"[-_]", text)[0]
    return short if short in NAMES else next((c for c, name in NAMES.items() if name.lower() == text), "")


# ---------------------------------------------------------------------------------------------------------- remembered
def _connect(db: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db, timeout=10)
    conn.execute("CREATE TABLE IF NOT EXISTS spoken_languages (user_id TEXT PRIMARY KEY, wish TEXT NOT NULL DEFAULT '', recent TEXT NOT NULL DEFAULT '', "
                 "updated_at TEXT DEFAULT CURRENT_TIMESTAMP)")
    return conn


def remembered(db: str, user: str) -> tuple[str, str, bool]:
    """(the language they asked for, the one they usually speak, is anything kept about them)."""
    if not user:
        return "", "", False
    try:
        with closing(_connect(db)) as conn:
            row = conn.execute("SELECT wish, recent FROM spoken_languages WHERE user_id = ?", (user,)).fetchone()
    except sqlite3.Error:
        return "", "", False
    if row is None:
        return "", "", False
    recent = [c for c in str(row[1]).split() if c in NAMES]
    return code(row[0]), most(recent), True


def usual_of(request: Any) -> str:
    """For the mic: what the signed-in caller asked for or usually speaks; '' for a guest. Never raises."""
    try:
        from app.services.session_tokens import verify_token

        settings, header = request.app.state.container.settings, str(request.headers.get("authorization") or "")
        user = str(verify_token(header[7:].strip(), settings.session_token_secret) or "") if header.lower().startswith("bearer ") else ""
        wish, usual, _ = remembered(str(settings.database_path), user)
        return wish or usual
    except Exception:  # noqa: BLE001
        return ""


def most(codes: list[str]) -> str:
    """The one spoken most; of two alike, the later one."""
    return max(reversed(codes), key=codes.count) if codes else ""


def learn(db: str, user: str, spoken: str, words: str, wish: Any = None) -> None:
    """What these words showed, as the AI heard it ('' = nothing). One word says nothing about a person either."""
    wish = AUTO if str(wish or "").strip().lower() == AUTO else code(wish)
    spoken = code(spoken) if len(words_of(words)) >= 2 else ""
    if not user or not (spoken or wish):
        return
    try:
        with closing(_connect(db)) as conn:
            row = conn.execute("SELECT wish, recent FROM spoken_languages WHERE user_id = ?", (user,)).fetchone() or ("", "")
            recent = [*str(row[1]).split(), *([spoken] if spoken else [])][-TURNS_KEPT:]
            kept = "" if wish == AUTO else wish or row[0]
            conn.execute("INSERT INTO spoken_languages(user_id, wish, recent) VALUES(?,?,?) ON CONFLICT(user_id) DO UPDATE SET wish = excluded.wish, "
                         "recent = excluded.recent, updated_at = CURRENT_TIMESTAMP", (user, kept, " ".join(recent)))
            conn.commit()
    except sqlite3.Error:
        pass


# -------------------------------------------------------------------------------------------------------- what code knows
def shown(text: str) -> str:
    """The language these words show by themselves, as far as a table knows; '' for 'ok', a number, a product name."""
    found = romanized_language.detect(text)
    if found:
        return found
    words = re.findall(r"[a-z]+", str(text or "").lower())
    return "en" if len(words) >= 5 and sum(w in romanized_language.ENGLISH for w in words) * 2 >= len(words) else ""


def settled(text: str, known: str = "") -> str:
    """Only what needs no AI: an Indian script, a clear table hit, a whole English sentence. '' = somebody has to listen."""
    script = romanized_language.script_language(text)
    if script:
        return known if known in _SHARED.get(script, ()) else script if script not in _SHARED or known == script else ""
    points = sorted(romanized_language.scores(text).values(), reverse=True)
    if points and points[0] >= 5 and (len(points) == 1 or points[0] >= points[1] + 2):
        return romanized_language.romanized_language(text) or ""
    return "en" if not points and shown(text) == "en" else ""


def of_talk(history: Iterable[Mapping[str, Any]]) -> str:
    """What the person spoke last in this talk."""
    return next((found for turn in reversed(list(history or [])) if str(turn.get("role") or "") == "user" and (found := shown(str(turn.get("text") or "")))), "")


def wrote_native(history: Iterable[Mapping[str, Any]]) -> bool:
    """Their last words before these were in an Indian script: a product name typed now does not change the letters they read."""
    said = [str(t.get("text") or "") for t in history or [] if str(t.get("role") or "") == "user" and words_of(t.get("text"))]
    return bool(said) and romanized_language.script_language(said[-1]) is not None


def keep(db: str, user: str, history: Iterable[Mapping[str, Any]], phone: str, earlier: Any = None) -> tuple[str, str, bool]:
    """(their wish, the language to keep when the words show none, do we know it from THEM): this talk, their usual one, what they asked
    ASKODOX before, the phone. ``earlier`` = gives lines they wrote before this was kept; asked only for somebody nothing is known about."""
    wish, usual, known = remembered(db, user)
    here = of_talk(history)
    if not (wish or here or usual or known) and user and callable(earlier):
        usual = most([found for line in reversed(list(earlier() or [])) if (found := romanized_language.detect(str(line)))])
    mine = wish or here or usual
    return wish, mine or code(phone), bool(mine)


# ------------------------------------------------------------------------------------------------------- who listens
_LISTEN = """In which language is this person in India speaking, and what do they want? People type Telugu, Hindi, Tamil and the others in English letters, misspelt
and cut short, mixed with English product words. Judge the words AROUND the product name; one small word or ending is enough. Every language is its own: never Telugu or
English by habit.

shows = the language the message itself shows: {codes}. en only when its own small words are English ("how much", "show me", "I need", "for my"). none when there is
nothing but a product, brand, model or place name (also misspelt, also with a size), a number, ok or yes: anybody could have typed that.
before = the code of the language of what they wrote before, "" when there is nothing.
means = what they want, in plain English, at most 12 words, spelling put right. Only the thing THEY named; a bare name stays a bare name.
wish = the code ONLY when they ask that all answers come in one language from now on; "auto" when they ask for answers in whatever they speak again; else "". Asking for
one text, one translation or one answer in a language is no wish.
{app}
"kurchi konali" -> {{"shows": "te", "before": "", "means": "wants to buy a chair", "wish": ""}}
"maa intiki gate" -> {{"shows": "te", "before": "", "means": "a gate for their house", "wish": ""}}
"ninna enni ammamu" -> {{"shows": "te", "before": "", "means": "how many they sold yesterday", "wish": ""}}
"motor kharab ho gaya" -> {{"shows": "hi", "before": "", "means": "their motor is broken", "wish": ""}}
"celing lite 12w" -> {{"shows": "none", "before": "", "means": "ceiling light 12 W", "wish": ""}}
"veedu rent ku venum" -> {{"shows": "ta", "before": "", "means": "wants a house on rent", "wish": ""}}
"mane badige beku" -> {{"shows": "kn", "before": "", "means": "wants a house on rent", "wish": ""}}
"oru veedu venam" -> {{"shows": "ml", "before": "", "means": "wants a house", "wish": ""}}
"ekta bari bhara nebo" -> {{"shows": "bn", "before": "", "means": "wants to rent a house", "wish": ""}}
"mala ghar pahije" -> {{"shows": "mr", "before": "", "means": "wants a house", "wish": ""}}
"how much petrol for 50 km" -> {{"shows": "en", "before": "", "means": "how much petrol 50 km needs", "wish": ""}}

{before}THE MESSAGE: {words}

Your whole reply is that one JSON for THE MESSAGE, no other word before or after it."""
# Only for words about a language, or right after we asked about one: an ordinary turn has the short prompt alone.
_APP = """app = ONLY when it is about the language of the app ITSELF, its buttons, menu, pages, screens, or the whole app: the code of the language they want it in (every language counts,
also Nepali ne, Konkani kok, Maithili mai), "auto" = the same as their phone, "ask" = they want to change the app's language and name none (never guess the one they speak). Else leave
it out: how ASKODOX should talk, tell, write or answer, and the voice that says payments, are never about the app itself. The language of the app is no wish.
pays = ONLY when they want the voice that says payments aloud (payment voice, payment sound, "Rs 100 received") in a language: that code; "ask" = they want that voice in another language and
name none. Else leave it out. It is no wish and not app. Only asking how it works, or turning it on or off, is no pays.
more = true only beside app or pays, when the same message ALSO asks for something else (show a fridge, how much is due).

"app motham english lo pettu" -> {"shows": "te", "before": "", "means": "wants the whole app in English", "wish": "", "app": "en"}
"app hindi lo pettu, malli naaku fridge chupinchu" -> {"shows": "te", "before": "", "means": "wants the app in Hindi, and to see fridges", "wish": "", "app": "hi", "more": true}
"app bhasha telugu loki ela marchali?" -> {"shows": "te", "before": "", "means": "how to put the app in Telugu", "wish": "", "app": "te"}
"payment vachinappudu hindi lo cheppali" -> {"shows": "te", "before": "", "means": "wants payments said in Hindi", "wish": "", "pays": "hi"}
"payment voice on chey" -> {"shows": "te", "before": "", "means": "wants the payment voice on", "wish": ""}
"app bhasha marchali" -> {"shows": "te", "before": "", "means": "wants to change the app's language", "wish": "", "app": "ask"}
"ippati nundi hindi lo matladu" -> {"shows": "te", "before": "", "means": "wants to be spoken to in Hindi from now on", "wish": "hi"}
"hindi lo cheppu" -> {"shows": "te", "before": "", "means": "wants this told in Hindi", "wish": ""}
"""
# "ratri 9 ki marchu" from somebody who speaks Telugu was heard as Tamil, and the answer came in Tamil letters (real model 2027-01-02).
_WHICH = """A message typed in English letters in India: {words}
Is it {a} or {b}? Say each small word and ending to yourself in both languages ("ki", "ni", "lo", "chey", "marchu" are Telugu; "ku", "la", "venum", "pannu" are Tamil; "ge",
"alli", "beku", "maadi" are Kannada; "nu", "venam", "cheyyu" are Malayalam; "ko", "mein", "karo", "hai" are Hindi). Reply with one word only: {a} or {b}."""


def _prompt(words: str, history: Iterable[Mapping[str, Any]], usual: str = "", asked: str = "") -> str:
    said = [" ".join(str(t.get("text") or "").split())[:160] for t in history or [] if str(t.get("role") or "") == "user"][-3:]
    before = f"They usually speak {NAMES[usual]}.\n" if usual in NAMES else ""
    before += "THEY WROTE BEFORE:\n" + "\n".join(f"- {t}" for t in said if t) + "\n" if any(said) else ""
    if asked:
        before += f"ASKODOX HAS JUST ASKED THEM: {json.dumps(asked, ensure_ascii=False)}\nWhen that is about the app's own language, their yes or the language they name now is app; when it is about the voice that says payments, it is pays.\n"
    return _LISTEN.format(app=_APP if asked or about_language(words) else "", before=before, words=json.dumps(" ".join(str(words or "").split())[:400], ensure_ascii=False), codes=" / ".join(c for c in NAMES if c not in ("mni", "sat")))


def _told(raw: Any) -> dict[str, str]:
    text = str(raw or "")
    found = re.search(r"\{.*\}", text, re.S)
    try:
        data = json.loads(found.group(0)) if found else {}
    except ValueError:
        data = {}
    if not found:  # it explained instead ("... is Hindi written in Roman script"): the language it names first
        at = {c: where for c, name in NAMES.items() if c != "en" and (where := text.find(name)) >= 0}
        data = {"shows": min(at, key=at.get)} if at else {}  # type: ignore[arg-type]
    wish = str(data.get("wish") or "").strip().lower()
    return {"shows": code(data.get("shows")), "before": code(data.get("before")), "means": " ".join(str(data.get("means") or "").split())[:200],
            "wish": AUTO if wish == AUTO else code(wish), **({**about, "more": "yes" if data.get("more") is True else ""} if (about := {
                key: said for key in ("app", "pays") if (said := str(data.get(key) or "").strip().lower())}) else {})}


class Hearing:
    """The small call. Never raises; no answer in time = the words showed nothing."""

    def __init__(self, ask: Any, words: str, history: Any, wished: str = "", usual: str = "", phone: str = "", asked: str = "") -> None:
        from app.services.ai_usage_meter import carry

        self.wished, self.heard = wished, {}  # type: str, dict[str, str]
        english = [w for w in words_of(words) if w in romanized_language.ENGLISH]
        table = romanized_language.scores(" ".join(w for w in words_of(words) if len(w) >= 5))  # "ki" is a word of five languages
        prompt = _prompt(words, history, usual, asked)
        points, mine = romanized_language.scores(words), usual or (phone if phone != "en" else "")

        def listen() -> None:
            try:
                heard = _told(ask(prompt))
                # "dep frezee" is no English speech: none of its words is one that English people build sentences with.
                if heard["shows"] == "en" and not english:
                    heard["shows"] = ""
                # "plumber ni pampandi" was heard as Tamil: a word only Telugu has is stronger than a guess nothing speaks for.
                elif heard["shows"] not in ("", "en") and heard["shows"] not in table and len(table) == 1:
                    heard["shows"] = next(iter(table))
                # Another Indian language than theirs, and no word of it is in the table: those two are weighed against each other.
                other = heard["shows"]
                if other not in ("", "en", mine) and mine in NAMES and mine != "en" and points.get(other, 0) < 2 and romanized_language.script_language(words) is None:
                    said = str(ask(_WHICH.format(words=json.dumps(words[:300], ensure_ascii=False), a=NAMES[mine], b=NAMES[other])) or "")
                    if NAMES[mine] in said and NAMES[other] not in said:
                        heard["shows"] = mine
                self.heard = heard
            except Exception:  # noqa: BLE001
                self.heard = {}

        self._thread = threading.Thread(target=carry(listen), name="hearing", daemon=True)
        self._thread.start()

    def result(self, wait: float = WAIT) -> dict[str, str]:
        self._thread.join(wait)
        return self.heard

    def language(self, wait: float = WAIT, known: bool = True) -> str:
        """What to answer in because of these words: a wish said now, else what they show ('' = keep). An older wish stays over what they
        show. Somebody we do not know: what they wrote before counts too."""
        heard = self.result(wait)
        wish = heard.get("wish") or ""
        if wish and wish != AUTO:
            return wish
        if self.wished and wish != AUTO:
            return ""
        return heard.get("shows") or ("" if known else heard.get("before") or "")


# Words about a language: then somebody has to LISTEN what is wanted with it. They start nothing else.
_LANGUAGE_WORDS = re.compile(
    r"(?i)\b(languages?|lang|bh?aa?sh?[aeiu]\w*|mozhi\w*|odiya|assamese|nepali|konkani)\b|భాష|భాషా|भाषा|மொழி|ಭಾಷೆ|ಭಾಷ|ഭാഷ|ভাষা|ભાષા|ਭਾਸ਼ਾ|ଭାଷା|زبان"
    r"|తెలుగు|హింద[ీి]|ఇంగ్ల[ీి]ష|ఆంగ్ల|తమిళ|కన్నడ|మలయాళ|మరాఠ|బెంగాల|ఉర్దూ|గుజరాత|ఒడియా|పంజాబ"
    r"|हिंदी|हिन्दी|तेलुगु|तेलुगू|अंग्रेज|अंग्रेज़|इंग्लिश|इंग्रजी|तमिल|कन्नड|मलयालम|मराठी|बंगाली|बांग्ला|उर्दू|गुजराती|पंजाबी"
    r"|தமிழ|தெலுங்க|ஹிந்தி|இந்தி|ஆங்கில|இங்கிலீ|கன்னட|மலையாள|ಕನ್ನಡ|ತೆಲುಗು|ಹಿಂದಿ|ಇಂಗ್ಲ|ತಮಿಳು|മലയാള|തെലുങ്ക|ഹിന്ദി|ഇംഗ്ലീ|തമിഴ"
    r"|বাংলা|হিন্দি|হিন্দী|ইংরেজি|ইংলিশ|ગુજરાતી|હિન્દી|અંગ્રેજી|ਪੰਜਾਬੀ|ਹਿੰਦੀ|ਅੰਗਰੇਜ਼ੀ|ଓଡ଼ିଆ|ହିନ୍ଦୀ|ଇଂରାଜୀ|اردو|ہندی|انگریزی")


def about_language(text: str) -> bool:
    return bool(_LANGUAGE_WORDS.search(str(text or ""))) or romanized_language.names_a_language(text)


def listener(service: Any, words: str, history: Any, *, wished: str = "", known: str = "", phone: str = "", asked: str = "") -> Hearing | None:
    """Starts to listen when code cannot be sure; None = nothing to hear, or nobody to ask. ``asked`` = our own question about a language, just before."""
    ask = getattr(service, "_call_claude", None)
    if ask is None or not getattr(service, "anthropic_api_key", ""):
        return None
    said = words_of(words)
    if not said or (not asked and all(w in _BARE for w in said)):
        return None
    if not asked and not about_language(words) and (wished or settled(words, known)):
        return None
    return Hearing(lambda prompt: ask(prompt, max_tokens=120, timeout=5.0), words, history, wished, known, code(phone), asked)


_ABOUT = re.compile(r"(?i)\b(english|telugu|hindi|tamil|kannada|malayalam|bengali|marathi|gujarati|punjabi|roman)\s+(akshar\w*|letters?|lipi|script)\b|\bin (english|roman) letters\b")


def without_talk_of_letters(reply: str, words: str) -> str:
    """"7 kg washing machine: the message is in English letters, so I answer in them" (real model): our own instruction is nothing for the
    person. Such a sentence goes, unless they spoke of it themselves or nothing else would be left."""
    if not _ABOUT.search(str(reply or "")) or _ABOUT.search(str(words or "")) or romanized_language.names_a_language(words):
        return reply
    lines = []
    for line in str(reply).split("\n"):
        parts = re.split(r"(?<=[.!?\u0964])\s+", line)
        lines.append(" ".join(p for p in parts if not _ABOUT.search(p)) if len(parts) > 1 or _ABOUT.search(line) else line)
    left = re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()
    return left if len(left) >= 20 else reply
