# Old pages removal -- concepts brief

Owner ask (tester advice 25, page `/me/bills`, build 1990; owner "అవును, పాత పేజీలు రెండు దశల్లో తీసేయండి",
2026-12-11): many pages still carry a "పాత పేజీ / Old page" item in ⋮ that opens the page as it was before the
3-step design (`?full=1`). Remove the old pages to cut confusion, load and app size -- without losing any work a
person can do today.

## Facts (map made from the code on 2026-12-11)

- 68 route branches pick `?full=1 ? OldScreen : StepsScreen` in three files: `pos_routes.dart` (~55),
  `biz_routes.dart`, `shop_follow_routes.dart` (`/me/business/:id/bill`), plus `money_route_screens.dart`
  (`/me/dues`) and one direct `MaterialPageRoute` push (`money_screens.dart`, Upcoming "Old page").
- 66 3-step pages carry a ⋮ "Old page" item (`AskodoxStepMore('askodox<Name>StepsFull', ...)`). A few pages also
  link to the old page outside ⋮ (menu photo, items stock, my-work edit, team find workers / documents) and four
  hint lines tell people to go there.
- About 40 routes: the 3-step page already does everything the old page did ("covered").
- About 18 routes: the old page still holds real work the 3-step page lacks ("gaps": team, CRM tabs, menu photo / AI
  sections, quick bill GST / revise, bookings / monthly add, bill history settle / print / send, supplier add, ...).
- Old screen code is about 14,900 lines.
- One bug found on the way: on the bill history 3-step page a bill row pushes `/bills/<id>` = the same page again,
  so per-bill actions are unreachable without `?full=1`.

## Concepts

1. Two stages (owner chose): stage 1 removes the covered old pages at once; stage 2 first moves every gap feature
   into its 3-step page (⋮ item or a button / sheet on the right step), then removes those old pages.
2. `?full=1` stops meaning anything: an old link (pins, history, a push) still opens the page, now the 3-step one.
3. Nothing a person does today disappears: a gap feature leaves the old page only in the same change that gives it
   a home on the 3-step page.
4. Phones get it as Shorebird patches (Dart only). A patch cannot change the icon font, so every icon that only
   the removed code drew is kept reachable in one list until the next release (.aab).
5. App size: a patch never makes the installed app smaller; the size drops only with the next Play release. Load:
   old pages only loaded when opened, so speed gains are small. Said honestly to the owner.
