"""What the talking friend can DO when the person asks (owner 2026-12-17: "ask and it does it").

DATA: id -> what it is, for the model. The model decides by meaning in any language (rule ai-decides-actions); there is no
word list. Brownie's acts are video clips `pet-brownie-<id>-v1.mp4`: an act whose file is not on the server is not offered,
so a new act = one row here + its name in app_files + the file.
"""
from __future__ import annotations

import os
import re
from typing import Dict, Tuple

BROWNIE: Dict[str, str] = {
    "shake": "gives her paw to shake hands (shake hand, high five, namaste, hello with the paw)",
    "tail": "stands up and wags her tail (happy to see the person, wag your tail, stand up)",
    "joy": "jumps and plays with joy (play, jump, great news, run around)",
    "hungry": "shows she is hungry (are you hungry, do you want food)",
    "sleep": "lies down and sleeps (go to sleep, good night)",
    "tickle": "is tickled, rolls over and laughs (tickle, laugh, roll over)",
    "pat": "is stroked on the head and loves it (I stroke you, good girl, I love you)",
    "shy": "hides her face with her paw, shy (be shy, you are so beautiful, will you marry)",
    "angry": "sulks and turns her face away (be angry, I will not give you food, I am going without you)",
    "biscuit": "eats a biscuit", "milk": "drinks milk", "rice": "eats rice", "chicken": "eats chicken",
    "walk": "goes for a walk", "party": "is at a birthday party",
    "hospital": "gets a check-up at the vet", "vaccine": "gets her vaccine",
    "dance": "dances to a drum beat that ASKODOX plays (dance, put some music and dance)",
}
FOODS = ("biscuit", "milk", "rice", "chicken")
OWN_PET = "own_pet"  # not a clip: the page that makes such videos from the person's own pet's photos
MY_MUSIC = "my_music"  # not a clip of its own: the phone listens and she dances while the person makes the music
SING, SPEECH, DANCE = "sing", "speech", "dance"
LONGER = {SING: 260, SPEECH: 340}  # letters; every friend can do these two, Brownie also has a video for them

# Songs of our own, sung and kept ready (words ours, never a film song): id -> (when it fits, the words on screen). Another
# song = one row + `brownie-song-<id>-v1.mp3` in app_files; a row whose file is not there is never offered.
SONGS: Dict[str, Tuple[str, str]] = {
    "brownie": ("any song with no topic, a song about herself, food or friendship",
                "లాలా లాలా బ్రౌనీ నేను\nతోక ఊపుతూ పాడతాను\nబిస్కెట్ ఇస్తే ముద్దు పెడతా\nచికెన్ ఇస్తే గంతులేస్తా"),
    "birthday": ("a birthday song",
                 "ఈ రోజు నీదే సంబరం\nఇల్లంతా వెలుగుల అంబరం\nకేకు ముక్క నాకూ పెట్టు\nనా ముద్దు ఒకటి నువ్వు పట్టు"),
    "lullaby": ("a lullaby, a song to sleep",
                "చందమామ వచ్చింది చూడు\nచల్లగాలి వీచింది నేడు\nనీ పక్కనే నేనున్నాను\nహాయిగా నువ్వు నిద్రపోరా"),
}
BED, BEAT = "brownie-bed-v1.mp3", "brownie-beat-v1.mp3"  # our own drum tracks: under a new song / for the dance


def song_file(song: str) -> str:
    return f"brownie-song-{song}-v1.mp3"


def songs(folder: str, lang: str, character: str) -> Dict[str, str]:
    """The ready songs that fit this friend and language (they are sung in Telugu, as a girl called Brownie)."""
    if lang != "te" or character != "puppy":
        return {}
    return {name: when for name, (when, _) in SONGS.items() if os.path.isfile(os.path.join(folder, song_file(name)))}


_DO = re.compile(r"^\s*\[\s*do\s*:\s*([a-z_]{2,20})\s*\]\s*", re.IGNORECASE)
_SONG = re.compile(r"^\s*\[\s*song\s*:\s*([a-z_]{2,20})\s*\]\s*", re.IGNORECASE)


def has_clip(folder: str, name: str) -> bool:
    return any(os.path.isfile(os.path.join(folder, f"pet-brownie-{name}-{version}.mp4")) for version in ("v1", "v2"))


def ready(character: str, mode: str, folder: str, can: Tuple[str, ...] = ()) -> Dict[str, str]:
    """The acts this friend can do now. ``can`` = what this app can do beyond playing a clip."""
    acts: Dict[str, str] = {}
    if character == "puppy":
        acts = {name: what for name, what in BROWNIE.items() if has_clip(folder, name)}
        if DANCE in acts and not os.path.isfile(os.path.join(folder, BEAT)):
            acts.pop(DANCE)
        if MY_MUSIC in can and has_clip(folder, DANCE):
            acts[MY_MUSIC] = ("dances to the music the PERSON makes: the phone listens and she moves while they clap, drum, "
                              "sing or play (I will make the music, you dance to it)")
    acts[SING] = "sings (any ask for a song, a lullaby, a birthday song)"
    acts[SPEECH] = "gives a small speech (give a speech, speak on a topic, speak like a leader or teacher)"
    if mode != "kids":
        acts[OWN_PET] = ("opens the page that makes such videos from photos of the person's OWN pet or farm animal (only "
                         "when they ask for a video / photo of their own pet)")
    return acts


def rule(acts: Dict[str, str], sung: Dict[str, str] | None = None) -> str:
    if not acts:
        return ""
    rows = "; ".join(f"{name} = {what}" for name, what in acts.items())
    out = ("You can also really DO things on the screen: " + rows + ". When the person asks you to do one of these, or "
           "offers it, or doing it is plainly the best reply, begin with [do:id] (one id from this list) and then still "
           "say your short line as you do it. If they ask for something not in the list, say lovingly that you will "
           "learn it, with no [do:]. Ordinary talk has no [do:].\n")
    if SING in acts:
        out += ("For [do:sing] write ONLY the song: four short rhyming lines of your OWN, each on its own line, on the topic "
                "they asked, happy and easy to sing (not the 15 word limit). Never the words or tune of a real film, "
                "devotional or other known song: when they name one, sing your own new song on the same feeling.\n")
        if sung:
            out += ("Some songs are ready: " + "; ".join(f"{name} = {when}" for name, when in sung.items()) +
                    ". When one of them fits what they asked, write only [do:sing][song:id] and nothing more; any other "
                    "topic = your own four lines.\n")
    if SPEECH in acts:
        out += ("For [do:speech] write ONLY the speech: four or five short, lively sentences on the topic they asked, about 40 "
                "words (not the 15 word limit), as a funny, loving pet on a stage. Nothing about real leaders, parties or "
                "religion: turn that into food, play, love and naps.\n")
    return out


def split(text: str, acts: Dict[str, str]) -> Tuple[str, str]:
    """(act or '', the words). An id that is not offered is dropped."""
    raw = str(text or "")
    found = _DO.match(raw)
    if not found:
        return "", raw
    name = found.group(1).lower()
    return (name if name in acts else ""), raw[found.end():]


def ready_song(words: str, sung: Dict[str, str]) -> str:
    """The ready song the model picked ('' = it wrote its own)."""
    found = _SONG.match(str(words or ""))
    name = found.group(1).lower() if found else ""
    return name if name in sung else ""
