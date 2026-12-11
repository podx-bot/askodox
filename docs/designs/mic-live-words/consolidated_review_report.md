# Consolidated review: mic shows the words while you speak (speed fix 4)

Reviewer: 1 fresh general-purpose reviewer (read-only), 2026-12-11. Verdict: go with fixes.
Kotlin compile check by the reviewer: trailing lambda after named/default args, typed lambdas in `if` expressions and
`onError` property vs. listener method all fine (the property was renamed `onFail` anyway to remove doubt).

| # | Severity | Finding | Taken? | Where |
|---|----------|---------|--------|-------|
| 1 | High | Fallback mid-turn: the 200 ms tick read the recorder before it started; on a phone that returns null the turn went idle and the recorder kept the mic | Yes: `_micSwitching` pauses the ticks during the switch; a recorder started after the turn ended is cancelled; the test mock now returns null before start | home screen `_liveToRecording`, `_sampleVoice`; test `levelNullUntilStarted` |
| 2 | Medium | A cancelled live start fell through to the old recording with the phase idle | Yes: `_startLiveMic` returns live / old / cancelled; no recording when cancelled | `_startLiveMic`, `_startVoice` |
| 3 | Medium | Any recogniser error before the first word switched off live words for the whole app run (busy / client errors are common) | Yes: fall back at once only for no recogniser (-1), audio (3), permission (9), language not supported / not available (12, 13); others after 3 in a turn | `askodoxLiveMicErrorIsFinal` |
| 4 | Medium | Words lost between recogniser rounds when people pause to think | Partly: chat mic uses a 4 s pause before a phrase ends (voice conversation keeps 1.5 s); rounds still restart (reusing one recogniser is left for a phone test) | `silence` arg, `AskodoxWakeListener` |
| 5 | Medium | Stop threw away the phone's final words | Yes: `wakeFinish` calls `stopListening`; Stop waits at most 0.8 s for the final words, only when unfinished words are showing | `liveFinish`, `_settleLiveWords` |
| 6 | Medium | Late callbacks from an old recogniser reached the new session | Yes: every round has a generation number; older callbacks are ignored | `AskodoxWakeListener` |
| 7 | Low | Recogniser missing / given up was never reported | Yes: reported as error -1 -> old recording | `AskodoxWakeListener` |
| 8 | Low | Voice conversation sent a half sentence on a short pause; some phones hear te-IN as English | Partly: answers 0.9 s after a finished phrase and waits while the person goes on. Telugu-letters check not taken: English questions in the Telugu UI are a supported case | `_micLiveHeard` |
| 9 | Low | 2 min chat cap sends by itself; level events too frequent; `_voiceFinishing` reset too late | 2 min: same as the old recording's `untilStop` max (it also sent). Levels capped at ~10/s. `_voiceFinishing` reset before the live start | Kotlin, `_startVoice` |

Owner-phone check before release (cannot be done here): mixed Telugu-English and numbers accuracy, pause handling.
If words are worse than the server read, a Dart-only patch setting `askodoxLiveMicBroken = true` brings back the old
way for everyone.
