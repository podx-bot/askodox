# Chat status line ("what is happening now") + no companion figure in the chat

Owner 2026-12-10, note 5 of the Claude test notes ("అవును, ఐదూ చేయండి"): like Claude, the chat must show what it is
doing right now — "అర్థం చేసుకుంటున్నా…", "ఇంటర్నెట్‌లో చూస్తున్నా…", "ఫోటో చదువుతున్నా…", "షాపుల్లో వెతుకుతున్నా…" —
and the girl figure (companion) leaves the chat.

## 1. Problem today
- While waiting, the chat shows only a bare 18 px spinner (`_sending` without `_streamingReply`) or the companion
  figure with a generic mood line ("Finding real options…"). The person cannot tell whether ASKODOX is reading the
  photo, searching the web, writing, or searching shops — and a 5-10 s wait feels like a hang.
- The companion figure (`AskodoxCompanionBar` → `AskodoxHuman2d`) takes 60-88 px between results and conversation
  and draws the eye away from the answer. The owner wants it out of the chat.

## 2. What the person sees (the flow)
One thin line, left-aligned where the spinner is today, below the person's last message:
`[small spinner] <what is happening now>` — 14 px text, muted colour, never a bubble, never spoken.

The line changes ONLY when the app or server really starts a new step (never on a timer, never a fake percent):

| Real step (code) | te | en | hi |
|---|---|---|---|
| photo / screenshot being read (`_analyzingAttachments`, image) | ఫోటో చదువుతున్నా… | Reading your photo… | फ़ोटो पढ़ रहा हूँ… |
| video being read (attachment kind video) | వీడియో చూస్తున్నా… | Watching your video… | वीडियो देख रहा हूँ… |
| document being read (pdf / doc / sheet) | ఫైల్ చదువుతున్నా… | Reading your file… | फ़ाइल पढ़ रहा हूँ… |
| message sent, no word back yet (`_sending`, no stream text) | అర్థం చేసుకుంటున్నా… | Understanding… | समझ रहा हूँ… |
| server: live web lookup started (`_live_grounding`) — stage `web` | ఇంటర్నెట్‌లో చూస్తున్నా… | Checking the internet… | इंटरनेट पर देख रहा हूँ… |
| server: long advice / guide writer started (`_advise`) — stage `think` | ఆలోచిస్తున్నా… | Thinking it through… | सोच रहा हूँ… |
| server: explainer pictures being drawn (`_with_story_pictures` when it draws) — stage `draw` | బొమ్మలు గీస్తున్నా… | Drawing the pictures… | तस्वीरें बना रहा हूँ… |
| server: PPT / Excel / PDF being made (`_with_presentation_file`, `_with_sheet_file`, `_with_files` when they make one) — stage `file` | ఫైల్ తయారు చేస్తున్నా… | Making your file… | फ़ाइल बना रहा हूँ… |
| server: skill / reminder draft (`_with_skill` when it drafts) — stage `skill` | మీ కోసం తయారు చేస్తున్నా… | Making it for you… | आपके लिए बना रहा हूँ… |
| app: product / shop search (`_findUniversalMatches`, after the answer streamed) | షాపుల్లో, ఆన్‌లైన్ స్టోర్లలో వెతుకుతున్నా… | Searching shops and online stores… | दुकानों और ऑनलाइन स्टोर में ढूँढ रहा हूँ… |
| app: several needs in one message (`_searchSeveralNeeds`) | {n} వస్తువులు వెతుకుతున్నా… | Searching {n} things… | {n} चीज़ें ढूँढ रहा हूँ… |

- While answer words stream in, the line hides: the words themselves are the progress (as Claude does).
- When the answer finished but the shop search still runs, the line comes back under the answer with the search step.
- A step that stays more than 8 s adds " · ఇంకొంచెం సేపు" / " · a little longer" (still honest: the step is still
  running). No other timer text.
- When everything finishes the line disappears. Failures keep today's messages (no new error wording here).
- Store names are NOT shown in the line: the app does not know which stores the server will query before the answer
  comes back, and the line never says anything that is not true. (A later round may name them when the server sends
  them; not in this one.)
- Languages: the four languages the chat label table has (en, te, hi, or); every other screen language gets English,
  exactly like the other chat labels (`askodoxChatLabel`). Odia (`or`) lines are added too.

