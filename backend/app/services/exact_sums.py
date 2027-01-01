"""Sums are worked out by code, never in the model's head (owner 2026-12-29: a photo of weights, "add them all, then add 123 rupees"
came back wrong or not at all: "even a calculator is not used").

``run`` = the ``calculate`` tool of every talk that may add something up; ``turn`` = the chat's own talk for a sum that belongs to
no shop book. The model only reads and writes down the numbers; the total, the count and the product are done here with Decimal. Rule: .claude/rules/exact-sums.md."""
from __future__ import annotations

import ast
import re
from decimal import ROUND_HALF_UP, Decimal, DivisionByZero, InvalidOperation, localcontext
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE

CAPABILITY = "exact_sums"  # put in by the route only: the routing AI may hand a sum over
FACTS = "Attachment facts:"
MAX_ROWS, MAX_LETTERS, MAX_NUMBERS = 40, 6000, 600
KEEP_FACTS = 4500  # letters of a photo's words kept in a talk
# A comma belongs to a number only the way money is written (1,23,456): "45,46" is two numbers, never 4546.
_ONE = r"(?:\d{1,3}(?:,\d{2,3})*,\d{3}(?!\d)|\d+)(?:\.\d+)?|\.\d+"
_NUMBER = re.compile(_ONE)

TOOL: dict[str, Any] = {
    "name": "calculate",
    "description": "The calculator. EVERY sum goes through it: adding a list, weight x rate, minus, percent, average. Never work a sum out yourself. "
                   "Write every number exactly as it stands in the photo or as they said it, none left out, none twice.",
    "input_schema": {"type": "object", "required": ["rows"], "properties": {"rows": {"type": "array", "items": {
        "type": "object", "required": ["name", "sum"], "properties": {
            "name": {"type": "string", "description": "a short name in English letters without spaces, like total_weight; a later row may use it"},
            "sum": {"type": "string", "description": "numbers, names of earlier rows and + - * / ( ) only: 45.5+46.2+44, then total_weight*123, then bill*5/100"}}}}}}}

RULES = """- SUMS: every total, product, difference or percent comes from `calculate`, never from your head, also a small one. A photo's numbers: write
  down EVERY row of it, a serial number (1, 2, 3 ...) is not a value, and keep different things apart (weights, how many birds / boards / bags, rupees), one row of
  the calculator each. "Add", "plus", "కలుపు", "kalupu", "యాడ్", "जोड़ो" = ALWAYS +, never x: it goes onto the total you just gave ("add 123 to it"). "guninchu", "గుణించు", "गुणा", "multiply" = ALWAYS x, also after an "add" ("kalipi 123 tho guninchu" = the total x 123). Else only a rate ("per kilo",
  "a kilo", "చొప్పున", "కిలోకి", "రేటు", "into") = x. Rupees to be added while there is only a weight and no rupees anywhere: ask in one short question whether it is the rate of a kilo. Answer with the total first, and for a list say how many numbers you added, so they can match it with their paper.
  A number the photo shows with "?" or that you cannot read: say which row, never guess it. A total written on the paper that differs from yours: say both.
"""

SYSTEM = """You do sums for a person in India, inside ASKODOX, with a calculator that is never wrong.

""" + RULES + """- Their words lean on what was said before ("add 123 too", "without the last one", "again"): use the earlier numbers of this talk and its photo.
- "It" / "దానికి" / "daniki" = the total you gave last: never ask which one.
- Only one thing truly missing (no numbers anywhere, a rate they must tell) = ask that one thing.
- If they say the total was wrong, read the photo's rows once more from the start and calculate again.
- Plain spoken words, no markdown, no tables. """ + SAY_LITTLE + """
- Their words ask for anything besides a sum (save the bill, remind me, send it, "I pay on Monday", a question about ASKODOX) = call `leave` at once, without
  words: another part of ASKODOX does it. Only when a NEW sum has to be worked out and it is not something to be
  saved, paid or remembered ("add 123 too and send it to him") = work it out, say the total, and nothing about the rest. Never say that something cannot be done, saved, sent or remembered.

EVERY WORD YOU SAY IS IN %(language)s"""

