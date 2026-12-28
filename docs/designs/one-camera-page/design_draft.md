# One camera page (owner 2026-12-25)

Owner, on the Camera agent showing seven buttons (trial, setup, shop cameras, eyes, work, AI, jobs): "I understand none of
it. Why so many options? Step 1: we put a camera, study what happens there and give a report; or he says not needed and goes
to step 2. Step 2: he says this camera must do this work; no, not like this, like this. He uses this phone, a connected phone
or a DVR. What happens is recorded, and the moments of the work he asked for come to him in a box of small squares. Simple."

## What a person sees
`/pos/:id/camera`, name "Camera / కెమెరా", the ONLY camera button of the shop side. The Camera agent opens it at once (no list
with one button). Top to bottom:

0. Only when the shop has a camera phone: one line "your cameras are watching" -> its page / today's counts.
1. **Step 1 "Put a camera, I look and tell you"** Start / Not needed. Start = the existing camera trial (own yes, 1-3 days,
   one report with what each camera can do). The card follows the trial: day x of y -> report ready -> done (one line).
   "Not needed" folds step 1 (kept on this phone) and leaves step 2.
2. **Step 2 "Tell me the work"** Said or typed on the bar below (the page has no box of its own), or one of up to 6 jobs of
   THIS kind of business. The answer is one card: "I will watch this. OK?" Yes / Change / No. Change = the near jobs and all.
   After Yes, a job of a fixed camera asks where: this phone / an old phone / CCTV-DVR, and the setup opens there with the job
   already given; a shelf, an animal count or a photo job opens its own page.
3. **Moments** a grid of small pictures with time and what happened; a tap plays it.

Staff (no right to camera setup) see their camera work and "take a photo", only what the owner ticked.

## Decisions
1. Engines are NOT rewritten. Trial, eyes, rack reading, photo work, camera AI and jobs keep their routes (pushes, chat
   answers and saved links use them); only their buttons go. `/my-shop/camera-eyes` and `/my-shop/camera-trial` (installed
   chat answers) now open this page.
2. Words -> job is the AI's choice (`POST .../camera-eyes/say`), from this shop's own list only. Nothing fits = said so, with
   near jobs; never the nearest one passed off as right. A question goes on to the page help. Words are not kept. No picture
   is sent. Recognising a person is never offered. 60 a shop a day.
3. The said job is put on the plan card, never switched on by itself: a job whose line / box is missing stays "?" until drawn
   (kit-camera-tasks 13.9). One new camera = it gets the job; many = only the camera the AI saw fit, else the owner taps one.
4. This phone already has a job: the new one takes its place after the plan card's yes, and the page says so before.
5. "Not like this": on the plan's change step the bar's words pick the job too.
6. Moments are read from this phone only (owner 2026-12-20: camera pictures stay on the phone). On a phone that is not the
   camera phone the page says where they are. Sending chosen moments to the owner's phone = an owner decision (section Next).
7. The old "camera setup" (videos sent for reading, 2026-11-30) has no button: step 1 does its job. Its route stays for a
   request already sent by staff.

8. (second change) Moments of HIS work: the camera remembers the job of the plan card (`AskodoxEyesCam.task`), the clip's
   one AI look also says whether that work is seen (`job` yes / no), and the grid opens on "the work you gave", with "every
   movement" beside it. Not looked at (AI look off, the day's limit, a hot phone) = only under every movement. No extra AI
   call. Cameras set up before this keep every movement until set up again.

## Next (owner decides)
- Moments on the owner's own phone away from the shop.

## 9. What happened in the video he records (owner 2026-12-25, after his first real try)
- FOUND: his minute at a chicken / mutton stall got "work going on (kitchen, repair, farm)". The own-phone recording page watched
  movement only; no picture reached an AI, and the leftover guess was a label.
- Stills are taken while recording (no video decoding on the phone, works as a patch), thinned so any length costs the same memory.
- Consent once per phone: pictures leave the phone, so it is asked; faces are blurred first, an unblurred picture is never sent.
- Boards stay readable to the AI (they say what the place is); numbers on them are never shown (`camera_clip_look._pair`).
- Money: only what is visible is said. A dim hand-over from across the road is "hands met at the money box", plus how to stand closer.
- No general guess any more: movement alone = "I only saw movement. What is this video?".
