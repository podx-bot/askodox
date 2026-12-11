# Voice starts sooner: consolidated review (2 fresh reviewers, 2026-12-11)

Both reviewers: "go with changes". Neither found a bug in the chunker; both confirmed no native / .aab change.

| # | Finding | Outcome |
|---|---------|---------|
| 1 | Later parts asked with no engine get the 8 s server wait; slow part = 503 then locked re-ask = double charge + up to 28 s silence | Taken: later parts ask `engine=elevenlabs` (20 s / 25 s) first; re-ask only when the first part was another engine |
| 2 | Re-ask waited for the dropped free ask | Taken: re-ask starts as soon as the first part's engine is known |
| 3 | `?? mine` could play a second voice | Taken: no audio rather than a second voice |
| 4 | All queued parts fire beside part 1 (concurrency limit / 429 on part 1) | Taken: only one later part beside the first; the rest wait as before |
| 5 | Parts streaming in after Stop still voiced | Taken: `_liveQueueParts` checks `_liveStopped`; `alive()` stops the re-ask |
| 6 | Backend retry on any RemoteProtocolError can double-charge a body cut off part way; retry got the full timeout again | Taken: retry only "without sending a response", in the time left; keep-alive 20 s, pool wait 2 s |
| 7 | Dart shared client: half-open socket after Wi-Fi/4G switch hangs until timeout | Taken: IOClient idle 8 s, connect 6 s; timeout swaps the pool for the next part |
| 8 | product_video makes a pooled client per call, never closed | Taken: `ElevenLabsTTS.close()` called there |
| 9 | `_liveFirstAudio` not reset when the answer is replaced; early-audio hit did not set it | Taken |
| 10 | Min 16 too short; second part 160 still slow | Taken: min 24, second part 120 |
| 11 | Retry WriteError / ReadError too | Not taken: a ReadError can come after the voice was made (double charge) |
| 12 | `_liveFetch` exact-language key misses the prefetched first part when the guessed language differs | Deferred (old behaviour; prefetch is not used on live turns) |
| 13 | Design doc stale | Fixed (FINAL section) |
| 14 | analysis_options.yaml excludes in the working tree | Not part of this change (reverted) |
