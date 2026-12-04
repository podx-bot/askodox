"""Skill Engine code tools (owner 2026-12-04, after Meta's Muse agent): when the ready blocks cannot do a job, the AI
writes ONE small Python function ``run(inputs)`` and it runs HERE, on the ASKODOX server, never on a phone (Google
Play forbids apps loading new code).

Two locks, both always on:
* ``check`` -- the code is read before it runs: only plain Python (numbers, text, lists, dicts, loops, ifs, small
  helper functions). No import, no class, no file, no network, no name or attribute that starts with "_", no
  eval / exec / open / getattr ..., no ``str.format`` (it can reach hidden attributes).
* ``run`` -- a separate Python process (``-I -S``, empty environment) with a small set of built-ins, a CPU limit,
  a memory limit, no file writing and a wall-clock timeout. It gets JSON in and gives JSON out (max 64 KB).

A code tool reads only what the skill hands it (the text a step read, the number it found); it never reaches the
database, another person's data or the internet by itself.
"""
from __future__ import annotations

import ast
import json
import os
import subprocess
import sys
from typing import Any, Dict, List

MAX_SOURCE = 6000
MAX_OUTPUT = 64_000
CPU_SECONDS = 3
WALL_SECONDS = 8
MEMORY_BYTES = 768 * 1024 * 1024

_ALLOWED_NODES = (
    ast.Module, ast.FunctionDef, ast.arguments, ast.arg, ast.Return, ast.Assign, ast.AugAssign, ast.For,
    ast.While, ast.If, ast.Break, ast.Continue, ast.Pass, ast.Expr, ast.Name, ast.Load, ast.Store, ast.Constant,
    ast.BinOp, ast.UnaryOp, ast.BoolOp, ast.Compare, ast.Call, ast.keyword, ast.Subscript, ast.Slice, ast.List,
    ast.Tuple, ast.Dict, ast.Set, ast.ListComp, ast.DictComp, ast.SetComp, ast.GeneratorExp, ast.comprehension,
    ast.IfExp, ast.JoinedStr, ast.FormattedValue, ast.Attribute, ast.Try, ast.ExceptHandler,
    ast.operator, ast.unaryop, ast.boolop, ast.cmpop, ast.expr_context,
)
# Plain built-ins the code may call (the run step gives it exactly these, nothing else).
SAFE_BUILTINS = ("len", "range", "min", "max", "sum", "abs", "round", "sorted", "enumerate", "zip", "int", "float",
                 "str", "bool", "list", "dict", "set", "tuple", "any", "all", "map", "filter", "reversed",
                 "isinstance", "ValueError", "Exception", "KeyError", "IndexError", "TypeError")
HELPERS = ("re_findall", "number", "numbers")
# Methods of text / lists / dicts the code may use. ``format`` / ``format_map`` stay out: "{0.__class__}" escapes.
SAFE_ATTRS = frozenset({
    "lower", "upper", "strip", "lstrip", "rstrip", "split", "splitlines", "join", "replace", "startswith",
    "endswith", "find", "count", "isdigit", "isalpha", "title", "items", "keys", "values", "get", "append",
    "extend", "pop", "sort", "index", "insert", "remove", "copy", "update", "setdefault", "casefold", "zfill",
})
_BANNED_NAMES = frozenset({"eval", "exec", "open", "compile", "input", "getattr", "setattr", "delattr", "globals",
                           "locals", "vars", "dir", "type", "object", "super", "breakpoint", "help", "memoryview",
                           "bytearray", "bytes", "classmethod", "staticmethod", "property", "print", "exit", "quit",
                           "id", "hash", "iter", "next", "callable", "issubclass", "frozenset"})


