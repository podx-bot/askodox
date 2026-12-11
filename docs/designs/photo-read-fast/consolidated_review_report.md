# Consolidated review: photo-read-fast (speed fix 9)

Two fresh reviewers (code/threading, product/operations). Both: **go with changes**.

| # | Sev | Finding | Decision |
|---|---|---|---|
| 1 | High | Gemini's no-thinking read could replace OpenAI's high-detail read on KYC / documents / screenshots | Taken (B) |
| 2 | Medium | Dropped OpenAI lane holds a thread + connection up to 20 s | Taken (C), 12 s |
| 3 | Medium | OpenAI rarely wins inside 4 s: effective order changes | Taken (A) stated; win-rate logging deferred |
| 4 | Low | Both finishing together could pick Gemini first | Taken (D) |
| 5 | Low | Pool created with no lanes; flaky wall-clock test margins | Taken (E) |
| 6 | Low | Gemini lane has no timeout | Deferred |
| 7 | Low | Best-effort ties go by arrival | Accepted |

Checked correct: generator close runs the pool shutdown on every exit; fast good OpenAI never starts Gemini;
lane exceptions caught; contextvars copied; analyze_with_prompt / video / PDF untouched.
