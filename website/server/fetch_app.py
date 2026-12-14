"""Put the newest ASKODOX web app (the iPhone version) under /srv/site/app.

Owner 2026-12-14: there is no App Store version yet, so iPhone users open ASKODOX from Safari at
askodox.com/app/ and add it to the Home Screen. CI (.github/workflows/web-app.yml) builds the Flutter
web app on every change to main and uploads ONE zip to the public GitHub release ``web-app``. This
script downloads that zip when the website starts and then every few minutes (entrypoint.sh), and
swaps the folder in one rename, so a visitor never sees half a version. A failed download keeps the
version already on disk. Standard library only (the image has python3, nothing else).
"""

from __future__ import annotations

import argparse
import io
import json
import os
import shutil
import sys
import urllib.request
import zipfile

RELEASE_API = "https://api.github.com/repos/{repo}/releases/tags/{tag}"
MAX_ZIP_BYTES = 120_000_000


def _get(url: str, accept: str) -> bytes:
    request = urllib.request.Request(url, headers={"Accept": accept, "User-Agent": "askodox-website"})
    with urllib.request.urlopen(request, timeout=60) as response:  # noqa: S310 (fixed https URLs)
        data = response.read(MAX_ZIP_BYTES + 1)
    if len(data) > MAX_ZIP_BYTES:
        raise ValueError("web app zip too big")
    return data


def newest_asset(repo: str, tag: str, name: str) -> dict:
    release = json.loads(_get(RELEASE_API.format(repo=repo, tag=tag), "application/vnd.github+json"))
    for asset in release.get("assets", []):
        if asset.get("name") == name:
            return asset
    raise LookupError(f"{name} is not on release {tag}")


def safe_extract(data: bytes, target: str) -> None:
    """Unzip into ``target``; refuses any path that would land outside it."""
    root = os.path.realpath(target)
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for member in archive.infolist():
            path = os.path.realpath(os.path.join(root, member.filename))
            if path != root and not path.startswith(root + os.sep):
                raise ValueError(f"unsafe path in zip: {member.filename}")
        archive.extractall(root)
    if not os.path.isfile(os.path.join(root, "index.html")):
        raise ValueError("zip has no index.html")


def install(out: str, repo: str, tag: str, name: str) -> bool:
    """True when a new version was put in place."""
    asset = newest_asset(repo, tag, name)
    stamp = f"{asset.get('id')}:{asset.get('updated_at')}"
    stamp_file = os.path.join(out, ".askodox-version")
    try:
        with open(stamp_file, encoding="utf-8") as handle:
            if handle.read().strip() == stamp:
                return False
    except OSError:
        pass
    data = _get(asset["browser_download_url"], "application/octet-stream")
    fresh = out.rstrip("/") + ".new"
    old = out.rstrip("/") + ".old"
    shutil.rmtree(fresh, ignore_errors=True)
    os.makedirs(fresh)
    safe_extract(data, fresh)
    with open(os.path.join(fresh, ".askodox-version"), "w", encoding="utf-8") as handle:
        handle.write(stamp)
    shutil.rmtree(old, ignore_errors=True)
    if os.path.exists(out):
        os.rename(out, old)
    os.rename(fresh, out)
    shutil.rmtree(old, ignore_errors=True)
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="/srv/site/app")
    parser.add_argument("--repo", default=os.getenv("ASKODOX_WEB_APP_REPO", "podx-bot/askodox"))
    parser.add_argument("--tag", default=os.getenv("ASKODOX_WEB_APP_TAG", "web-app"))
    parser.add_argument("--asset", default="askodox-web-app.zip")
    args = parser.parse_args()
    if os.getenv("ASKODOX_WEB_APP", "on").lower() in ("off", "no", "0"):
        return 0
    try:
        changed = install(args.out, args.repo, args.tag, args.asset)
        print(f"web app: {'new version in place' if changed else 'already newest'}", flush=True)
    except Exception as error:  # the website keeps running with whatever version it has
        print(f"web app: not updated ({type(error).__name__}: {error})", file=sys.stderr, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
