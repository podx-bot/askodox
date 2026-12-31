import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/askodox_release_phase.dart';
import '../business/presentation/biz_hub.dart' show AskodoxBizKind, askodoxBizKindOf, askodoxBizRoute, askodoxKitFlows, askodoxKitTools;
import '../pos/data/pos_repository.dart' show AskodoxJson;
import '../pos/domain/shop_forms.dart';
import '../pos/domain/shop_page_names.dart';
import 'launcher_layout.dart';
import '../../core/i18n/app_words.dart';

/// One page on the Money screen (owner 2026-11-22): an icon with its name under it, phone style.
class AskodoxLaunchPage {
  const AskodoxLaunchPage(this.id, this.en, this.te, this.icon, this.color,
      {this.route, this.action, this.perm, this.foodOnly = false, this.keyName});

  /// Fixed id (the person's layout, guides and reports use it; never shown).
  final String id;
  final String en;
  final String te;
  final IconData icon;
  final Color color;

  /// The existing screen it opens (null = [action]).
  final String? route;

  /// A page that is not a route: 'voice' (Payment voice folder), 'dues' (Coming up).
  final String? action;

  /// The shop permission a staff member needs (null = every member).
  final String? perm;

  /// Only for hotels / restaurants (tables, kitchen).
  final bool foodOnly;

  /// A widget key that must stay findable (approved feature registry / walkthroughs).
  final String? keyName;

  String label(bool te) => te ? this.te : askodoxInWords(en);

  /// Where a Home chat shortcut of this page goes (owner 2026-11-22: any page can sit above the chat, up to five).
  /// [shop] = the shop it belongs to (Seller side).
  String pinRoute(String? shop) =>
      route ??
      switch (action) {
        'voice' => shop == null ? '/payment-voice' : '/payment-voice?shop=$shop',
        _ => '/money-home',
      };
}

/// Folders an earlier version made by itself (owner 2026-11-22: "don't group anything -- everyone groups as they
/// like"): their pages go back on the screen; the person's own folders stay.
const askodoxRetiredFolderIds = {'shops', 'mine', 'money', 'hotel', 'items', 'shopset', 'staff'};

/// The folders' names by id (the person renames them; the ids stay): the retired ones above, and the step groups
/// (owner 2026-12-18): one folder per job, its pages in the order the job is done.
const askodoxLaunchFolderNames = <String, (String, String)>{
  'shops': ('Shops', 'షాప్‌లు'),
  'mine': ('My settings', 'నా సెట్టింగ్స్'),
  'money': ('Money books', 'డబ్బు లెక్కలు'),
  'hotel': ('Hotel', 'హోటల్'),
  'items': ('Items', 'ఐటమ్స్'),
  'shopset': ('Shop settings', 'షాప్ సెట్టింగ్స్'),
  'staff': ('Staff', 'సిబ్బంది'),
  ...askodoxStepFolderNames,
};

/// The step groups (owner 2026-12-18: "one group per job, step 1 to the last step; the person can still move / regroup
/// / hide like a phone"). Ids start with `step.` so they are never taken for the retired folders.
const askodoxStepFolderNames = <String, (String, String)>{
  // Owner 2026-12-22 ("these pages go; skills under agents"): the side page is the seven agents + the manager.
  // Every page is a skill of ONE agent (server `chat_actions.AGENT_OF` uses the same group names).
  'step.a.shop': ('Shop', 'షాప్'),
  'step.a.money': ('Money', 'డబ్బు'),
  'step.a.people': ('Staff & jobs', 'స్టాఫ్ & జాబ్స్'),
  'step.a.orders': ('Orders & delivery', 'ఆర్డర్ & డెలివరీ'),
  'step.a.camera': ('Camera', 'కెమెరా'),
  'step.a.marketing': ('Marketing', 'మార్కెటింగ్'),
  'step.a.me': ('Me', 'నేను'),
  'step.a.manager': ('Manager', 'మేనేజర్'),
  'step.sell': ('Selling & bills', 'అమ్మకం & బిల్లులు'),
  'step.orders': ('Orders & delivery', 'ఆర్డర్లు & డెలివరీ'),
  'step.kit': ('Bookings & visits', 'బుకింగ్స్ & సేవలు'),
  'step.items': ('Items', 'ఐటమ్స్'),
  'step.camera': ('Cameras', 'కెమెరాలు'),
  'step.me': ('My work', 'నా పని'),
  'step.staff': ('Staff', 'సిబ్బంది'),
  'step.customers': ('Customers', 'కస్టమర్లు'),
  'step.accounts': ('Accounts & reports', 'లెక్కలు & రిపోర్ట్స్'),
  'step.ai': ('AI help', 'AI సహాయం'),
  'step.settings': ('Shop settings', 'షాప్ సెట్టింగ్స్'),
  'step.bmoney': ('My money', 'నా డబ్బు'),
  'step.bbuy': ('Buying', 'కొనడం'),
  'step.bbook': ('Bookings & visits', 'బుకింగ్స్ & సేవలు'),
  'step.bwork': ('Work', 'పని'),
  'step.bcamera': ('Camera', 'కెమెరా'),
  'step.bhome': ('My home', 'నా ఇల్లు'),
  'step.bhelp': ('Advice & help', 'సలహా & సహాయం'),
};

/// Step groups whose pages are a real order of work (step 1, 2, 3 show inside the open folder). The others are a set
/// of pages of one kind with no order.
const askodoxNumberedStepFolders = {
  'step.sell', 'step.orders', 'step.items', 'step.camera', 'step.staff', 'step.customers', 'step.bbuy', 'step.bwork',
};

/// The shipped screen for one side. The step groups are for the side page (కొను / అమ్ము, the home grid the owner
/// asked about on 2026-12-18); the Money tab is a short money-only screen, so there every page stays on its own.
AskodoxLaunchLayout askodoxShippedLayout({required bool seller, required bool side}) {
  final l = seller ? askodoxSellerShippedLayout() : askodoxBuyerShippedLayout();
  if (side) return l;
  return AskodoxLaunchLayout([for (final e in l.entries) for (final p in e.pages) AskodoxLaunchEntry.page(p)]);
}

