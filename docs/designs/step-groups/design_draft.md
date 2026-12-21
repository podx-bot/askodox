# Design draft: step groups, hidden pages out, old inner pages gone

Brief: `concepts_brief.md`. Audit data: `/mnt/project-files/askodox-audit/routes.md` (route table, hidden list).

## 1. Default step groups (shipped layouts)
`askodoxSellerShippedLayout()` and `askodoxBuyerShippedLayout()` become lists of FOLDERS (one per job), each folder's
pages in the order the job is done (step 1 first). Folder ids start with `step.` (never one of
`askodoxRetiredFolderIds`, so they are not unpacked). Names live in `askodoxLaunchFolderNames` (en, te).

Seller (shop side). A folder keeps only the pages this person / this shop has (`fitTo`): a folder left with one page
becomes that page, none = gone. So a staff member, a hotel, a clinic, a kirana each get only their own steps.

| id | Telugu name | steps (in order) |
|---|---|---|
| step.sell | అమ్మకం & బిల్లు | s.bill, s.counter, s.collect (new), s.history, s.bills (new), s.dues, s.day |
| step.orders | ఆర్డర్లు & డెలివరీ | s.orders, s.deskphone, s.qrcodes, s.orderalerts (fixed), s.tables, s.kitchen, s.print, s.rx, s.send |
| step.kit | బుకింగ్స్ & సర్వీసులు | s.bookings, s.seats, s.jobs, s.monthly, s.members, s.school, s.opkiosk (renamed), s.op, s.pharmacy, s.followups |
| step.items | ఐటమ్స్ & స్టాక్ | s.menu, s.additem, s.sort, s.prices (new), s.stock, s.expiry (new), s.purchases, s.purchaseorders (new), s.yield |
| step.camera | కెమెరా | s.camtrial (new), s.camstudy, s.shopcams, s.cameraeyes (new), s.camerawork (new), s.cameraai (new), s.camerajobs (new) |
| step.me | నా హాజరు & పనులు | s.checkin, s.attendance, s.tasks, s.mymonth |
| step.staff | సిబ్బంది (ఓనర్) | s.people, s.attsetup, s.kiosk, s.staffall (new), s.salary, s.split (new), s.team |
| step.customers | కస్టమర్లు & ప్రచారం | s.customers, s.crm, s.link, s.page, s.post, s.reels, s.returns (new), s.bargains (new) |
| step.owner | ఓనర్ లెక్కలు & రిపోర్ట్స్ | s.brief (new), s.noticed (new), s.meeting, s.sales, s.reports, s.cashbook, s.gst, s.qr, s.voice, s.agents (fixed), s.mentor, s.branches, s.agentstudy |
| step.settings | షాప్ సెట్టింగ్స్ | s.details, s.printer, s.selfshop, s.advance (new), s.plans (new), s.reportset |

Buyer (my side):
| id | Telugu name | steps |
|---|---|---|
| step.bmoney | నా డబ్బు | b.qr, b.apps, b.voice, b.language, b.bills, b.dues, b.duephoto, b.returns, b.vault |
| step.bbuy | కొనడం | b.directory, b.following, b.shopfeed, b.ordercode, b.cart, b.updates, b.groupbuy, b.posts, b.prescription |
| step.bbook | బుకింగ్స్ & సర్వీసులు | b.bookings, b.tickets, b.jobs, b.monthly, b.memberships, b.followups, b.health |
| step.bwork | పని | b.work, b.hire, b.deliveries |
| step.bcamera | కెమెరా | b.cameraai, b.creatorcam, b.buddy, b.reels |
| step.bhelp | సలహా & సహాయం | b.meeting, b.mentor, b.skills, b.solutions, b.story, b.rights, b.moneystudy, b.myhome, b.kitchen |

Money tab vs side page: both sections already fit the same shipped layout to their own pages, so each shows the
same groups with only its own pages (the Money tab keeps money pages; the side page the rest).

Inside an open step folder each page shows its step number (1, 2, 3 ...) in a small corner circle, and the folder
panel scrolls when it is taller than the screen (small phones).

