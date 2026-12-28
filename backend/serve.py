"""Starts the ASKODOX server, and opens more of it by itself when the crowd comes (owner 2026-12-28: "do not raise it
now; keep it ready, so that when the people really come it opens by itself and nobody has to remember it").

- One process runs, as always. Nothing costs more until people come.
- Every process tells how hard it works (its share of one processor, how late it answers, how many of its hands are
  busy). When ALL of them were at their limit for half a minute, one more process of the same server is started beside
  them: same machine, same database, same address. No restart, nobody is cut off.
- When it has been calm for a quarter of an hour the extra one is closed, after it finished what it was doing.
- Never more than ASKODOX_PROCESSES_MAX (3), never more than the machine's processors and memory can carry.
  ASKODOX_PROCESSES_MAX=1 switches this off.
- Only the first process runs the background jobs (reminders, night reports, backups).
- What must be the same for all of them lives in `app/services/shared_memory.py`.

`python serve.py` = the one start command (railway.json). `uvicorn server:app` still works for one process.
"""
from __future__ import annotations

import asyncio
import os
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
from typing import Dict, List, Optional

LOOK_EVERY = 5.0
BUSY_FOR = 30.0  # this long at the limit = open one more
CALM_FOR = 900.0  # this long calm = close the extra one
CALM_BELOW = 0.4  # the work of all would fill the remaining ones only this far
CPU_FULL, LATE_FULL, HANDS_FULL = 0.75, 0.25, 0.8
ONE_NEEDS_BYTES = 700 * 1024 * 1024
FD_ENV = "ASKODOX_SOCKET_FD"


def _say(text: str) -> None:
    print(f"ASKODOX PROCESSES {text}", flush=True)


def strain(cpu: float, late_s: float, hands: float) -> float:
    """1.0 = this process cannot take more. `cpu` = share of one processor, `hands` = how full its threads and the lines of
    slow work are (app/api/hands.py)."""
    return max(cpu / CPU_FULL, late_s / LATE_FULL, hands / HANDS_FULL)


class Plan:
    """When to open and when to close. Pure: time and numbers come in, 'open' / 'close' / '' goes out."""

    def __init__(self, most: int) -> None:
        self.most = max(1, most)
        self.busy_since: Optional[float] = None
        self.calm_since: Optional[float] = None

    def next(self, now: float, strains: List[float], running: int) -> str:
        if not strains or len(strains) < running:  # one is still starting or silent: no decision on half a picture
            self.busy_since = self.calm_since = None
            return ""
        average = sum(strains) / len(strains)
        self.busy_since = (self.busy_since or now) if average >= 1.0 else None
        calm = running > 1 and sum(strains) / (running - 1) < CALM_BELOW
        self.calm_since = (self.calm_since or now) if calm else None
        if self.busy_since is not None and running < self.most and now - self.busy_since >= BUSY_FOR:
            self.busy_since = self.calm_since = None
            return "open"
        if self.calm_since is not None and now - self.calm_since >= CALM_FOR:
            self.busy_since = self.calm_since = None
            return "close"
        return ""


def _read(path: str) -> str:
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


def memory_left() -> Optional[int]:
    """Bytes this machine still has for us; None = not known (then only the processor count limits)."""
    limit, used = _read("/sys/fs/cgroup/memory.max"), _read("/sys/fs/cgroup/memory.current")
    if limit.isdigit() and used.isdigit():
        return int(limit) - int(used)
    for line in _read("/proc/meminfo").splitlines():
        if line.startswith("MemAvailable:"):
            return int(line.split()[1]) * 1024
    return None


def most_processes() -> int:
    try:
        wished = int(os.getenv("ASKODOX_PROCESSES_MAX", "") or 3)
    except ValueError:
        wished = 3
    try:
        processors = len(os.sched_getaffinity(0))
    except AttributeError:
        processors = os.cpu_count() or 1
    return max(1, min(wished, processors, 8))


# ------------------------------------------------------------------------------------- one process of the server --

async def _tell_load(server: object) -> None:
    """Every few seconds: how hard this process works, into the shared memory."""
    from app.api import hands as server_hands
    from app.services.shared_memory import shared

    cpu_before, wall_before = time.process_time(), time.monotonic()
    while True:
        late = 0.0
        for _ in range(10):  # how late does this process come back from a short nap?
            at = time.monotonic()
            await asyncio.sleep(LOOK_EVERY / 10)
            late = max(late, time.monotonic() - at - LOOK_EVERY / 10)
        cpu, wall = time.process_time(), time.monotonic()
        share = (cpu - cpu_before) / max(wall - wall_before, 0.001)
        cpu_before, wall_before = cpu, wall
        hands = server_hands.share()
        try:
            await asyncio.to_thread(shared().put, "load", str(os.getpid()), {  # a file: it can wait, the loop must not
                "strain": round(strain(share, late, hands), 3), "cpu": round(share, 3), "late_ms": round(late * 1000),
                "hands": round(hands, 3), "at": time.time()}, LOOK_EVERY * 4)
        except Exception:  # noqa: BLE001 - a missed report only means no decision this time
            pass


def make_server(app: object = "server:app"):  # -> uvicorn.Server
    import uvicorn

    class Server(uvicorn.Server):
        async def shutdown(self, sockets: Optional[List[socket.socket]] = None) -> None:
            # First of all: uvicorn waits for every open request BEFORE it tells the app that it ends, and an open shop page
            # is a request that waits for news (full audit 2026-12-28).
            from app.services.shop_changes import shop_changes

            shop_changes().end()
            await super().shutdown(sockets=sockets)

    return Server(uvicorn.Config(app, timeout_graceful_shutdown=15))  # type: ignore[arg-type]