def check(source: str) -> List[str]:
    """What is wrong with this code tool ([] = it may run). Never raises."""
    text = str(source or "")
    if not text.strip():
        return ["empty"]
    if len(text) > MAX_SOURCE:
        return ["too_long"]
    try:
        tree = ast.parse(text, mode="exec")
    except SyntaxError:
        return ["syntax"]
    problems: List[str] = []
    defined = {n.name for n in tree.body if isinstance(n, ast.FunctionDef)}
    if "run" not in defined:
        problems.append("no_run_function")
    for node in tree.body:
        if not isinstance(node, (ast.FunctionDef, ast.Assign, ast.Expr)):
            problems.append(f"top_level:{type(node).__name__}")
        if isinstance(node, ast.Expr) and not (isinstance(node.value, ast.Constant) and isinstance(node.value.value, str)):
            problems.append("top_level_call")
    for node in ast.walk(tree):
        if not isinstance(node, _ALLOWED_NODES):
            problems.append(f"not_allowed:{type(node).__name__}")
            continue
        if isinstance(node, ast.FunctionDef) and (node.decorator_list or node.name.startswith("_")):
            problems.append("function")
        if isinstance(node, ast.Name):
            if node.id.startswith("_") or node.id in _BANNED_NAMES:
                problems.append(f"name:{node.id}")
        if isinstance(node, ast.arg) and node.arg.startswith("_"):
            problems.append("arg")
        if isinstance(node, ast.Attribute) and (node.attr.startswith("_") or node.attr not in SAFE_ATTRS):
            problems.append(f"attribute:{node.attr}")
        if isinstance(node, ast.ExceptHandler) and node.name and node.name.startswith("_"):
            problems.append("except")
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and "__" in node.value:
            problems.append("dunder_text")
    seen: List[str] = []
    for p in problems:
        if p not in seen:
            seen.append(p)
    return seen[:10]


# The child process: restricted built-ins + three helpers; JSON in on stdin, JSON out on stdout.
_RUNNER = r'''
import json, re, sys
data = json.loads(sys.stdin.read())
import builtins as b
safe = {n: getattr(b, n) for n in data["builtins"]}
def re_findall(pattern, text):
    return re.findall(str(pattern)[:200], str(text)[:200000])[:500]
def numbers(text):
    out = []
    for m in re.findall(r"-?\d[\d,]*(?:\.\d+)?", str(text)[:200000])[:500]:
        try:
            out.append(float(m.replace(",", "")))
        except ValueError:
            pass
    return out
def number(text):
    found = numbers(text)
    return found[0] if found else None
scope = {"__builtins__": safe, "re_findall": re_findall, "number": number, "numbers": numbers}
try:
    exec(compile(data["source"], "skill_tool", "exec"), scope)
    result = scope["run"](data["inputs"])
    out = json.dumps({"ok": True, "result": result}, ensure_ascii=False, default=str)
except Exception as error:
    out = json.dumps({"ok": False, "error": type(error).__name__ + ": " + str(error)[:200]})
sys.stdout.write(out[:%d])
''' % MAX_OUTPUT


def _limits() -> None:  # pragma: no cover - runs in the child before exec
    try:
        import resource

        resource.setrlimit(resource.RLIMIT_CPU, (CPU_SECONDS, CPU_SECONDS))
        resource.setrlimit(resource.RLIMIT_AS, (MEMORY_BYTES, MEMORY_BYTES))
        resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))
    except Exception:
        pass


def run(source: str, inputs: Any) -> Dict[str, Any]:
    """Run a checked code tool once. {ok, result} or {ok: False, error}. Never raises."""
    problems = check(source)
    if problems:
        return {"ok": False, "error": "refused: " + ", ".join(problems)}
    try:
        payload = json.dumps({"source": source, "inputs": inputs, "builtins": list(SAFE_BUILTINS)},
                             ensure_ascii=False, default=str)
    except Exception:
        return {"ok": False, "error": "inputs not JSON"}
    if len(payload) > 400_000:
        return {"ok": False, "error": "inputs too large"}
    try:
        done = subprocess.run(
            [sys.executable, "-I", "-S", "-c", _RUNNER], input=payload, capture_output=True, text=True,
            timeout=WALL_SECONDS, env={"PATH": os.environ.get("PATH", "/usr/bin:/bin")},
            preexec_fn=_limits if os.name == "posix" else None, cwd="/" if os.name == "posix" else None)
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "timeout"}
    except Exception as error:  # noqa: BLE001
        return {"ok": False, "error": f"could not start: {type(error).__name__}"}
    try:
        out = json.loads(done.stdout or "")
    except Exception:
        return {"ok": False, "error": "no result" if done.returncode == 0 else "stopped (limit)"}
    if not isinstance(out, dict):
        return {"ok": False, "error": "no result"}
    return {"ok": bool(out.get("ok")), **({"result": out.get("result")} if out.get("ok") else
                                          {"error": str(out.get("error") or "error")[:240]})}
