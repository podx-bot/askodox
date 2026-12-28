/// Owner 2026-11-26 ("change the whole app with one command, not page by page"): the app-wide pieces of the screen
/// are switched HERE, in one place. Every page reads these; nothing is decided inside a page.
///
/// The defaults are what widget tests and older flows expect; the real app applies the owner's choice once in
/// `main()` through [askodoxApplyOwnerUi]. To change the whole app, change that one function.
library;

/// Mics INSIDE pages and boxes (step pages' bottom mic, speak-to-fill bars, box mics, command boxes). The chat's own
/// mic and the Ask button are not page mics.
bool askodoxPageMicsOn = true;

/// The "Guide on / off" chip (header + sign-in), its one-time intro card and the walkthrough that starts by itself.
bool askodoxGuideSwitchOn = true;

/// ONE "Ask" button on every page outside the bottom bar: say or type what you need, the answer comes on that page.
bool askodoxAskEverywhereOn = false;

/// Owner 2026-12-06 / 12-07: the Ask button becomes the chat's bottom bar (+, box with the eye, mic, send) at the
/// bottom of EVERY page (`lib/features/guide/eye_bar.dart`). Off = the older side Ask button.
bool askodoxEyeBarOn = false;

/// THE EYE inside that bar (and in the Home chat box). Owner 2026-12-25: "take it off every page, I see no use": in his
/// app there is no eye button and ASKODOX says nothing by itself on a page (no "shall I explain this page?", no box
/// hints, no mistake card). The bar still answers and does whatever is asked; a place box keeps its map and a time box
/// its day buttons, unspoken. Read it through `askodoxEyeOnProvider`. Tests keep the eye (default on).
bool askodoxEyeShown = true;

/// Owner 2026-12-25 ("one AI everywhere"): words on a page's bar go to the SAME brain as the Home chat
/// (`features/guide/page_brain.dart`), not to a small helper of their own. On in his app; tests that check the older
/// page help leave it off.
bool askodoxPageBrainOn = false;

/// The page search box + the one-touch chip row on top of the కొను / అమ్ము side pages. Owner 2026-12-10 crossed both
/// out on his phone (the eye bar at the bottom already finds pages and does jobs). Tests may turn it on.
bool askodoxSideTopRowsOn = false;

/// The floating "Claude కి చూపించు" test button (owner 2026-12-09): owner + staff numbers only. One press sends the
/// ASKODOX screen, the spoken words and the last pages / errors to the page-feedback store (kind `claude_test`) so
/// Claude can read them and fix. Never on sign-in / OTP / payment / camera pages.
bool askodoxClaudeTestButtonOn = false;

/// "Hey Asko" in the Home chat without pressing the mic (owner 2026-12-08): ONLY while the chat is in front and idle
/// (`lib/features/phone_os/hey_asko_ear.dart`). Off in tests; on for the app in [askodoxApplyOwnerUi].
bool askodoxHeyAskoInChat = false;

/// The NEW LOOK for the whole app (owner 2026-11-27): dark page, orange accent, Noto Sans Telugu, fixed-width figures
/// (`lib/config/theme/askodox_look.dart`). ON since 1B: the colours written on the pages were changed to this look's
/// colours, so turning it off would show light letters on a light page. It is not a setting any more.
bool askodoxNewLookOn = true;

/// The small ASKODOX logo on EVERY page's top bar (owner 2026-12-09), from ONE place: `AskodoxAppBar` /
/// `AskodoxBarTitle` (`lib/shared/widgets/askodox_app_bar.dart`). A title that starts with the brand name becomes the
/// lockup. Never on private pages, live camera screens or paper. Off in tests; on for the app in [askodoxApplyOwnerUi].
bool askodoxBrandInTopBarsOn = false;

/// "ఈ పేజీ మీకు అర్థమైందా?" after a page's main job (owner 2026-12-09): ONE card on the eye's line, once per page
/// (`lib/features/page_feedback/page_feedback.dart`, mounted by the eye bar layer). Off in tests; on for the app.
bool askodoxPageFeedbackOn = false;

/// What can be said, asked and opened on the page in front, as one row of chips above the bar (owner 2026-12-28,
/// `lib/features/guide/page_says.dart`). New look only, so his phone first. Off in tests; on for the app.
bool askodoxPageSaysOn = false;

