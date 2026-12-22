# Design rules from the owner's 7 design videos (2026-12-22)

These come from the reels the owner sent: readable text, the first screen, icons, empty states, 60-30-10 colour,
button hierarchy and dark mode. Below is what each rule means for ASKODOX and what this change does about it.

1. **Readable text.**
   - Body text should be 14-16 and important text is never pale grey.
   - This change: every font size of 10 or 11 is now 12, except in drawings, posters, print and charts. Contrast is
     already checked: `muted` 6B5A47 on cream is about 6:1.
2. **The first screen.**
   - Show the benefit and one main button.
   - The chat-first Home already does this. No change here.
3. **Icons.**
   - One style (rounded), a filled icon means "active".
   - No change; future patches cannot add new icons anyway.
4. **Empty and first-time states.** Every empty or error page says why and gives ONE next step.
   - `AskodoxPosError` (used on almost every shop page) is now a picture, a one-line reason, a main "try again"
     button and a "go back" button.
   - A new shop sees the setup checklist (`AskodoxFlowChecklistCard`) during its first 14 days: each step with a
     ✓, a progress line, one gold "next" button, and కాదు to hide it for today.
   - `AskodoxStepEmpty` (step kit): picture + what is empty + WHY + one outlined next step. Used on customers, items
     (+ Add items), orders (+ shop link), kitchen, attendance and salary (+ Add staff), bills, cashbook, suppliers.
   - Not done yet: the smaller empty lines on other pages (one line each, no next step).
5. **60-30-10 colour.**
   - Gold is for actions only; this was already done in #1100.
6. **Button hierarchy.**
   - One gold main button per screen.
   - A button that deletes, removes or signs out is never gold. It uses `askodoxDangerStyle()`: red letters and a
     red line on white, on 11 confirm buttons.
   - The safe choice stays the obvious one.
7. **Dark mode.**
   - Not pure black: our dark background is 162122, and raised layers are lighter. No change.
