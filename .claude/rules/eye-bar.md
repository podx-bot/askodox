# Chat bar with the eye on every page (owner 2026-12-07)

- ONE switch: `askodoxEyeBarOn` in `lib/core/ui/ui_switches.dart` (on in `askodoxApplyOwnerUi`). Never add a bar, ask
  button or mic to a single page: the bar comes from `AskodoxAskLayer` in the app builder for every page.
- A page's own bottom buttons stay ABOVE the bar (the page is laid out above it). Never paint the bar over a page.
- The eye watches ONLY the ASKODOX app's own state (refused actions, the box in focus, the page opened) -- never
  screenshots, never other apps, never password / OTP / payment boxes, never private routes.
- Eye closed = nothing is said by itself. A new thing the eye should catch = report it through
  `AskodoxGuideNudges.instance.reportError(...)`, not new watcher code.
- Spoken lines are plain: say what went wrong and the next step, in the screen's language.