/// Which step group each page belongs to in [shipped] (pages standing on their own have none).
Map<String, String> askodoxStepHomes(AskodoxLaunchLayout shipped) => {
      for (final e in shipped.entries)
        if (e.isFolder && e.folder!.startsWith('step.')) for (final c in e.children) c: e.folder!,
    };

String askodoxLaunchFolderName(String id, bool te) {
  final n = askodoxLaunchFolderNames[id];
  return n == null ? (askodoxWords(te, 'ఫోల్డర్', 'Folder')) : (te ? n.$2 : askodoxInWords(n.$1));
}

// ------------------------------------------------------------------------------------------------ Buyer (కొను)

/// The person's OWN earning work, with or without a shop (owner 2026-12-29: earning = My Business, spending = Me).
const askodoxEarnPageIds = ['s.mydeliveries', 's.mywork', 's.partner'];

List<AskodoxLaunchPage> get askodoxEarnPages => <AskodoxLaunchPage>[
      // The person's own delivery work for every shop they work for (colour, offers, the job, money).
      AskodoxLaunchPage('s.mydeliveries', 'My delivery work', 'నా డెలివరీ పని', Icons.delivery_dining_rounded,
          AskodoxLook.accentText,
          route: '/me/deliveries'),
      AskodoxLaunchPage('s.mywork', 'I want work', 'నేను పని చేస్తా', Icons.engineering_rounded, AskodoxLook.accentText,
          route: '/me/work'),
      AskodoxLaunchPage('s.partner', 'Become a driver / delivery partner', 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి',
          Icons.two_wheeler, AskodoxLook.accentText,
          route: '/me/join-partner'),
    ];