LEAVE = {"name": "leave", "description": "Their words are not about a sum, or they want something done with it (saved, remembered, sent).", "input_schema": {"type": "object", "properties": {
    "to_pay": {"type": "boolean", "description": "true = it is a bill or money THEY have to pay, to be saved or remembered"}}}}


class ToPay(Exception):
    """The words after a sum: keep it as something they have to pay (to_pay_talk.py)."""


class SumError(ValueError):
    """Said back to the model."""


def numbers(text: Any) -> set[float]:
    """Every number written in these words ("1,23,456.50" is one number)."""
    return {float(n.replace(",", "")) for n in _NUMBER.findall(str(text or "")) if n.strip(",.")}


def _plain(value: Decimal) -> str:
    text = format(value.quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP), "f")
    return (text.rstrip("0").rstrip(".") if "." in text else text) or "0"


def _work(node: ast.AST, known: dict[str, Decimal], used: list[Decimal]) -> Decimal:
    if isinstance(node, ast.Constant) and type(node.value) in (int, float):
        raise SumError("internal")  # numbers are named before parsing: a float never gets in
    if isinstance(node, ast.Name):
        if node.id not in known:
            raise SumError(f"{node.id} is not a row above.")
        if node.id.startswith("n__"):
            used.append(known[node.id])
        return known[node.id]
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.UAdd, ast.USub)):
        value = _work(node.operand, known, used)
        return -value if isinstance(node.op, ast.USub) else value
    raise SumError("Only numbers, names of earlier rows and + - * / ( ).")


def _value(tree: ast.AST, known: dict[str, Decimal], used: list[Decimal]) -> Decimal:
    """A long list leans to the left hundreds deep: walked with a stack of our own, not by calling ourselves."""
    todo: list[tuple[ast.AST, bool]] = [(tree, False)]
    values: list[Decimal] = []
    while todo:
        node, ready = todo.pop()
        if isinstance(node, ast.BinOp):
            if not isinstance(node.op, (ast.Add, ast.Sub, ast.Mult, ast.Div)):
                raise SumError("Only + - * /.")
            if not ready:
                todo += [(node, True), (node.right, False), (node.left, False)]
                continue
            right, left = values.pop(), values.pop()
            if isinstance(node.op, ast.Add):
                values.append(left + right)
            elif isinstance(node.op, ast.Sub):
                values.append(left - right)
            elif isinstance(node.op, ast.Mult):
                values.append(left * right)
            else:
                values.append(left / right)
        else:
            values.append(_work(node, known, used))
    return values[0]


def run(given: Any, seen: str = "") -> tuple[str, set[float]]:
    """The calculator's answer in words for the model, and the figures it may now say. ``seen`` = all it was told or shown."""
    rows = (given or {}).get("rows") if isinstance(given, dict) else None
    rows = [r for r in rows if isinstance(r, dict) and str(r.get("sum") or "").strip()] if isinstance(rows, list) else []
    if not rows:
        raise SumError("Give the rows, each with a name and a sum.")
    if len(rows) > MAX_ROWS:
        raise SumError(f"At most {MAX_ROWS} rows at once.")
    there = numbers(seen)
    names: dict[str, Decimal] = {}
    lines, figures = [], set()
    for at, row in enumerate(rows):
        name = re.sub(r"\W+", "_", str(row.get("name") or ""), flags=re.ASCII).strip("_").lower() or f"row_{at + 1}"
        if name[0].isdigit() or name.startswith("n__"):
            name = f"row_{name}"
        text = str(row["sum"]).replace("×", "*").replace("÷", "/").replace("−", "-").replace("–", "-").replace("₹", "")
        if len(text) > MAX_LETTERS:
            raise SumError(f"{name}: too long, split it into rows.")
        known = dict(names)

        def named(found: Any) -> str:
            key = f"n__{len(known)}"
            known[key] = Decimal(found.group(0).replace(",", ""))
            return key

        # A digit inside a row's own name (row_1) is no number.
        text = re.sub(rf"(?<![\w.])(?:{_ONE})(?![\w.])", named, text)
        if len(known) - len(names) > MAX_NUMBERS:
            raise SumError(f"{name}: too many numbers, split it into rows.")
        used: list[Decimal] = []
        try:
            with localcontext() as exact:
                exact.prec = 40
                tree = ast.parse(re.sub(r"[A-Za-z_]\w*", lambda m: m.group(0) if m.group(0).startswith("n__") else m.group(0).lower(), text).strip(), mode="eval").body
                value = _value(tree, known, used)
                shown = _plain(value)
        except (SyntaxError, RecursionError, MemoryError, ValueError) as error:
            raise SumError(f"{name}: {error if isinstance(error, SumError) else 'not a sum. Only numbers, names of earlier rows and + - * / ( ).'}") from None
        except (DivisionByZero, InvalidOperation):
            raise SumError(f"{name}: this cannot be divided or is too big.") from None
        names[name] = value
        two = value.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        whole = value.quantize(Decimal("1"), rounding=ROUND_HALF_UP)
        figures |= {abs(float(value)), abs(float(shown)), abs(float(two)), abs(float(whole))}
        list_ = len(used) > 2 and re.fullmatch(r"[\s+\w]+", text) is not None
        if list_:
            figures.add(float(len(used)))
        strange = [_plain(n) for n in used if there and float(n) not in there and n not in (100, 1000)]
        lines.append(f"{name} = {shown}" + (f" ({len(used)} numbers added)" if list_ else "")
                     + (f". NOT in their words or the photo as figures: {', '.join(strange[:12])}. Fine only if they said it in words; else read again and correct." if strange else ""))
    return "\n".join(lines), figures