def run_process(fd: int) -> int:
    server = make_server()
    sock = socket.socket(fileno=fd)

    async def main() -> None:
        teller = asyncio.create_task(_tell_load(server))
        try:
            await server.serve(sockets=[sock])
        finally:
            teller.cancel()

    server.config.setup_event_loop()
    asyncio.run(main())
    return 0 if server.started else 3


# ------------------------------------------------------------------------------------------------ the one on top --

class Top:
    def __init__(self, sock: socket.socket, folder: str) -> None:
        self.sock, self.folder = sock, folder
        self.children: Dict[int, Dict[str, object]] = {}
        self.plan = Plan(most_processes())
        self.stopping = False
        self.crashes: List[float] = []

    def start(self, role: str) -> None:
        fd = self.sock.fileno()
        env = {**os.environ, FD_ENV: str(fd), "ASKODOX_SHARED_DIR": self.folder, "ASKODOX_PROCESS_ROLE": role}
        child = subprocess.Popen([sys.executable, os.path.abspath(__file__)], env=env, pass_fds=(fd,),
                                 cwd=os.path.dirname(os.path.abspath(__file__)))
        self.children[child.pid] = {"child": child, "role": role, "at": time.monotonic(), "closing": False}
        _say(f"start role={role} pid={child.pid} running={len(self.children)} most={self.plan.most}")
        self._note()

    def _note(self) -> None:
        """How many run now, for the Command Center and the owner's alert (ops_alerts.py)."""
        try:
            from app.services.shared_memory import shared

            running = len([i for i in self.children.values() if not i["closing"]])
            shared().change("processes", "now", lambda old: {
                "running": running, "most": self.plan.most,
                "since": (old or {}).get("since") if (old or {}).get("running") == running else time.time()}, 30 * 86_400)
        except Exception:  # noqa: BLE001 - only a note
            pass

    def stop(self, *_: object) -> None:
        self.stopping = True
        for info in self.children.values():
            self._ask_to_close(info)

    @staticmethod
    def _ask_to_close(info: Dict[str, object]) -> None:
        info["closing"] = True
        try:
            info["child"].send_signal(signal.SIGTERM)  # type: ignore[attr-defined]
        except ProcessLookupError:
            pass

    def _loads(self) -> List[float]:
        from app.services.shared_memory import shared

        alive = {str(pid) for pid, i in self.children.items() if not i["closing"]}
        return [float(v["strain"]) for pid, v in shared().items("load") if pid in alive]

    def _gone(self) -> Optional[int]:
        """Children that ended. A number = the whole server must end with it."""
        for pid, info in list(self.children.items()):
            code = info["child"].poll()  # type: ignore[attr-defined]
            if code is None:
                continue
            del self.children[pid]
            if self.stopping or info["closing"]:
                _say(f"closed role={info['role']} pid={pid} code={code} running={len(self.children)}")
                continue
            now = time.monotonic()
            self.crashes = [t for t in self.crashes if now - t < 300] + [now]
            _say(f"ENDED BY ITSELF role={info['role']} pid={pid} code={code} crashes={len(self.crashes)}")
            if info["role"] == "first" and (now - float(info["at"]) < 60 or len(self.crashes) > 3):  # type: ignore[arg-type]
                return 1  # it never came up, or falls again and again: let the host decide (health check, old version)
            if info["role"] == "first":
                self.start("first")
        return None

    def run(self) -> int:
        for sig in (signal.SIGTERM, signal.SIGINT):
            signal.signal(sig, self.stop)
        self.start("first")
        looked = time.monotonic()
        while self.children:
            time.sleep(0.25)
            end = self._gone()
            if end is not None:
                self.stop()
                for info in self.children.values():
                    info["child"].wait(timeout=20)  # type: ignore[attr-defined]
                return end
            if self.stopping or time.monotonic() - looked < LOOK_EVERY:
                continue
            looked = time.monotonic()
            open_now = [i for i in self.children.values() if not i["closing"]]
            try:
                strains = self._loads()
            except Exception:  # noqa: BLE001 - no picture, no decision
                strains = []
            wish = self.plan.next(looked, strains, len(open_now))
            if wish == "open":
                left = memory_left()
                if left is not None and left < ONE_NEEDS_BYTES:
                    _say(f"busy but no memory for one more left_mb={left // 1048576}")
                    continue
                _say(f"busy strains={strains}: opening one more")
                self.start("more")
            elif wish == "close":
                extra = [i for i in open_now if i["role"] == "more"]
                if extra:
                    _say(f"calm strains={strains}: closing one")
                    self._ask_to_close(extra[-1])
                    self._note()
        return 0


def main() -> int:
    if os.getenv(FD_ENV):
        return run_process(int(os.environ[FD_ENV]))
    from app.services.before_start import start_after

    start_after(os.path.dirname(os.path.abspath(__file__)))  # a copy of the database before a new version changes it
    port = int(os.getenv("PORT") or 8000)
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("0.0.0.0", port))
    sock.listen(2048)
    sock.set_inheritable(True)
    folder = tempfile.mkdtemp(prefix="askodox-shared-", dir="/dev/shm" if os.access("/dev/shm", os.W_OK) else None)
    os.environ["ASKODOX_SHARED_DIR"] = folder
    os.environ.setdefault("ASKODOX_START_SECRET", secrets.token_hex(32))  # used only when no session secret is set
    try:
        return Top(sock, folder).run()
    finally:
        shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