/// The Buyer side: the person's own money, bills, orders from shops and shops they follow. History lives in the ☰ menu;
/// Home, Live Work and Ask are on the bottom bar, the bell on the header -- never repeated here.
List<AskodoxLaunchPage> get askodoxBuyerPages => <AskodoxLaunchPage>[
  // Owner 2026-11-23: one accounts page (ON / OFF per account for "My own"; "Account names" merged in; QR one tap in).
  AskodoxLaunchPage('b.qr', 'My QR / accounts', 'నా QR / ఖాతాలు', Icons.qr_code_2_rounded, AskodoxLook.adapt(const Color(0xFF2B1A0B)),
      route: '/me/payments/phone?open=accounts'),
  AskodoxLaunchPage('b.voice', 'Payment voice', 'పేమెంట్ వాయిస్', Icons.volume_up_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      action: 'voice'),
  AskodoxLaunchPage('b.bills', 'My bills', 'నా బిల్లులు', Icons.receipt_long_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)), route: '/me/bills'),
  AskodoxLaunchPage('b.returns', 'My returns', 'నా రిటర్న్స్', Icons.assignment_return_rounded, AskodoxLook.accentText,
      route: '/me/returns'),
  AskodoxLaunchPage('b.dues', 'Coming up', 'కట్టాల్సినవి', Icons.event_note_rounded, AskodoxLook.adapt(const Color(0xFFC15315)), route: '/me/dues'),
  AskodoxLaunchPage('b.ordercode', 'Order by code / QR', 'కోడ్ / QR ఆర్డర్', Icons.qr_code_scanner_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/order-desk/enter', keyName: 'askodoxShoppingOrderCode'),
  AskodoxLaunchPage('b.updates', 'My orders & updates', 'నా ఆర్డర్లు', Icons.local_shipping_outlined, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/updates'),
  // Business Kit (owner 2026-11-24): what I booked, gave for repair / stitching, pay monthly; and photo try-on.
  AskodoxLaunchPage('b.bookings', 'My bookings', 'నా బుకింగ్స్', Icons.event_available_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      route: '/me/bookings'),
  AskodoxLaunchPage('b.tickets', 'My tickets', 'నా టికెట్లు', Icons.confirmation_number_rounded, AskodoxLook.accentText,
      route: '/me/tickets'),
  AskodoxLaunchPage('b.jobs', 'My repairs & orders', 'నా రిపేర్లు & ఆర్డర్లు', Icons.build_circle_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)),
      route: '/me/jobs'),
  AskodoxLaunchPage('b.hire', 'Hire a worker', 'పని వాళ్ళు కావాలి', Icons.person_search_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/hire'),
  AskodoxLaunchPage('b.monthly', 'My monthly plans', 'నా నెలవారీ', Icons.event_repeat_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/me/monthly'),
  // Owner 2026-12-01: every shop's follow-up steps (medicine, exercise, service) in one today list.
  AskodoxLaunchPage('b.followups', 'My follow-ups', 'నా ఫాలో-అప్', Icons.task_alt_rounded, AskodoxLook.good,
      route: '/me/follow-ups'),
  AskodoxLaunchPage('b.memberships', 'My memberships', 'నా సభ్యత్వాలు', Icons.badge_rounded, AskodoxLook.accentText,
      route: '/me/memberships'),
  AskodoxLaunchPage('b.solutions', 'Problem → solution', 'సమస్య → పరిష్కారం', Icons.lightbulb_outline, AskodoxLook.good, route: '/me/solutions'),
  AskodoxLaunchPage('b.story', 'Tell about my business', 'నా బిజినెస్ చెప్పండి', Icons.record_voice_over_outlined, AskodoxLook.accentText,
      route: '/me/tell-business'),
  AskodoxLaunchPage('b.rights', 'Rights help', 'హక్కుల సహాయం', Icons.gavel_rounded, AskodoxLook.accentText,
      route: '/rights'),
  AskodoxLaunchPage('b.myhome', 'My home', 'నా ఇల్లు', Icons.home_outlined, AskodoxLook.good, route: '/me/home'),
  AskodoxLaunchPage('b.vault', 'Bills & warranty', 'బిల్స్ & వారంటీ', Icons.verified_user_outlined, AskodoxLook.good,
      route: '/me/vault'),
  // Camera cash counting was removed (owner 2026-12-07: slower than counting by hand); its page id is gone.
  AskodoxLaunchPage('b.kitchen', 'Kitchen stock', 'వంటగది స్టాక్', Icons.kitchen_outlined, AskodoxLook.accentText,
      route: '/me/kitchen'),
  // Owner 2026-11-26: photo try-on is NOT a page of its own -- it lives on a PRODUCT ("Try it" on an item with a photo).
  AskodoxLaunchPage('b.following', 'Shops I follow', 'ఫాలో షాప్‌లు', Icons.favorite_rounded, AskodoxLook.adapt(const Color(0xFFCF2A17)),
      route: '/me/following', keyName: 'askodoxShoppingFollowing'),
  AskodoxLaunchPage('b.shopfeed', 'Shop updates', 'షాప్ అప్‌డేట్స్', Icons.newspaper_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/me/shop-feed'),
  // Owner 2026-12-11: a paper's due date from its photo, and one cart from many shops.
  AskodoxLaunchPage('b.duephoto', 'Due reminders', 'గడువు గుర్తులు', Icons.alarm_add, AskodoxLook.warnStrong,
      route: '/me/due-reminders'),
  AskodoxLaunchPage('b.cart', 'My cart', 'నా కార్ట్', Icons.shopping_basket_outlined, AskodoxLook.accentText, route: '/cart'),
  AskodoxLaunchPage('b.apps', 'Apps that are read', 'ఏ యాప్స్ చదవాలి', Icons.apps_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/me/payments/phone?open=apps'),
  AskodoxLaunchPage('b.language', 'Voice & language', 'భాష & వాయిస్', Icons.record_voice_over_outlined, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      route: '/me/payments/phone?open=voice'),
  // Owner 2026-12-01 (Hospital Kit): the person's own visits and prescriptions across hospitals.
  AskodoxLaunchPage('b.health', 'My treatment history', 'నా ట్రీట్మెంట్ హిస్టరీ', Icons.medical_information_outlined,
      AskodoxLook.accentText, route: '/me/health-history'),
  // Owner 2026-12-03: record a video with a frame guide (auto pause when you leave, earbuds key). For everyone = Me side.
  AskodoxLaunchPage('b.creatorcam', 'Creator Camera', 'క్రియేటర్ కెమెరా', Icons.videocam_rounded, AskodoxLook.accentText,
      route: '/me/creator-camera'),
  // Owner 2026-12-12: the talking friend -- talks back in a funny voice, eats, laughs, makes a short video.
  AskodoxLaunchPage('b.buddy', 'My talking friend', 'నా బొమ్మ', Icons.pets_outlined, AskodoxLook.accentText,
      route: '/me/buddy'),
  // Owner 2026-12-11: Camera AI -- count at the gate, ripe / raw, road watch, home alerts, birth watch, exercise.
  AskodoxLaunchPage('b.cameraai', 'Camera AI', 'కెమెరా AI', Icons.center_focus_strong_rounded, AskodoxLook.accentText,
      route: '/me/camera-ai'),  // Owner 2026-12-04: my agents report what happened and ask one yes / no each (no setup). At the end: new pages never
  // push the person's first screen around.
  AskodoxLaunchPage('b.meeting', 'Today\'s meeting', 'ఈ రోజు మీటింగ్', Icons.groups_2_rounded, AskodoxLook.accentText,
      route: '/meeting'),
  // Owner 2026-12-04 (Skill Engine): the skills ASKODOX made for me, on / off, plus ready skills for everyone.
  AskodoxLaunchPage('b.skills', 'My auto jobs', 'నా ఆటో పనులు', Icons.auto_fix_high_rounded, AskodoxLook.accentText,
      route: '/skills'),
  // Owner 2026-12-07: ASKODOX Mentor -- business / start / job / money advice with ONE ready setup each.
  AskodoxLaunchPage('b.mentor', 'Mentor', 'మెంటార్', Icons.school_rounded, AskodoxLook.accentText, route: '/mentor'),
  // Owner 2026-12-07: Reel Machine -- reels from my photos on a schedule, out only after my yes.
  AskodoxLaunchPage('b.reels', 'Auto reels', 'ఆటో రీల్స్', Icons.movie_filter_rounded, AskodoxLook.accentText,
      route: '/reels/auto'),
  AskodoxLaunchPage('b.groupbuy', 'Buy together', 'కలిసి కొనుగోలు', Icons.groups_rounded, AskodoxLook.accentText,
      route: '/group-buy'),
  // Owner 2026-12-07: money study library (insurance, loans, cards, score, frauds, savings).
  // Marketplace wave 2B (owner 2026-12-11): shops near me (directory), a prescription to nearby pharmacies, and
  // people's own posts (used items, rent, property sale, vehicles).
  AskodoxLaunchPage('b.directory', 'Shops near me', 'దగ్గర షాపులు', Icons.store_mall_directory_outlined,
      AskodoxLook.accentText, route: '/shops/directory'),
  AskodoxLaunchPage('b.prescription', 'Send a prescription', 'ప్రిస్క్రిప్షన్ పంపండి', Icons.local_pharmacy_rounded,
      AskodoxLook.good, route: '/me/prescriptions'),
  AskodoxLaunchPage('b.posts', 'Buy / rent near me', 'దగ్గర్లో కొను / అద్దె', Icons.sell_outlined, AskodoxLook.accentText,
      route: '/posts'),
  AskodoxLaunchPage('b.moneystudy', 'Money study', 'డబ్బు చదువు', Icons.menu_book_rounded, AskodoxLook.accentText,
      route: '/learn/money'),
  // Owner 2026-12-18 ("bring everything out of the inside"): pages that only opened from another page's menu.
  AskodoxLaunchPage('b.measures', 'My measurements', 'నా కొలతలు', Icons.straighten_rounded, AskodoxLook.accentText,
      route: '/me/measurements'),
  AskodoxLaunchPage('b.myposts', 'My posts', 'నా పోస్ట్‌లు', Icons.dynamic_feed_outlined, AskodoxLook.accentText,
      route: '/posts/mine'),
  AskodoxLaunchPage('b.advances', 'Shop advances', 'షాప్ అడ్వాన్సులు', Icons.account_balance_wallet_outlined,
      AskodoxLook.good, route: '/me/shop-advances'),
];

/// Owner 2026-11-23 (design "Money · కొను · అమ్ము"): "Money" holds ONLY money -- payments, bills, dues, accounts,
/// reports. Every other page sits on the side's own page, opened by tapping కొను / అమ్ము on the bottom bar: the
/// Buyer page (orders, shops I follow, shop updates) and the Shop page (orders, items, staff, customers, settings).
const askodoxMoneySectionIds = {
  'b.qr', 'b.voice', 'b.bills', 'b.returns', 'b.dues', 'b.apps', 'b.language', //
  's.bill', 's.counter', 's.dues', 's.qr', 's.voice', 's.history', 's.sales', 's.reports', 's.cashbook', 's.day',
  's.gst', 's.purchases', 's.salary', 's.reportset',
};

/// Owner phone 2026-12-16 ("the bill page is not on my business page -- bill, invoice and counter must be here"): the
/// billing pages are a shop's main work, so they stand on the business page AND in Money.
/// Owner 2026-12-18 (step groups): the whole selling job, step by step (collect, bills, dues, day close), stands on the
/// business page in its group too, and stays in Money.
const askodoxBothSectionIds = {'s.bill', 's.counter', 's.history', 's.collect', 's.dues', 's.day'};

/// The pages of one section: `money` (the Money tab) or `side` (the కొను / అమ్ము page).
List<AskodoxLaunchPage> askodoxPagesFor(List<AskodoxLaunchPage> pages, String section) => [
      for (final p in pages)
        if (askodoxBothSectionIds.contains(p.id) || askodoxMoneySectionIds.contains(p.id) == (section == 'money')) p
    ];

/// The Buyer screen as shipped (owner 2026-12-18): QR and Payment voice first on their own, then one step group per
/// job. A group keeps only the pages this phone has; one page left = that page on its own (`fitTo`).
AskodoxLaunchLayout askodoxBuyerShippedLayout() => const AskodoxLaunchLayout([
      AskodoxLaunchEntry.folder('step.a.me', '', [
        'b.myhome', 'b.kitchen', 'b.buddy', 'b.measures', 'b.health', 'b.rights', 'b.moneystudy', 'b.story', 'b.solutions',
      ]),
      AskodoxLaunchEntry.folder('step.a.money', '', [
        'b.qr', 'b.voice', 'b.apps', 'b.language', 'b.bills', 'b.dues', 'b.duephoto', 'b.returns', 'b.vault', 'b.advances',
      ]),
      AskodoxLaunchEntry.folder('step.a.orders', '', [
        'b.directory', 'b.following', 'b.shopfeed', 'b.ordercode', 'b.cart', 'b.updates', 'b.groupbuy', 'b.posts',
        'b.prescription', 'b.bookings', 'b.tickets', 'b.jobs', 'b.monthly', 'b.memberships', 'b.followups',
      ]),
      AskodoxLaunchEntry.folder('step.a.people', '', ['b.hire']),
      AskodoxLaunchEntry.folder('step.a.camera', '', ['b.cameraai', 'b.creatorcam']),
      AskodoxLaunchEntry.folder('step.a.marketing', '', ['b.reels', 'b.myposts']),
      AskodoxLaunchEntry.folder('step.a.manager', '', ['b.meeting', 'b.mentor', 'b.skills']),
    ]);

// ------------------------------------------------------------------------------------------------ Seller (అమ్ము)

/// Who sees a Seller page in a shop:
/// - `all`: the owner, and staff the owner gave the page's tool to (or, for older staff with no ticks, whose role
///   allows [perm]);
/// - `owner`: only the owner (shop settings, the owner's own accounts);
/// - `self`: everyone in the shop, for THEMSELF (check in, my attendance, my tasks) -- owner 2026-11-22: "I am a
///   businessman and an employee: I mark mine, they mark theirs";
/// - `staff`: only someone working there (my month's attendance and salary).
class _SellerSpec {
  const _SellerSpec(this.id, this.page, this.en, this.te, this.icon, this.color,
      {this.who = 'all', this.tool, this.perm, this.food = false, this.staffEn, this.staffTe, this.flow, this.need});
  final String id, page, en, te;
  final IconData icon;
  final Color color;
  final String who;

  /// The owner's tick(s) that give it to staff (`pos_store.TOOL_PERMISSIONS`; "a|b" = any of them).
  final String? tool;

  /// The role permission(s) for staff with no ticks ("a|b" = any of them).
  final String? perm;
  final bool food;

  /// The name a staff member sees ("My attendance" instead of "Today's attendance").
  final String? staffEn, staffTe;

  /// Business Kit way of working the shop must have ('3' bookings, '4' job cards, '5' monthly); null = every shop.
  final String? flow;

  /// An optional tool of the Business Kit (`kit.tools`, owner 2026-12-03): the page shows only when the shop's kit
  /// lists it (a shop from an older server, with no `tools`, keeps it).
  final String? need;
}

/// Every page id of the My Business side (tests: each one needs exactly one home, `agents/agent_pages.dart`).
List<String> get askodoxSellerPageIds => [for (final s in _sellerSpecs) s.id];

List<_SellerSpec> get _sellerSpecs => <_SellerSpec>[
  _SellerSpec('s.bill', 'money.bill', 'Make a bill', 'బిల్లు చేయి', Icons.calculate_rounded, AskodoxLook.adapt(const Color(0xFF2B823E)),
      tool: 'sale', perm: 'sell'),
  // Owner 2026-12-16: bill, counter bill and bill history stand together, first.
  _SellerSpec('s.counter', 'money.counter', 'Counter bill', 'కౌంటర్ బిల్లు', Icons.point_of_sale_rounded,
      AskodoxLook.adapt(const Color(0xFF463626)), tool: 'sale', perm: 'sell'),
  _SellerSpec('s.history', 'money.history', 'Bill history', 'బిల్లుల చరిత్ర', Icons.history_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'bills', perm: 'sell|return|cancel|reports'),
  _SellerSpec('s.orders', 'orders.incoming', 'Incoming orders', 'వచ్చిన ఆర్డర్లు', Icons.inbox_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'desk', perm: 'tables|kitchen|sell|deliver'),
  // Business Kit ways 3-5 (owner 2026-11-24): only for shops that work that way.
  // Owner plan 2026-11-24 step 1: one line -> job card -> who goes (free first) -> answers -> give.
  _SellerSpec('s.send', 'orders.send', 'Send delivery', 'డెలివరీ పంపు', Icons.delivery_dining_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)),
      tool: 'desk|sale', perm: 'sell'),
  // Owner plan 2026-11-24 steps 3-6: workers under this business (GST / Udyam to find new ones), orders, postings.
  _SellerSpec('s.team', 'orders.team', 'Workers & team', 'పని వాళ్ళు & టీమ్', Icons.groups_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      who: 'owner'),
  // Owner 2026-11-24: owners with more than one branch link them -- shared delivery pool + all-branches today.
  _SellerSpec('s.branches', 'orders.branches', 'All my branches', 'నా అన్ని శాఖలు', Icons.account_tree_rounded,
      AskodoxLook.adapt(const Color(0xFF0F5E63)), who: 'owner'),
  // Owner 2026-12-04: the shop's agents (accounts, stock, marketing, orders, staff) report and ask one yes / no each.
  _SellerSpec('s.meeting', 'orders.meeting', 'Today\'s meeting', 'ఈ రోజు మీటింగ్', Icons.groups_2_rounded,
      AskodoxLook.accentText),
  // Owner 2026-12-07: ASKODOX Mentor for THIS shop -- the shop's week + agents read, advice + ONE ready setup.
  // Owner 2026-12-07: agents' study (policy / loan / real estate / mutual fund): only for those kinds of business.
  _SellerSpec('s.agentstudy', 'orders.agentstudy', 'Agents study', 'ఏజెంట్ల చదువు', Icons.menu_book_rounded,
      AskodoxLook.accentText, need: 'agentstudy'),
  _SellerSpec('s.mentor', 'orders.mentor', 'Mentor', 'మెంటార్', Icons.school_rounded, AskodoxLook.accentText),
  // Owner 2026-12-07: Reel Machine for THIS shop -- reels of its own items + prices, ready at the set time, out after yes.
  _SellerSpec('s.reels', 'orders.reels', 'Auto reels', 'ఆటో రీల్స్', Icons.movie_filter_rounded, AskodoxLook.accentText,
      who: 'owner'),
  // Owner 2026-12-04: ASKODOX Desk -- the shop's phone / tablet at the entrance takes orders + UPI by itself.
  _SellerSpec('s.deskphone', 'orders.deskphone', 'ASKODOX Desk', 'ASKODOX డెస్క్', Icons.storefront_rounded,
      AskodoxLook.accentText, tool: 'desk|sale', perm: 'sell'),
  _SellerSpec('s.bookings', 'orders.bookings', 'Bookings', 'బుకింగ్స్', Icons.event_available_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      tool: 'customers|sale', perm: 'customers', flow: '3'),
  _SellerSpec('s.seats', 'orders.seats', 'Seats & tickets', 'సీట్లు & టికెట్లు', Icons.event_seat_rounded,
      AskodoxLook.accentText, tool: 'customers|sale', perm: 'customers', flow: '8'),
  _SellerSpec('s.jobs', 'orders.jobs', 'Job cards', 'జాబ్ కార్డ్స్', Icons.build_circle_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)),
      tool: 'customers|sale', perm: 'customers', flow: '4'),
  _SellerSpec('s.monthly', 'money.monthly', 'Monthly members', 'నెలవారీ సభ్యులు', Icons.event_repeat_rounded,
      AskodoxLook.adapt(const Color(0xFF0F5E63)), tool: 'customers|sale', perm: 'customers', flow: '5'),
  _SellerSpec('s.yield', 'money.yield', 'Yield & rates', 'యీల్డ్ & రేట్లు', Icons.balance_rounded, AskodoxLook.accentText,
      tool: 'suppliers', perm: 'purchases', need: 'yield'),
  _SellerSpec('s.op', 'orders.op', 'OP & doctors', 'OP & డాక్టర్లు', Icons.local_hospital_rounded, AskodoxLook.accentText,
      tool: 'customers|sale', perm: 'customers', flow: '9'),
  _SellerSpec('s.opkiosk', 'orders.kiosk', 'Entrance tab', 'ఎంట్రన్స్ టాబ్', Icons.tablet_mac_rounded, AskodoxLook.accentText,
      tool: 'customers|sale', perm: 'customers', flow: '9'),
  _SellerSpec('s.pharmacy', 'orders.pharmacy', 'Pharmacy prescriptions', 'మెడికల్ షాప్ ప్రిస్క్రిప్షన్లు',
      Icons.medication_rounded, AskodoxLook.good, tool: 'customers|sale', perm: 'customers', flow: '9'),
  // Marketplace wave 2B (owner 2026-12-11): medical shops answer prescription photos from buyers nearby.
  _SellerSpec('s.rx', 'orders.rx', 'Prescription photos', 'ప్రిస్క్రిప్షన్ ఫోటోలు', Icons.local_pharmacy_rounded,
      AskodoxLook.good, tool: 'customers|sale', perm: 'sell', need: 'rx'),
  // QR print (owner 2026-12-13): customers send files by QR, the shop prints; only shops whose kit has the tool.
  _SellerSpec('s.print', 'orders.print', 'Print orders', 'ప్రింట్ ఆర్డర్లు', Icons.print_rounded, AskodoxLook.accentText,
      tool: 'desk|sale', perm: 'sell', need: 'print'),
  _SellerSpec('s.followups', 'money.followups', 'Follow-up plans', 'ఫాలో-అప్ ప్లాన్‌లు', Icons.task_alt_rounded,
      AskodoxLook.good, tool: 'customers|sale', perm: 'customers'),
  _SellerSpec('s.members', 'money.members', 'Members & attendance', 'సభ్యులు & హాజరు', Icons.badge_rounded,
      AskodoxLook.accentText, tool: 'customers|sale', perm: 'customers', flow: '5'),
  _SellerSpec('s.school', 'money.school', 'Classes & attendance', 'క్లాసులు & హాజరు', Icons.school_rounded,
      AskodoxLook.accentText, tool: 'customers|sale', perm: 'customers', flow: '7'),
  _SellerSpec('s.dues', 'money.dues', 'Dues', 'బాకీలు', Icons.menu_book_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)),
      tool: 'dues|customers', perm: 'customers|sell'),
  _SellerSpec('s.qr', 'money.accounts', 'My QR / accounts', 'నా QR / ఖాతాలు', Icons.qr_code_2_rounded, AskodoxLook.adapt(const Color(0xFF2B1A0B)),
      who: 'owner'),
  _SellerSpec('s.sales', 'money.sales', 'Sales', 'అమ్మకాలు', Icons.trending_up_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.reports', 'reports', 'Reports', 'రిపోర్ట్స్', Icons.bar_chart_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.cashbook', 'money.cashbook', 'Cashbook', 'క్యాష్‌బుక్', Icons.import_contacts_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.day', 'money.day', 'Close the day', 'రోజు ముగింపు', Icons.nightlight_round, AskodoxLook.adapt(const Color(0xFF2B1A0B)),
      tool: 'day', perm: 'day_close'),
  _SellerSpec('s.gst', 'money.gst', 'GST report', 'GST రిపోర్ట్', Icons.description_rounded, AskodoxLook.adapt(const Color(0xFFCF4017)),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.purchases', 'money.purchases', 'Purchases', 'కొనుగోళ్లు', Icons.local_shipping_rounded, AskodoxLook.adapt(const Color(0xFFC15315)),
      tool: 'suppliers', perm: 'purchases'),
  _SellerSpec('s.tables', 'orders.tables', 'Tables', 'టేబుల్స్', Icons.table_restaurant_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      tool: 'tables|desk', perm: 'tables', food: true),
  _SellerSpec('s.kitchen', 'orders.kitchen', 'Kitchen (KOT)', 'వంటగది KOT', Icons.soup_kitchen_rounded, AskodoxLook.adapt(const Color(0xFFCF1750)),
      tool: 'kitchen|desk', perm: 'kitchen', food: true),
  _SellerSpec('s.menu', 'menu', 'Items list', 'ఐటమ్స్ లిస్ట్', Icons.list_alt_rounded, AskodoxLook.adapt(const Color(0xFFCA4816)),
      tool: 'items', perm: 'products|sell'),
  _SellerSpec('s.additem', 'menu.add', 'Add an item', 'ఐటమ్ చేర్చు', Icons.add_box_rounded, AskodoxLook.adapt(const Color(0xFF2B823E)),
      tool: 'items', perm: 'products'),
  _SellerSpec('s.sort', 'menu.sort', 'Sort with AI', 'AI తో సర్దు', Icons.auto_fix_high_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'items', perm: 'products'),
  _SellerSpec('s.stock', 'menu.stock', 'Stock & barcodes', 'స్టాక్ & బార్‌కోడ్', Icons.qr_code_rounded, AskodoxLook.adapt(const Color(0xFF463626)),
      tool: 'stock', perm: 'stock'),
  _SellerSpec('s.checkin', 'staff.checkin', 'Check in / out', 'హాజరు వేయి', Icons.fingerprint_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      who: 'self', staffEn: 'My check in / out', staffTe: 'నా హాజరు వేయి'),
  _SellerSpec('s.attendance', 'staff.attendance', "Today's attendance", 'ఈ రోజు హాజరు', Icons.how_to_reg_rounded,
      AskodoxLook.adapt(const Color(0xFF2B823E)), who: 'self'),
  _SellerSpec('s.mymonth', 'staff.me', 'My month & salary', 'నా నెల హాజరు & జీతం', Icons.calendar_month_rounded,
      AskodoxLook.adapt(const Color(0xFF27815C)), who: 'staff'),
  _SellerSpec('s.tasks', 'staff.tasks', 'Tasks', 'పనులు', Icons.checklist_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      who: 'self', staffEn: 'My tasks', staffTe: 'నా పనులు'),
  _SellerSpec('s.salary', 'staff.salary', 'Salary & advance', 'జీతాలు & అడ్వాన్స్', Icons.payments_rounded, AskodoxLook.adapt(const Color(0xFF27815C)),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.post', 'customers.post', "Today's post", 'ఈ రోజు పోస్ట్', Icons.campaign_rounded, Color(0xFFCA4816),
      who: 'owner'),
  _SellerSpec('s.page', 'customers.page', 'Shop page & reviews', 'షాప్ పేజీ & రివ్యూలు', Icons.star_rounded, AskodoxLook.adapt(const Color(0xFFCF1750)),
      who: 'owner'),
  // Owner 2026-11-22: askodox.com/s/<name> -- menu, WhatsApp order, call, map, own UPI (made in 3 steps).
  _SellerSpec('s.link', 'customers.link', 'My shop link', 'నా షాప్ లింక్', Icons.link_rounded, AskodoxLook.adapt(const Color(0xFF2A8450)), who: 'owner'),
  _SellerSpec('s.customers', 'customers.list', 'Customer list', 'కస్టమర్ల లిస్ట్', Icons.contacts_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'customers', perm: 'customers'),
  _SellerSpec('s.crm', 'customers.crm', 'Enquiries', 'ఎంక్వైరీలు', Icons.forum_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'crm', perm: 'crm'),
  // Owner 2026-11-24: "Who accepts & alerts" is part of Staff & roles now (one page; its order-alert steps open there).
  _SellerSpec('s.qrcodes', 'orders.qr', 'QR codes', 'QR కోడ్‌లు', Icons.qr_code_2_rounded, AskodoxLook.adapt(const Color(0xFF463626)), who: 'owner'),
  _SellerSpec('s.kiosk', 'staff.kiosk', 'Shop phone attendance', 'షాప్ ఫోన్ హాజరు', Icons.phone_android_rounded,
      AskodoxLook.adapt(const Color(0xFF297F74)), tool: 'staff', perm: 'members'),
  _SellerSpec('s.people', 'staff.people', 'Staff & roles', 'సిబ్బంది & పాత్రలు', Icons.groups_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.attsetup', 'staff.setup', 'Attendance setup', 'హాజరు సెటప్', Icons.schedule_rounded, AskodoxLook.adapt(const Color(0xFF4E3C2A)),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.details', 'settings.details', 'Business details', 'బిజినెస్ వివరాలు', Icons.apartment_rounded,
      AskodoxLook.adapt(const Color(0xFF4E3C2A)), who: 'owner'),
  _SellerSpec('s.printer', 'settings.printer', 'Printer', 'ప్రింటర్', Icons.print_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
      tool: 'printer', perm: 'settings'),
  _SellerSpec('s.selfshop', 'settings.selfshop', 'Self-shopping', 'సెల్ఫ్ షాపింగ్', Icons.shopping_cart_rounded,
      AskodoxLook.adapt(const Color(0xFF2B823E)), tool: 'selfshop', perm: 'settings', need: 'selfshop'),
  // Owner 2026-11-24: the "AI agents" page was unclear -- asking / doing things by voice lives in the guide + chat.
  // Owner 2026-12-18 (audit): pages that only opened from inside other pages (the old dashboard, a chat word, another
  // page's button) get a tile of their own, in their step group. Each one's gate matches the server's tool ticks.
  _SellerSpec('s.collect', 'pos.collect', 'Collect by UPI', 'UPI తో కట్టించుకోండి', Icons.qr_code_scanner_rounded,
      AskodoxLook.tileGreen, tool: 'collect|customers', perm: 'collect'),
  _SellerSpec('s.prices', 'pos.prices', 'Change prices at once', 'ధరలు ఒకేసారి మార్చు', Icons.price_change_rounded,
      AskodoxLook.tileOrange, tool: 'items', perm: 'products'),
  _SellerSpec('s.expiry', 'pos.stock-report', 'Expiry & stock value', 'ఎక్స్‌పైరీ & స్టాక్ విలువ', Icons.timer_outlined,
      AskodoxLook.tileRust, tool: 'stock', perm: 'stock', need: 'goods'),
  _SellerSpec('s.purchaseorders', 'pos.purchase-orders', 'Purchase orders', 'కొనుగోలు ఆర్డర్లు', Icons.list_alt_rounded,
      AskodoxLook.tileRust, tool: 'suppliers', perm: 'purchases', need: 'goods'),
  // Owner 2026-12-25 ("why so many options?"): ONE camera page; trial, setup, eyes, racks, photo work, AI and jobs open from it.
  _SellerSpec('s.camera', 'pos.camera', 'Camera', 'కెమెరా', Icons.videocam_rounded, AskodoxLook.accentText,
      tool: 'camerawork|cameraai|camerajobs', perm: 'sell'),
  _SellerSpec('s.split', 'staff.split', 'Split an order', 'ఆర్డర్ పంచు', Icons.groups_rounded, AskodoxLook.tileSea,
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.bargains', 'pos.bargains', 'Bargain requests', 'బేరాలు', Icons.handshake_rounded, AskodoxLook.tileOrange,
      who: 'owner'),
  _SellerSpec('s.returns', 'pos.returns', 'Returns', 'రిటర్న్స్', Icons.assignment_return_rounded, AskodoxLook.tileOrange,
      who: 'owner', need: 'goods'),
  // Owner 2026-12-19: the today board (shop time, today's numbers, month target, savings jar, attendance garden).
  _SellerSpec('s.today', 'pos.today', 'Today board', 'ఈ రోజు బోర్డు', Icons.dashboard_outlined, AskodoxLook.tileTeal),
  _SellerSpec('s.brief', 'pos.brief', 'Today in the shop', 'షాప్‌లో ఈ రోజు', Icons.wb_sunny_outlined,
      AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.noticed', 'pos.automations', 'ASKODOX noticed', 'ASKODOX గమనించింది', Icons.notifications_active_rounded,
      AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.advance', 'pos.advance', 'Shop advance', 'షాప్ అడ్వాన్స్', Icons.savings_outlined, AskodoxLook.tilePine,
      tool: 'advance', perm: 'settings'),
  // Owner 2026-12-18: who accepts orders and the order alerts opened only from the order desk's menu.
  _SellerSpec('s.alerts', 'orders.alerts', 'Order alerts & staff', 'ఆర్డర్ అలర్ట్స్ & సిబ్బంది',
      Icons.notifications_active_rounded, AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.plans', 'pos.plans', 'Shop plans', 'షాప్ ప్లాన్‌లు', Icons.star_rounded,
      AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.reportset', 'reports.settings', 'Report settings', 'రిపోర్ట్ సెట్టింగ్స్', Icons.edit_calendar_rounded,
      AskodoxLook.adapt(const Color(0xFF4E3C2A)), who: 'owner'),
];

