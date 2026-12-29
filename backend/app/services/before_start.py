"""What must happen before the server itself starts (full audit 2026-12-28): the database is set aside before a new version
can change a table, and a copy the owner asked for is put back. The work is in ``auto_backup.before_start``; this small file
is all that serve.py loads for it."""
from __future__ import annotations

import os
import subprocess
import sys
import threading


# Railway gives a new version 180 seconds to answer (railway.json healthcheckTimeout); the look at itself needs up to 75 of them
# (start_check.HOLD_S), loading the program about ten.
COPY_S, RESTORE_S = 45.0, 85.0


def start_after(folder: str, seconds: float = 0.0) -> None:
    """Called by serve.py: runs ``before_start`` in its own process (the parent stays small) and comes back when the server
    may start. After ``seconds`` it is stopped: it must never touch the database once the server is up."""
    seconds = seconds or (RESTORE_S if os.getenv("ASKODOX_RESTORE_COPY") else COPY_S)
    if not (os.getenv("RAILWAY_GIT_COMMIT_SHA") or os.getenv("ASKODOX_RESTORE_COPY")):
        return
    try:
        helper = subprocess.Popen([sys.executable, "-m", "app.services.auto_backup", "before-start"], cwd=folder,
                                  stdout=subprocess.PIPE, text=True)
    except OSError:
        return
    ready = threading.Event()

    def listen() -> None:
        for line in helper.stdout or ():
            if line.strip() == "ready":
                ready.set()
            else:
                print(line.rstrip(), flush=True)
        helper.wait()
        ready.set()

    threading.Thread(target=listen, name="before-start", daemon=True).start()
    if not ready.wait(seconds):
        helper.kill()
        print("ASKODOX DB before start took too long: stopped, the server starts without it", flush=True)
