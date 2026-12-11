# App size (fix 7) -- consolidated review report, 2026-12-11

One fresh general-purpose reviewer, staged diff. Verdict: **go with fixes**, no blockers.

Checked fine: two weights under one FontLoader family pick the right weight; unregistered fallback names are
skipped and text re-lays out when a font arrives; `dart:io` import is web-safe (all calls behind `kIsWeb`); route
on the full `create_app()` serves `font/ttf`, 30-day cache, encoded `../` and unlisted names 404; both
.dockerignore files keep `backend/app/assets/app_files`; no other reference to the moved files in web/, website/,
tool/, .github/; mascot PNGs were RGB (no transparency lost).

| # | Finding | Severity | Action |
|---|---|---|---|
| 1 | Companion page re-downloaded on every Human HD open (Dart http ignores Cache-Control) | Medium | Taken: memory + disk copy, daily re-check, stale copy on failure |
| 2 | `.webp` paths cannot ride a Shorebird patch onto an old release | Medium (release) | Taken: ships in the next .aab; noted in PR; patch step already refuses asset diffs |
| 3 | Lab screen start() has no catchError | Low | Taken |
| 4 | html served on API origin with open CORS runs scripts in a browser | Low | Taken: `Content-Security-Policy: sandbox` + test |
| 5 | Entrance language grid writes Santali / Manipuri natively before any fetch; rare scripts may be missing on trimmed phones | Low | Taken: Ol Chiki + Meetei Mayek stay bundled (63 KB) |
| 6 | Start registers every kept family at once, outside `_inFlight` | Low | Taken: needed first via ensure(), others after the delay |
| 7 | Downloaded fonts checked only by magic bytes | Nit | Not taken: fixed allow-list over HTTPS from our own server; magic + size check stops error pages |
| 8 | docs/COMPANION_AVATARS.md stale path | Nit | Taken |
| 9 | asko.webp lowest quality | Nit | Taken: q95 (12 KB) |