/// Seller pages that live inside the Items page now (see [askodoxSellerPages]).
const _mergedIntoItems = {'s.additem', 's.stock'};

/// Pages the hub has no fixed route for (staff inner pages): their own routes.
String _sellerRoute(String id, String page) => switch (page) {
      'staff.kiosk' => '/biz/$id/staff/kiosk',
      'staff.setup' => '/biz/$id/staff/setup',
      'staff.me' => '/biz/$id/staff/person/me',
      'staff.split' => '/biz/$id/staff/split',
      'biz.staff' => '/biz/$id/staff',
      // Owner 2026-12-18: the shop's own pages that had no tile ('pos.collect' -> /pos/<id>/collect).
      _ when page.startsWith('pos.') => '/pos/$id/${page.substring(4)}',
      _ => askodoxBizRoute(id, page),
    };

/// Any page of the My Business side by its own id (`s.yield`) in shop [businessId]: the chat opens every page (`/my-shop/s.yield`,
/// owner 2026-12-31: "item page ki taruvu" got the taps to it instead of the page). An id nobody has = the shop itself.
String askodoxSellerPageAddress(String businessId, String pageId) {
  for (final s in _sellerSpecs) {
    if (s.id == pageId) return _sellerRoute(businessId, s.page);
  }
  return '/pos/$businessId';
}