## 3. Companion leaves the chat
- One switch `askodoxCompanionInChatOn` in `lib/core/ui/ui_switches.dart` (default `true` so the many widget tests that
  rely on `askodoxCompanionStage` / `askodoxCompanionLine` keep running), set `false` in `askodoxApplyOwnerUi()`
  (production). Rule: one switch, never page edits (`askodox-one-command-ui`).
- Switch off:
  - `_companionStage(te)` draws the status line row instead of `AskodoxCompanionBar` (no figure). The companion's
    own short line when idle with results / guidance (`askodoxCompanionLine`, `_companionGuidance()`) is kept as text in
    the same row so nothing the person needed is lost (e.g. "pick one to continue").
  - Empty Home: `AskodoxCompanion(key: askodoxHomeOrb)` is not drawn; the status line shows there while busy.
  - The floating companion (`companion_hub.dart`) is out of scope (not in the chat).
  - Voice / mic: the composer mic (`askodoxComposerMic`) and talk mode are unchanged; tapping the companion is no longer
    needed to start voice. The "listening" state already shows in the composer / voice panel.
- The person's Profile setting `AskodoxCompanionSettings.enabled` stays as it is (it only matters while the switch is
  on).

## 4. Server: one new stream event
- `routes/in_app_assistant.py` stream: `on_text.stage = lambda name: pieces.put(("stage", name))`; the generator yields
  `{"type": "stage", "stage": "<web|think|draw|file|skill>"}`. Names are a fixed set (`STAGES` tuple); anything else is
  never sent.
- `UniversalAIAssistantService.decide`: `stage = getattr(on_text, "stage", None)`; call `stage("web")` right before
  `_live_grounding` runs (same place the `hold` line is sent), `stage("think")` right before `_advise`. Best effort:
  wrapped in try / except, never changes the answer.
- After `decide`, the route calls `stage(...)` only when that hook is really about to do work (each hook already has
  its early "nothing to do" return; the call goes after it).
- The non-stream `/assistant` route is unchanged (no `on_text`).
- Old apps ignore unknown event types (`switch (event['type'])` has no default branch) — checked in
  `lib/services/in_app_assistant_service.dart`. Every event also re-arms the 45 s idle timer, which helps long steps.

## 5. App
- `InAppAssistantService.decideStreaming(..., onStage: void Function(String)?)` passes `stage` events through.
- Home screen state: `String? _statusStep` (key of the step) + `DateTime? _statusSince`; set at each real step listed
  in section 2, cleared when the turn ends (`finally` of `_send`) and hidden while `_streamingReply` has answer text.
  A `hold` line (server "let me check…") still shows and is said as today; the status line sits under it.
- Widget `AskodoxChatStatusLine` (new, `lib/features/home/presentation/chat_status_line.dart`): spinner 12 px +
  text, key `askodoxChatStatus`, text key per step `askodoxChatStatus-<step>`; a 1 s ticker only to add the
  "a little longer" tail after 8 s (stops when the line is gone).
- Labels in `conversation_language.dart` `_labels` (en / te / hi / or): `status_understand`, `status_photo`,
  `status_video`, `status_file`, `status_web`, `status_think`, `status_draw`, `status_make_file`, `status_skill`,
  `status_shops`, `status_many` ({n}), `status_longer`.
- Accessibility: the line is a `Semantics(liveRegion: true)` so screen readers hear the step.

## 6. Cost / speed / phones
- No extra model call, no extra request: the stage events ride on the stream that is already open.
- Text only, one tiny spinner: cheap on small phones; the figure's painting work is removed in production.

## 7. Tests
- Backend: stream test that a web lookup yields one `stage` `web` event before `final`, and an unknown name is never
  sent; existing stream tests unchanged.
- Flutter: status line shows "understanding" after send, switches to `web` on a stage event, hides while words stream,
  shows `shops` during the match search, disappears at the end; with `askodoxCompanionInChatOn = false` no
  `askodoxCompanionStage` / `askodoxHomeOrb` is drawn and the status line is there. Existing companion tests run with
  the switch on (default).
- Registry entry `chat_status_line` (keys `askodoxChatStatus`, symbol `askodoxCompanionInChatOn`).

## 8. Out of scope / later
- Naming the exact stores being searched (needs the server to send the list first).
- The floating companion outside the chat.
- Talk-mode overlay text (it has its own states).

## 9. Owner checks (yes / no)
- Ends with the person doing nothing: the line only informs; no new button.
- Ready for every kind of ask (photo, video, file, web, advice, shopping, reminders), not one example.
