"""SUMS THE BRAIN WRITES AND CODE WORKS OUT (owner 2026-12-28: "we do not know who will ask what; the AI brain must answer"). The model
says how to work it out ("x*240*(1-5/100)"), never the result. Only figures, + - * / ( ) and the given names; anything else is no sum.
The phone has the same rules (lib/features/camera_live/live_sum.dart); both run test/fixtures/spoken_sums.json."""
from __future__ import annotations

import re
from typing import Dict, List, Mapping, Optional

MOST = 80
_TOKEN = re.compile(r"\s*(?:(\d+(?:\.\d+)?|\.\d+)|([a-z]+)|(.))")


class _No(Exception):
    pass


def _tokens(text: str) -> List[str]:
    text = str(text or "").strip().lower().replace("×", "*").replace("÷", "/").replace("−", "-")
    if not text or len(text) > MOST:
        raise _No
    out = [next(g for g in m.groups() if g is not None) for m in _TOKEN.finditer(text)]
    if any(not (t[0].isdigit() or t[0] == "." or t.isalpha() or t in "+-*/()") for t in out):
        raise _No
    return out


def _work(tokens: List[str], names: Mapping[str, float]) -> float:
    at = 0

    def peek() -> str:
        return tokens[at] if at < len(tokens) else ""

    def take() -> str:
        nonlocal at
        at += 1
        return tokens[at - 1] if at <= len(tokens) else ""

    def one(deep: int) -> float:
        t = take()
        if deep > 12:
            raise _No
        if t == "-":
            return -one(deep + 1)
        if t == "(":
            v = plus(deep + 1)
            if take() != ")":
                raise _No
            return v
        if t and (t[0].isdigit() or t[0] == "."):
            return float(t)
        if t.isalpha() and t in names:
            return float(names[t])
        raise _No

    def times(deep: int) -> float:
        v = one(deep)
        while peek() in ("*", "/"):
            op, b = take(), one(deep)
            if op == "/" and b == 0:
                raise _No
            v = v * b if op == "*" else v / b
        return v

    def plus(deep: int) -> float:
        v = times(deep)
        while peek() in ("+", "-"):
            v = v + times(deep) if take() == "+" else v - times(deep)
        return v

    v = plus(0)
    if at != len(tokens) or abs(v) > 1e9:
        raise _No
    return v


def worked(text: str, names: Optional[Mapping[str, float]] = None) -> Optional[float]:
    """The result, to the hundredth; None = this is no sum."""
    try:
        v = _work(_tokens(text), names or {})
    except _No:
        return None
    return round(v + (1e-9 if v >= 0 else -1e-9), 2) + 0.0


def holds(text: str, names: Mapping[str, float]) -> Optional[bool]:
    """"x > 2", "x>=5 and x<=10", "5<x<10" -> is it so? None = no comparison."""
    out = True
    for part in re.split(r"\s+and\s+|&&", str(text or "").strip().lower()):
        bits = re.split(r"(>=|<=|>|<)", part)
        if len(bits) not in (3, 5):
            return None
        values = [worked(b, names) for b in bits[::2]]
        if any(v is None for v in values):
            return None
        for op, a, b in zip(bits[1::2], values, values[1:]):
            out = out and {">": a > b, "<": a < b, ">=": a >= b, "<=": a <= b}[op]
    return out


def figures(text: str) -> List[float]:
    return [float(n) for n in re.findall(r"\d+(?:\.\d+)?|\.\d+", str(text or ""))]


def names_in(text: str) -> List[str]:
    return re.findall(r"[a-z]+", str(text or "").lower())


def shown(value: float) -> str:
    """444 -> "444", 327.6 -> "327.60"."""
    return f"{value:.0f}" if abs(value - round(value)) < 0.005 else f"{value:.2f}"


def fill(text: str) -> str:
    """"{=2.5*240}" in an answer becomes "600"; an answer with a sum that is none is no answer ('')."""
    bad: Dict[str, bool] = {}

    def put(m: "re.Match[str]") -> str:
        v = worked(m.group(1))
        if v is None:
            bad["x"] = True
            return ""
        return shown(v)

    out = re.sub(r"\{\s*=\s*([^{}]*)\}", put, str(text or ""))
    return "" if bad or "{" in out or "}" in out else out