## 2. Hidden pages out (new tiles in `_sellerSpecs`)
Each new tile: who / tool / perm like its page's current gate (server `TOOL_PERMISSIONS`), direct route in
`_sellerRoute`:
- s.collect `/pos/$id/collect` (tool collect|sale, perm collect|sell); s.bills `/pos/$id/invoices` (tool bills,
  perm return|cancel|reports); s.expiry `/pos/$id/stock-report` (tool stock, perm stock);
  s.prices `/pos/$id/prices` (tool price_change|items, perm products); s.purchaseorders `/pos/$id/purchase-orders`
  (tool suppliers, perm purchases); s.noticed `/pos/$id/automations` (owner); s.brief `/pos/$id/brief` (owner);
  s.agents `/pos/$id/agents` (tool agents, perm members|reports -- the agents page already limits by role);
  s.orderalerts `/desk/$id/settings` (owner); s.staffall `/biz/$id/staff` (tool staff, perm members);
  s.split `/biz/$id/staff/split` (tool desk|staff, perm members|sell); s.returns `/pos/$id/returns` (owner);
  s.bargains `/pos/$id/bargains` (owner); s.camtrial `/pos/$id/camera-trial` (owner);
  s.cameraeyes `/pos/$id/camera-eyes` (owner); s.camerawork `/pos/$id/camera-work` (tool camerawork, perm sell);
  s.cameraai `/pos/$id/camera-ai` (tool cameraai, perm sell); s.camerajobs `/pos/$id/camera-jobs` (`self`:
  everyone in the shop gets their camera jobs); s.advance `/pos/$id/advance` (tool advance, perm settings);
  s.plans `/pos/$id/plans` (owner).
- Bug fix: the hospital Entrance tab gets its own id `s.opkiosk` (was a second `s.kiosk`).
- New pages' Telugu and English names follow `askodoxShopPageName` when that file names the route.

## 3. Saved screens move to the groups once
Layout key goes `v1 -> v2`. On first load with no v2 save: take the v1 save (if any) and build
`stepped = shipped` + the person's OWN folders first (folders whose id is neither retired nor `step.`), hidden pages
kept hidden. `fitTo` puts each page once, so a page in the person's own folder stays there. Nothing the person hid
comes back; their own folder names stay. "Reset" = the step-group screen. Pure function
`AskodoxLaunchLayout.adoptSteps(shipped, retired)` with tests.

## 4. Old inner pages gone (router redirect; widgets stay for now so tests / registry symbols keep compiling)
- `/biz/<id>` (old hub), `/biz/<id>/orders|money|customers|settings` (old group pages), `/pos/<id>` (old POS
  dashboard), `/pos` (old chooser), `/me/business` WITHOUT `new=1` -> `/mode?shop=<id>` (or `/mode`). The side page
  reads `shop`, switches to the shop (seller) side and that shop.
- `askodoxBizRoute` key `hub` and the `_ => /biz/$id/<group>` fallback point to `/mode?shop=$id`.
- `/me/business?new=1` (add a shop) stays: it is the add-shop flow. When the shop is made it goes to `/mode?shop=`.
- Every feature only the old pages had now has a tile (section 2). The offline bill queue is still flushed by the
  bill pages (fast_bill_desk.dart).
- Removed-page list goes into the Telugu audit doc.

## 5. Yes / no / stop
Nothing here adds a question: the groups are ready-made; every page keeps its own yes / no / stop flow.

## 6. Tests
- money_home_pages: every shipped folder child names a real tile id; no duplicate tile ids; each new tile's route
  opens (askodoxRouteShownNow) and is a real GoRoute path.
- launcher_layout: adoptSteps keeps own folders + hidden, fitTo turns a 1-page step folder into a page.
- router: old paths redirect to /mode.
- approved_features.json: new entry `home_step_groups`.

## Not changed (why)
- Widget classes of old pages stay in code this round (many tests import them); they are unreachable. A later clean-up
  PR can delete them.

## Review round (two fresh reviewers, 2026-12-18) and what changed

- Money tab stays page by page; the step groups are on the side page only (`askodoxShippedLayout(seller, side)`).
- Migration needs no new keys: a saved layout carries `v`; a side layout saved as v1 takes the groups once
  (`adoptSteps`), the person's own folders first, hidden pages kept; any later save is v2 and never regrouped.
- `fitTo(available, shipped:)`: a page new to a saved screen joins its step group, in the job's order; a lone page of a
  group is regrouped with it.
- `s.agents` and `s.orderalerts` (dropped by the owner earlier) are not in the shipped screen.
- Hospital entrance tab: own id `s.opkiosk` (it shared `s.kiosk` with shop-phone attendance).
- Selling job on the business page: `s.collect`, `s.bills`, `s.dues`, `s.day` show on both the business page and Money.
- Guide arrangement: a page inside a `step.` group is taken out before it is brought first; the person's own folders
  are still left alone.
- "Now first" row also shows when the screen has groups (their pages are out of sight).
- Old inner pages (hub, `/biz/:id/<group>`, `/pos/:id` dashboard, `/pos` chooser, the old My business page) are removed
  in a second PR, after this one, with redirects and every caller moved (reviewer list in the brief).
