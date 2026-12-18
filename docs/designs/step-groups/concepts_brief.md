# Step groups on the home grid + hidden pages out + old inner pages gone (owner 2026-12-18)

## Owner's ask (Telugu, 2026-12-18 11:04 and 11:06, summarised)
- Audit the whole app: which pages lack what, which inner pages stay hidden and never reach users.
- Bring every hidden inner page out. Group pages by JOB: one default group per task, ordered step 1 -> last step.
  The default is only a start: users still move / regroup / hide like a phone home screen.
- Camera flow, workers, owners, every role: each its own step-by-step group. No page left hidden inside.
- Old inner pages (like those reached from the "నా బిజినెస్‌లు" switcher) removed; only the new pages stay.
- Everything simple, AI does the work; flows end in అవును / కాదు / ఆపు.

## Facts from the audit (/mnt/project-files/askodox-audit/routes.md)
- 357 routes, 325 open, 94 reached from home tiles, 143 open pages are neither a tile nor in the ☰ menu.
- Bugs: two tiles share id `s.kiosk` (hospital Entrance tab never shows); layout ids `s.orderalerts` and `s.agents`
  name no tile (Who accepts & alerts, My team never show).
- Switcher "+ కొత్త షాప్" opens the old `/me/business` page that embeds the old hub (`/biz/:id`) and its 4 group pages
  (`/biz/:id/orders|money|customers|settings`). The old POS dashboard `/pos/:id` and chooser `/pos` still exist.
- Old pages' extras the grid lacks: Collect by UPI, Bills (credit notes), Expiry & stock value, My team agents,
  Who accepts & alerts / welcome / who hears what (one page `/desk/:id/settings`), staff per-person month page
  (`/biz/:id/staff`), Shop advance, camera work / camera AI / camera jobs. The offline "bills waiting to send" card
  is also flushed by the bill pages themselves (fast_bill_desk.dart), so nothing is lost there.

## Earlier owner rule this replaces
2026-11-22: "don't group anything, everyone groups as they like" -> 2026-12-18 he asks for default step groups. The
person's own folders and hidden pages still win.