def ends(given: Any, seen: str = "") -> list[float]:
    """The figures no later row uses (the answers), for code that compares them (answer_checker.py). A number nobody wrote = refused."""
    text, _ = run(given, seen)
    if ". NOT in their words" in text:
        raise SumError("a number that stands nowhere")
    rows = {name: float(rest.split(" ", 1)[0]) for name, rest in (line.split(" = ", 1) for line in text.splitlines())}
    used = {w.lower() for r in given["rows"] for w in re.findall(r"[A-Za-z_]\w*", str(r.get("sum") or ""))}
    return sorted(value for name, value in rows.items() if name not in used)


def with_facts(words: str, facts: str) -> str:
    """The person's words with what their photo shows (as the model reads them)."""
    facts = str(facts or "").strip()
    return f"{words}\n{FACTS} {facts[:KEEP_FACTS]}".strip() if facts else words


def cut(text: Any, short: int) -> str:
    """A turn of the talk: long words are cut, what a photo showed is not (the numbers to add stand there)."""
    words, mark, facts = str(text or "").partition(FACTS)
    return with_facts(words.strip()[:short], facts) if mark else words[:short]


def prompt_block(capabilities: Any) -> str:
    """Routing prompt: the AI hands a sum over instead of doing it."""
    if CAPABILITY not in tuple(capabilities or ()):
        return ""
    return ("- sums: true when the person wants numbers worked out: add up a list or the figures in a photo (weights, bills, counts, a notebook page, a "
            "calculator tape), multiply by a rate, add or take away an amount, a percent, an average, or changes / doubts such a sum you just gave ('add 123 "
            "rupees too', 'total wrong', 'మొత్తం కలుపు', 'టోటల్ ఎంత', 'calculate chey'). You are bad at sums, a calculator does it: then reply = \"\", "
            "chat_card \"\", make \"\", no numbers from you. Figures standing in 'Attachment facts' are already read: sums, never the page that counts things from a photo. Not this: advice where a sum is only a small part (which loan, is it worth it), a price or fact to "
            "look up, dates, a school lesson that asks HOW to do it, a bill to be made or saved, what the shop's own books hold; else false.\n")


def chosen(data: Any, capabilities: Any, facts: str = "") -> bool:
    if CAPABILITY not in tuple(capabilities or ()) or not isinstance(data, dict):
        return False
    # A page of figures in the photo is added up, not counted by the camera page ("count_photo", real model 2026-12-29); no sum = ``turn`` leaves it.
    if len(_NUMBER.findall(facts or "")) >= 4 and re.fullmatch(r"(?:count_photo|photo_count|count_from_photo|total_photo)", str(data.get("action") or "").strip().lower()):
        return True
    # Its own name for the same choice ("calculate_sum", field left out) came with a wrong total (real model 2026-12-29).
    return str(data.get("sums")).strip().lower() == "true" or bool(
        not data.get("chat_card") and not data.get("make") and re.match(r"(?:calc|calculate|compute|sum|add_up|multiply)(?:_|$)", str(data.get("action") or "").strip().lower()))