/// EARLY ACCESS (owner 2026-12-09, "no time to finish every page"): only the payment voice + chat + basics open;
/// every other page shows a 🚧 badge and opens the "being built -- tell us how you want it" page
/// (`lib/core/flags/early_access.dart`). ASKODOX staff numbers (the owner) still see every page. Off in tests.
bool askodoxEarlyAccessOn = false;

/// The three big tiles under the Home greeting (my money / bills / shops nearby; shop side: sales / payments / dues).
/// Owner 2026-12-10 crossed them out on his phone ("the chat fills up, keep it neat, like Claude"). Tests keep them.
bool askodoxHomeTilesOn = true;

/// The companion figure (the girl) inside the Home chat. Owner 2026-12-10: "chat లో అమ్మాయి బొమ్మ తీసేయండి" -- off in
/// the owner's app; the chat shows a thin "what is happening now" line instead and keeps the companion's words as
/// plain text. Tests keep the figure (default on).
bool askodoxCompanionInChatOn = true;

/// Shop plans (owner 2026-12-16): the phone asks the server what a shop's plan still has. The limits themselves are
/// switched on the server (Command Center). Off in tests; on for the app in [askodoxApplyOwnerUi].
bool askodoxShopPlansOn = false;

/// The money taken at the counter is SAID (owner 2026-12-17: "cash received must be said"), in one place:
/// `lib/features/fast_bill/money_said.dart`. Off in tests; on for the app in [askodoxApplyOwnerUi].
bool askodoxMoneySaidOn = false;

/// ONE SETUP (owner 2026-12-22, "menu one setup, no duplicates"; docs/designs/one-setup/): the ☰ menu holds only the side,
/// the shop and old chats; every page lives under the agent button in the Home chat box, set-once things in `/me/setup`;
/// the icon grids (`/mode`, `/money-home`) are only doors to it. Off in tests (old look); on in [askodoxApplyOwnerUi].
bool askodoxOneSetupOn = false;

/// AGENTS: a Shop skill opens as a CARD in the chat (design `docs/designs/agents-chat-first/` section 13). Off until each
/// card passed the demo test; the AI path opens a card as soon as the card exists.
bool askodoxSkillCardsOn = false;

/// The offer card on the shop's Home (owner 2026-12-22, paid notifications). Off in tests; on for the app.
bool askodoxOfferCardOn = false;

/// The shop's place is found by itself where its bills are made (owner 2026-12-27, shop_place_taker.dart). Off in tests.
bool askodoxTakeShopPlace = false;

/// THE NEW LOOK (owner 2026-12-27, docs/designs/new-look): the app asks the server whether this account may have it.
/// The look itself is `AskodoxLook.fresh`. Off in tests; on for the app in [askodoxApplyOwnerUi].
bool askodoxNewLookAsked = false;

/// The owner's app (2026-11-26): no guide chip, no mics on pages, one Ask button everywhere.
void askodoxApplyOwnerUi() {
  askodoxSkillCardsOn = true;
  askodoxPageMicsOn = false;
  askodoxGuideSwitchOn = false;
  askodoxAskEverywhereOn = true;
  askodoxEyeBarOn = true;
  askodoxEyeShown = false;
  askodoxPageBrainOn = true;
  askodoxShopPlansOn = true;
  askodoxMoneySaidOn = true;
  askodoxClaudeTestButtonOn = true;
  // Owner 2026-12-08: the phone's recogniser beeps every round ("tick tick", very irritating) -> off until a
  // beep-free way exists. The code stays; flip this back only after a phone test with no sound.
  askodoxHeyAskoInChat = false;
  askodoxBrandInTopBarsOn = true;
  askodoxPageFeedbackOn = true;
  askodoxPageSaysOn = true;
  // Owner 2026-12-22 "తయారవుతున్న పేజీలు ఓపెన్ చేసేయండి": every page open for everyone (no 🚧 wall).
  askodoxEarlyAccessOn = false;
  askodoxHomeTilesOn = false;
  askodoxCompanionInChatOn = false;
  askodoxOneSetupOn = true;
  askodoxOfferCardOn = true;
  askodoxTakeShopPlace = true;
  askodoxNewLookAsked = true;
}
