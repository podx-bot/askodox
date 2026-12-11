# Consolidated review: home-redraw (speed fix 8)

One fresh Flutter reviewer (small, Dart-only, behaviour-neutral change). Verdict: **go**.

| # | Sev | Finding | Decision |
|---|---|---|---|
| 1 | Low | Notifiers not disposed; reveal timer not cancelled in dispose | Taken |
| 2 | Low | Reply slot switches widget type when a reveal starts/ends | Accepted: AskodoxRichReply is stateless |
| 3 | Info | Raw `_streamingReply` setter usable outside setState | Accepted: only used inside setState today |

No stale-UI path found.