def _in_letters(reply: str, language: str, script: Any, ask: Callable[..., dict[str, Any]]) -> str:
    """The same words in the letters this person reads; as they are when that does not come out with the same figures."""
    try:
        data = ask(system=f"You write a line again in {language} The same meaning and every figure exactly as it stands. Only the line, nothing beside it.",
                   tools=[TOOL, LEAVE], messages=[{"role": "user", "content": reply}], force="")
    except Exception:  # noqa: BLE001 - the sum is right, only the letters are not
        return reply
    again = " ".join(str(b.get("text") or "") for b in (data.get("content") or []) if isinstance(b, dict) and b.get("type") == "text").strip()
    again = re.sub(r"[*_#`]+", "", again)
    good = bool(script.search(again)) and numbers(again) == numbers(reply)
    print(f"ASKODOX SUMS letters: ok={good}", flush=True)
    return again if good else reply


def turn(words: str, *, ask: Callable[..., dict[str, Any]], language: str, script: Any = None, facts: str = "", before: Optional[list[dict[str, Any]]] = None) -> Optional[str]:
    """One sum in the chat -> the words to say (``script`` = a pattern of the letters they must be in); None = not a sum, or no usable answer (the chat answers as before)."""
    talk = [{"role": "assistant" if t.get("role") == "assistant" else "user", "content": cut(t.get("text"), 1200)}
            for t in (before or [])[-10:] if str(t.get("text") or "").strip()]
    now = with_facts(str(words or "").strip()[:4000], facts)
    messages: list[dict[str, Any]] = []
    for t in [*talk, {"role": "user", "content": now}]:
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["content"]
        elif messages or t["role"] == "user":
            messages.append(dict(t))
    seen = "\n".join(m["content"] for m in messages)
    # What ASKODOX said before may be the wrong total they complain about: never a proof that a number is right.
    theirs = "\n".join(m["content"] for m in messages if m["role"] == "user")
    may: set[float] = numbers(theirs)
    done, note, force, sure = False, "", "", False
    for _round in range(5):
        data = ask(system=SYSTEM % {"language": language} + note, tools=[TOOL, LEAVE], messages=messages, force=force)
        force = ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        if not uses:
            reply = " ".join(re.sub(r"[*_#`]+", "", str(b.get("text") or "")).strip() for b in blocks if b.get("type") == "text").strip()
            odd = {n for n in numbers(reply) - may if n > 12}
            alien = bool(reply and script is not None and not script.search(reply) and re.search(r"[^\W\d_]", reply))
            if reply and not odd and not alien:
                # Words without a sum and without a question: it speaks for what is not its own ("I can't save bills", owner's phone 2026-12-29).
                if done or sure or "?" in reply:
                    return reply
                print("ASKODOX SUMS sent back: no sum in it", flush=True)
                sure, force = True, "any"
                note = "\n\nBEFORE YOU ANSWER THIS TIME: `calculate` if they want a sum, else `leave`."
                continue
            if alien and not odd:
                if done or sure:
                    # Words typed in English letters were answered in them four times over, so a right sum was thrown away and the chat
                    # answered without one (real model 2027-01-01): only the letters are asked for now, and the right sum is never lost.
                    return _in_letters(reply, language, script, ask)
                print("ASKODOX SUMS sent back: another language", flush=True)
                sure, force = True, "any"
                note = f"\n\nBEFORE YOU ANSWER THIS TIME: `calculate` if they want a sum, else `leave`. Then speak in {language}"
                continue
            print(f"ASKODOX SUMS sent back: {'a figure of its own' if odd else 'no words'} calculated={done}", flush=True)
            note = "\n\nBEFORE YOU ANSWER THIS TIME: say only figures the calculator gave you or they told you."
            force = "" if done else "calculate"
            continue
        if any(u.get("name") == "leave" and (u.get("input") or {}).get("to_pay") is True for u in uses):
            raise ToPay()
        if any(u.get("name") == "leave" for u in uses):
            return None
        answers = []
        for use in uses:
            try:
                told, figures = run(use.get("input"), seen)
                may |= figures
                done, failed = True, False
            except SumError as error:
                told, failed = str(error), True
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
    return None
