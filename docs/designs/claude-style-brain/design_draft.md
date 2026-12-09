# Claude-style chat brain (owner 2026-12-09)

Status: DRAFT (Elephant). Goldfish review pending. Nothing built yet.

## 1. What the owner asked (his words, 2026-12-09 22:15-23:17)

- "Whatever Claude does in its own chat, ASKODOX must answer the same way: show anything, do anything."
- Old chatbot-style rules (made for the WhatsApp bot era, then one per complaint) must go.
- The ONLY custom parts are his income parts: affiliate links, AI Credits, the way links / cards are shown.
- The chat must also guide ASKODOX's own pages: how / when / why to use a feature and how to keep using it, then open it.
- It must help e-commerce (buyers find the right thing, sellers sell more) the honest way.
- Free = Haiku. Hard questions = Sonnet, PAID from AI Credits, offered so the person is convinced to recharge.
- Credits must cover every per-use cost (Claude, Gemini, OpenAI, Brave, Serper, voice) plus fixed monthly costs
  (Railway, GitHub, office, shop rent, salary, net, phone, petrol, his own time) and leave profit.

Two live failures that started this: (a) a ₹26 recharge question got no plan answer; (b) screenshots of a website
get a generic 5-step list, not "this screen, this one step, what you will see next" like Claude.

## 2. Root causes found in the code

1. The answering model never sees the picture. `routes/attachments.py` turns it into text first
   (`universal_image_service._prompt` -> `visible_text`, max 3000 chars in the brain prompt). Button states, red /
   green messages and table layout are lost.
2. `universal_ai_assistant_service.py` = 2,650 lines with 20 `*_RULES` blocks stacked into the prompt
   (GUIDE_ANSWER_RULES forces "at most 5 steps"; others fight each other).
3. `OUTSIDE_SERVICES_AND_LEARNING_RULES` tells the model recharges are "not run by ASKODOX", and no plan data
   (`svc_plans`, empty in production) ever reaches the brain.
4. `deep_think.py` already offers "do it fully?" + re-answers on the strong model, but no AI Credits are spent
   (feature `reasoning` exists in `ai_credits.FEATURES`, unused there).

## 3. Design

### 3.1 One brain, Claude's own way
- ONE system prompt, short: who ASKODOX is, the person's side (Me / My Business), language = the person's, plus the
  owner's business rules (3.3) and safety (3.4). Everything else is Claude's own judgement.
- The 20 rule blocks are removed from the prompt. Kept only as data where code needs them (helplines, refusal list).
- Old brain stays behind one switch `ASKODOX_BRAIN=classic` (env + console setting) for instant rollback.

### 3.2 Real inputs
- Every chat image is kept 1 h with the existing `photo_video.save_photo` / `[[photo:token]]` path (today only for
  video asks). The brain loads the bytes (`load_photo`) and sends them AS IMAGES in the Claude call
  (`_analyze_claude_many` already builds image blocks). Server-only: no new app build.
- PDFs: same, as a document block. Videos: frames (existing `video_study_frames`).
- Tools given to Claude (it decides when): web search (`web_search_chain`), ASKODOX shops / items, affiliate catalog,
  recharge plans (`svc_plans` first, else web search with source + date), app pages (`chat_actions.CATALOG` +
  `app_facts`), make file / picture (existing builders). Word lists may only STOP a wrong action, never start one
  (`ai-decides-cards.md`).

### 3.3 Owner's business rules (the only custom text)
- Results order: ASKODOX shops first, then affiliate links, then other stores (current `result_orchestrator`).
- Link display: product page links, buy link through `/p/{id}/buy`; no "affiliate" word on cards.
- App guidance: when a page of ASKODOX solves the person's need, say why in one or two lines and offer to open it
  (tell / show / do, yes / no / stop).
- E-commerce: honest fit for the person; no fake urgency, stock counts or pressure (`askodox-sales-psychology`).
- Never show which AI / tool made an answer or its cost in the chat.

### 3.4 Safety kept (code, not prompt bulk)
- `crisis_support` help lines, illegal-buy refusal, OTP / PIN / payment always the person's own step, never store
  OTP / passwords / card numbers. Screens: stop at OTP / payment / signature and say the person does it.

### 3.5 Free and paid
- Haiku answers everything first, free, and fully useful (never a crippled answer).
- Hard question -> one line saying what the full answer adds FOR THIS question + one chip (existing `deep_think`).
- Yes + credits -> Sonnet answer, AI Credits `reasoning` charged = metered real cost of that answer x multiplier
  (hold before, settle after, release on no answer). History shows it; the chat never shows money.
- Yes + no credits -> soft card: what they get, first-recharge double, daily bonus; after recharge the SAME question
  is answered without asking again. "No" -> no offer again on that topic in this conversation.
- Play Store builds: credits can only be sold with Google Play Billing (not built). Until then the offer in Play
  builds says recharge on askodox.com; Play Billing = separate design.

### 3.6 Money model (console, no code per change)
- Per-use cost = `ai_usage_meter` metered calls of that answer (Claude + search + images + voice).
- Multiplier from: 18% GST, fee (Razorpay ~2.4% / Play 15%), fixed-cost share, target margin.
- NEW console box "monthly fixed costs" (lines: Railway, GitHub, office, rent, salary, net, phone, petrol, owner's own
  pay) -> fixed-cost share = fixed / last month's paid usage, capped so prices stay sane; report: revenue by source
  (credits, affiliate, shop features), % of fixed costs covered, paid users still needed.
- Separate margins for Me side and My Business side (owner to confirm numbers).

## 4. Rollout
1. Screenshot slice: images straight to the brain + one-step screen guidance. Owner phone test.
2. Recharge plans tool + remove the "recharges not run" block.
3. New short system prompt + tools; old brain behind the switch. 100-question chat-quality run (Haiku judge).
4. Paid deep answers on credits + soft recharge card.
5. Fixed-costs box + monthly report.
6. Play Billing (own design).

## 5. Open owner decisions
- Margins: Me side %, My Business side %.
- Is the owner's own pay inside the ₹20-30k monthly figure?