bool _anyOf(String? wanted, Set<String> have) =>
    wanted == null || wanted.split('|').any(have.contains);

/// Whether this person sees [spec] in a shop where their role is [role] (owner / manager / cashier ...).
bool _sees(_SellerSpec spec, String role, AskodoxJson business) {
  final owner = role == 'owner';
  switch (spec.who) {
    case 'owner':
      return owner;
    case 'self':
      return true;
    case 'staff':
      return !owner;
  }
  if (owner) return true;
  // Staff: the owner's ticks decide when the shop sends them (`tools`); older staff fall back to the role.
  final tools = business['tools'];
  if (tools is List) return spec.tool != null && _anyOf(spec.tool, {for (final t in tools) '$t'});
  final perms = (business['permissions'] as List?)?.map((e) => '$e').toSet() ?? const <String>{};
  return _anyOf(spec.perm ?? '-', perms);
}

/// The Seller side for shop [businessId]: its own tools -- for the owner every one, for staff only what the owner
/// gave them plus their OWN check in, attendance, tasks and month (a person can own a shop AND work in another one;
/// each shop shows that person's side of it). Phase 2 screens stay out; tables + kitchen only for a hotel.
///
/// [merged] false = "add an item" and "stock" stay pages of their own (a chip opens the step itself, not the Items page).
List<AskodoxLaunchPage> askodoxSellerPages(String businessId, AskodoxJson business, {bool merged = true}) {
  final food = askodoxBizKindOf(business) == AskodoxBizKind.food;
  final flows = askodoxKitFlows(business);
  final kitTools = askodoxKitTools(business);
  final forms = AskodoxShopForms.of(business);
  final role = '${business['my_role'] ?? business['role'] ?? ''}';
  final staff = role != 'owner';
  final marksOthers = (business['permissions'] as List? ?? const []).contains('members');
  final out = <AskodoxLaunchPage>[];
  // Owner 2026-11-26: Items list + Add an item + Stock & barcodes = ONE tile (the Items page holds the other two) --
  // but a person who is allowed Stock / Add and NOT the Items list keeps theirs.
  final menuSpec = _sellerSpecs.firstWhere((x) => x.id == 's.menu');
  final seesMenu = _sees(menuSpec, role, business);
  for (final s in _sellerSpecs) {
    if (s.food && !food) continue;
    if (s.flow != null && !flows.contains(s.flow)) continue;
    if (s.need == 'goods') {
      if (forms != null && !forms.goods) continue; // a salon or a doctor keeps no stock, orders none and takes none back
    } else if (s.need != null && kitTools != null && !kitTools.contains(s.need)) {
      continue;
    }
    if (merged && seesMenu && _mergedIntoItems.contains(s.id)) continue;
    // Who may not mark others has one page for their own attendance ("my check in / out"), not two (owner 2026-12-28).
    if (s.id == 's.attendance' && staff && !marksOthers) continue;
    final route = _sellerRoute(businessId, s.page);
    if (!askodoxRouteShownNow(route) || !_sees(s, role, business)) continue;
    // ONE name per shop page (owner 2026-11-24): a shop page is called what `shop_page_names.dart` calls it everywhere.
    final named = askodoxShopPageName(route);
    final en = named?.$1 ?? s.en, tel = named?.$2 ?? s.te;
    out.add(AskodoxLaunchPage(s.id, staff ? (s.staffEn ?? en) : en, staff ? (s.staffTe ?? tel) : tel, s.icon, s.color,
        route: route, perm: s.perm, foodOnly: s.food));
  }
  // The shop's payment sound on this phone: the owner, and staff the owner gave "Payment sound".
  final tools = business['tools'] is List ? business['tools'] as List : const ['payalerts'];
  if (!staff || _anyOf('payalerts', {for (final t in tools) '$t'})) {
    out.add(AskodoxLaunchPage('s.voice', 'Payment voice', 'పేమెంట్ వాయిస్', Icons.volume_up_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
        action: 'voice'));
  }
  return out;
}

/// The Seller screen as shipped (owner 2026-12-18): bill, counter bill and bill history first on their own (owner
/// 2026-12-16), check in for everyone, then one step group per job, its pages in the order the job is done. A group
/// keeps only the pages this person / this shop has (role, ticks, kind of business); one page left = that page alone.
AskodoxLaunchLayout askodoxSellerShippedLayout() => const AskodoxLaunchLayout([
      // Owner 2026-12-16: bill, counter bill and bill history first -- now the first three skills of the Shop agent.
      AskodoxLaunchEntry.folder('step.a.shop', '', [
        's.bill', 's.counter', 's.history', 's.menu', 's.additem', 's.sort', 's.prices', 's.stock', 's.expiry',
        's.purchases', 's.purchaseorders', 's.yield', 's.tables', 's.kitchen', 's.print', 's.qrcodes', 's.deskphone',
        's.bookings', 's.seats', 's.jobs', 's.monthly', 's.members', 's.school', 's.opkiosk', 's.op', 's.pharmacy',
        's.rx', 's.followups', 's.today', 's.details', 's.printer', 's.selfshop', 's.plans',
      ]),
      AskodoxLaunchEntry.folder('step.a.money', '', [
        's.qr', 's.voice', 's.collect', 's.dues', 's.day', 's.sales', 's.reports', 's.cashbook', 's.gst',
        's.reportset', 's.advance',
      ]),
      AskodoxLaunchEntry.folder('step.a.people', '', [
        's.checkin', 's.attendance', 's.tasks', 's.mymonth', 's.people', 's.attsetup', 's.kiosk', 's.salary',
        's.team', 's.split', 's.branches',
      ]),
      AskodoxLaunchEntry.folder('step.a.orders', '', ['s.orders', 's.send', 's.alerts', 's.returns', 's.bargains']),
      AskodoxLaunchEntry.folder('step.a.camera', '', ['s.camera']),
      AskodoxLaunchEntry.folder('step.a.marketing', '', ['s.link', 's.page', 's.customers', 's.crm', 's.post', 's.reels']),
      AskodoxLaunchEntry.folder('step.a.manager', '', ['s.brief', 's.noticed', 's.meeting', 's.mentor', 's.agentstudy']),
    ]);
