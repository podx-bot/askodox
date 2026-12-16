import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/askodox_release_phase.dart';
import '../business/presentation/biz_hub.dart' show AskodoxBizKind, askodoxBizKindOf, askodoxBizRoute, askodoxKitFlows, askodoxKitTools;
import '../pos/data/pos_repository.dart' show AskodoxJson;
import '../pos/domain/shop_page_names.dart';
import 'launcher_layout.dart';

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

  String label(bool te) => te ? this.te : en;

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

/// The default folders' names (the person renames them; the ids stay).
const askodoxLaunchFolderNames = <String, (String, String)>{
  'shops': ('Shops', 'షాప్‌లు'),
  'mine': ('My settings', 'నా సెట్టింగ్స్'),
  'money': ('Money books', 'డబ్బు లెక్కలు'),
  'hotel': ('Hotel', 'హోటల్'),
  'items': ('Items', 'ఐటమ్స్'),
  'shopset': ('Shop settings', 'షాప్ సెట్టింగ్స్'),
  'staff': ('Staff', 'సిబ్బంది'),
};

String askodoxLaunchFolderName(String id, bool te) {
  final n = askodoxLaunchFolderNames[id];
  return n == null ? (te ? 'ఫోల్డర్' : 'Folder') : (te ? n.$2 : n.$1);
}

// ------------------------------------------------------------------------------------------------ Buyer (కొను)

/// The Buyer side: the person's own money, bills, orders from shops and shops they follow. History lives in the ☰ menu;
/// Home, Live Work and Ask are on the bottom bar, the bell on the header -- never repeated here.
const askodoxBuyerPages = <AskodoxLaunchPage>[
  // Owner 2026-11-23: one accounts page (ON / OFF per account for "My own"; "Account names" merged in; QR one tap in).
  AskodoxLaunchPage('b.qr', 'My QR / accounts', 'నా QR / ఖాతాలు', Icons.qr_code_2_rounded, Color(0xFF2B1A0B),
      route: '/me/payments/phone?open=accounts'),
  AskodoxLaunchPage('b.voice', 'Payment voice', 'పేమెంట్ వాయిస్', Icons.volume_up_rounded, Color(0xFF297F74),
      action: 'voice'),
  AskodoxLaunchPage('b.bills', 'My bills', 'నా బిల్లులు', Icons.receipt_long_rounded, Color(0xFFCA4816), route: '/me/bills'),
  AskodoxLaunchPage('b.returns', 'My returns', 'నా రిటర్న్స్', Icons.assignment_return_rounded, AskodoxLook.accentText,
      route: '/me/returns'),
  AskodoxLaunchPage('b.dues', 'Coming up', 'కట్టాల్సినవి', Icons.event_note_rounded, Color(0xFFC15315), route: '/me/dues'),
  AskodoxLaunchPage('b.ordercode', 'Order by code / QR', 'కోడ్ / QR ఆర్డర్', Icons.qr_code_scanner_rounded, Color(0xFF0F5E63),
      route: '/order-desk/enter', keyName: 'askodoxShoppingOrderCode'),
  AskodoxLaunchPage('b.updates', 'My orders & updates', 'నా ఆర్డర్లు', Icons.local_shipping_outlined, Color(0xFF0F5E63),
      route: '/updates'),
  // Business Kit (owner 2026-11-24): what I booked, gave for repair / stitching, pay monthly; and photo try-on.
  AskodoxLaunchPage('b.bookings', 'My bookings', 'నా బుకింగ్స్', Icons.event_available_rounded, Color(0xFF297F74),
      route: '/me/bookings'),
  AskodoxLaunchPage('b.tickets', 'My tickets', 'నా టికెట్లు', Icons.confirmation_number_rounded, AskodoxLook.accentText,
      route: '/me/tickets'),
  AskodoxLaunchPage('b.jobs', 'My repairs & orders', 'నా రిపేర్లు & ఆర్డర్లు', Icons.build_circle_rounded, Color(0xFFCA4816),
      route: '/me/jobs'),
  // The person's own delivery work for every shop they work for (colour, offers, the job, money).
  AskodoxLaunchPage('b.deliveries', 'My delivery work', 'నా డెలివరీ పని', Icons.delivery_dining_rounded, Color(0xFFCA4816),
      route: '/me/deliveries'),
  AskodoxLaunchPage('b.work', 'I want work', 'నేను పని చేస్తా', Icons.engineering_rounded, Color(0xFF297F74),
      route: '/me/work'),
  AskodoxLaunchPage('b.hire', 'Hire a worker', 'పని వాళ్ళు కావాలి', Icons.person_search_rounded, Color(0xFF0F5E63),
      route: '/hire'),
  AskodoxLaunchPage('b.monthly', 'My monthly plans', 'నా నెలవారీ', Icons.event_repeat_rounded, Color(0xFF0F5E63),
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
  AskodoxLaunchPage('b.following', 'Shops I follow', 'ఫాలో షాప్‌లు', Icons.favorite_rounded, Color(0xFFCF2A17),
      route: '/me/following', keyName: 'askodoxShoppingFollowing'),
  AskodoxLaunchPage('b.shopfeed', 'Shop updates', 'షాప్ అప్‌డేట్స్', Icons.newspaper_rounded, Color(0xFF0F5E63),
      route: '/me/shop-feed'),
  // Owner 2026-12-11: a paper's due date from its photo, and one cart from many shops.
  AskodoxLaunchPage('b.duephoto', 'Due reminders (photo)', 'గడువు గుర్తులు (ఫోటో)', Icons.alarm_add, AskodoxLook.warnStrong,
      route: '/me/due-reminders'),
  AskodoxLaunchPage('b.cart', 'My cart', 'నా కార్ట్', Icons.shopping_basket_outlined, AskodoxLook.accentText, route: '/cart'),
  AskodoxLaunchPage('b.apps', 'Apps that are read', 'ఏ యాప్స్ చదవాలి', Icons.apps_rounded, Color(0xFF0F5E63),
      route: '/me/payments/phone?open=apps'),
  AskodoxLaunchPage('b.language', 'Voice & language', 'భాష & వాయిస్', Icons.record_voice_over_outlined, Color(0xFF0F5E63),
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
  AskodoxLaunchPage('b.meeting', 'Today\'s meeting', 'ఈ రోజు Meeting', Icons.groups_2_rounded, AskodoxLook.accentText,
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
const askodoxBothSectionIds = {'s.bill', 's.counter', 's.history'};

/// The pages of one section: `money` (the Money tab) or `side` (the కొను / అమ్ము page).
List<AskodoxLaunchPage> askodoxPagesFor(List<AskodoxLaunchPage> pages, String section) => [
      for (final p in pages)
        if (askodoxBothSectionIds.contains(p.id) || askodoxMoneySectionIds.contains(p.id) == (section == 'money')) p
    ];

/// Every page on its own (no folders): the person makes their own.
AskodoxLaunchLayout askodoxBuyerShippedLayout() =>
    AskodoxLaunchLayout([for (final p in askodoxBuyerPages) AskodoxLaunchEntry.page(p.id)]);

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

const _sellerSpecs = <_SellerSpec>[
  _SellerSpec('s.bill', 'money.bill', 'Make a bill', 'బిల్లు చేయి', Icons.calculate_rounded, Color(0xFF2B823E),
      tool: 'sale', perm: 'sell'),
  // Owner 2026-12-16: bill, counter bill and bill history stand together, first.
  _SellerSpec('s.counter', 'money.counter', 'Counter bill', 'కౌంటర్ బిల్లు', Icons.point_of_sale_rounded,
      Color(0xFF463626), tool: 'sale', perm: 'sell'),
  _SellerSpec('s.history', 'money.history', 'Bill history', 'బిల్లుల చరిత్ర', Icons.history_rounded, Color(0xFF0F5E63),
      tool: 'bills', perm: 'sell|return|cancel|reports'),
  _SellerSpec('s.orders', 'orders.incoming', 'Incoming orders', 'వచ్చిన ఆర్డర్లు', Icons.inbox_rounded, Color(0xFF0F5E63),
      tool: 'desk', perm: 'tables|kitchen|sell|deliver'),
  // Business Kit ways 3-5 (owner 2026-11-24): only for shops that work that way.
  // Owner plan 2026-11-24 step 1: one line -> job card -> who goes (free first) -> answers -> give.
  _SellerSpec('s.send', 'orders.send', 'Send delivery', 'డెలివరీ పంపు', Icons.delivery_dining_rounded, Color(0xFFCA4816),
      tool: 'desk|sale', perm: 'sell'),
  // Owner plan 2026-11-24 steps 3-6: workers under this business (GST / Udyam to find new ones), orders, postings.
  _SellerSpec('s.team', 'orders.team', 'Workers & team', 'పని వాళ్ళు & టీమ్', Icons.groups_rounded, Color(0xFF297F74),
      who: 'owner'),
  // Owner 2026-11-24: owners with more than one branch link them -- shared delivery pool + all-branches today.
  _SellerSpec('s.branches', 'orders.branches', 'All my branches', 'నా అన్ని శాఖలు', Icons.account_tree_rounded,
      Color(0xFF0F5E63), who: 'owner'),
  // Owner 2026-12-04: the shop's agents (accounts, stock, marketing, orders, staff) report and ask one yes / no each.
  _SellerSpec('s.meeting', 'orders.meeting', 'Today\'s meeting', 'ఈ రోజు Meeting', Icons.groups_2_rounded,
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
  _SellerSpec('s.camstudy', 'orders.camstudy', 'Camera setup', 'కెమెరా సెటప్', Icons.videocam_rounded,
      AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.shopcams', 'orders.shopcams', 'Shop cameras · AI', 'షాప్ కెమెరాలు · AI', Icons.camera_outdoor_rounded,
      AskodoxLook.accentText, who: 'owner'),
  _SellerSpec('s.bookings', 'orders.bookings', 'Bookings', 'బుకింగ్స్', Icons.event_available_rounded, Color(0xFF297F74),
      tool: 'customers|sale', perm: 'customers', flow: '3'),
  _SellerSpec('s.seats', 'orders.seats', 'Seats & tickets', 'సీట్లు & టికెట్లు', Icons.event_seat_rounded,
      AskodoxLook.accentText, tool: 'customers|sale', perm: 'customers', flow: '8'),
  _SellerSpec('s.jobs', 'orders.jobs', 'Job cards', 'జాబ్ కార్డ్స్', Icons.build_circle_rounded, Color(0xFFCA4816),
      tool: 'customers|sale', perm: 'customers', flow: '4'),
  _SellerSpec('s.monthly', 'money.monthly', 'Monthly members', 'నెలవారీ సభ్యులు', Icons.event_repeat_rounded,
      Color(0xFF0F5E63), tool: 'customers|sale', perm: 'customers', flow: '5'),
  _SellerSpec('s.yield', 'money.yield', 'Yield & rates', 'యీల్డ్ & రేట్లు', Icons.balance_rounded, AskodoxLook.accentText,
      tool: 'suppliers', perm: 'purchases', need: 'yield'),
  _SellerSpec('s.op', 'orders.op', 'OP & doctors', 'OP & డాక్టర్లు', Icons.local_hospital_rounded, AskodoxLook.accentText,
      tool: 'customers|sale', perm: 'customers', flow: '9'),
  _SellerSpec('s.kiosk', 'orders.kiosk', 'Entrance tab', 'ఎంట్రన్స్ టాబ్', Icons.tablet_mac_rounded, AskodoxLook.accentText,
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
  _SellerSpec('s.dues', 'money.dues', 'Dues', 'బాకీలు', Icons.menu_book_rounded, Color(0xFFCA4816),
      tool: 'dues|customers', perm: 'customers|sell'),
  _SellerSpec('s.qr', 'money.accounts', 'My QR / accounts', 'నా QR / ఖాతాలు', Icons.qr_code_2_rounded, Color(0xFF2B1A0B),
      who: 'owner'),
  _SellerSpec('s.sales', 'money.sales', 'Sales', 'అమ్మకాలు', Icons.trending_up_rounded, Color(0xFF0F5E63),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.reports', 'reports', 'Reports', 'రిపోర్ట్స్', Icons.bar_chart_rounded, Color(0xFF0F5E63),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.cashbook', 'money.cashbook', 'Cashbook', 'క్యాష్‌బుక్', Icons.import_contacts_rounded, Color(0xFF0F5E63),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.day', 'money.day', 'Close the day', 'రోజు ముగింపు', Icons.nightlight_round, Color(0xFF2B1A0B),
      tool: 'day', perm: 'day_close'),
  _SellerSpec('s.gst', 'money.gst', 'GST report', 'GST రిపోర్ట్', Icons.description_rounded, Color(0xFFCF4017),
      tool: 'gst', perm: 'reports'),
  _SellerSpec('s.purchases', 'money.purchases', 'Purchases', 'కొనుగోళ్లు', Icons.local_shipping_rounded, Color(0xFFC15315),
      tool: 'suppliers', perm: 'purchases'),
  _SellerSpec('s.tables', 'orders.tables', 'Tables', 'టేబుల్స్', Icons.table_restaurant_rounded, Color(0xFF297F74),
      tool: 'tables|desk', perm: 'tables', food: true),
  _SellerSpec('s.kitchen', 'orders.kitchen', 'Kitchen (KOT)', 'వంటగది KOT', Icons.soup_kitchen_rounded, Color(0xFFCF1750),
      tool: 'kitchen|desk', perm: 'kitchen', food: true),
  _SellerSpec('s.menu', 'menu', 'Items list', 'ఐటమ్స్ లిస్ట్', Icons.list_alt_rounded, Color(0xFFCA4816),
      tool: 'items', perm: 'products|sell'),
  _SellerSpec('s.additem', 'menu.add', 'Add an item', 'ఐటమ్ చేర్చు', Icons.add_box_rounded, Color(0xFF2B823E),
      tool: 'items', perm: 'products'),
  _SellerSpec('s.sort', 'menu.sort', 'Sort with AI', 'AI తో సర్దు', Icons.auto_fix_high_rounded, Color(0xFF0F5E63),
      tool: 'items', perm: 'products'),
  _SellerSpec('s.stock', 'menu.stock', 'Stock & barcodes', 'స్టాక్ & బార్‌కోడ్', Icons.qr_code_rounded, Color(0xFF463626),
      tool: 'stock', perm: 'stock'),
  _SellerSpec('s.checkin', 'staff.checkin', 'Check in / out', 'హాజరు వేయి', Icons.fingerprint_rounded, Color(0xFF0F5E63),
      who: 'self', staffEn: 'My check in / out', staffTe: 'నా హాజరు వేయి'),
  _SellerSpec('s.attendance', 'staff.attendance', "Today's attendance", 'ఈ రోజు హాజరు', Icons.how_to_reg_rounded,
      Color(0xFF2B823E), who: 'self', staffEn: 'My attendance today', staffTe: 'నా ఈ రోజు హాజరు'),
  _SellerSpec('s.mymonth', 'staff.me', 'My month & salary', 'నా నెల హాజరు & జీతం', Icons.calendar_month_rounded,
      Color(0xFF27815C), who: 'staff'),
  _SellerSpec('s.tasks', 'staff.tasks', 'Tasks', 'పనులు', Icons.checklist_rounded, Color(0xFF0F5E63),
      who: 'self', staffEn: 'My tasks', staffTe: 'నా పనులు'),
  _SellerSpec('s.salary', 'staff.salary', 'Salary & advance', 'జీతాలు & అడ్వాన్స్', Icons.payments_rounded, Color(0xFF27815C),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.post', 'customers.post', "Today's post", 'ఈ రోజు పోస్ట్', Icons.campaign_rounded, Color(0xFFCA4816),
      who: 'owner'),
  _SellerSpec('s.page', 'customers.page', 'Shop page & reviews', 'షాప్ పేజీ & రివ్యూలు', Icons.star_rounded, Color(0xFFCF1750),
      who: 'owner'),
  // Owner 2026-11-22: askodox.com/s/<name> -- menu, WhatsApp order, call, map, own UPI (made in 3 steps).
  _SellerSpec('s.link', 'customers.link', 'My shop link', 'నా షాప్ లింక్', Icons.link_rounded, Color(0xFF2A8450), who: 'owner'),
  _SellerSpec('s.customers', 'customers.list', 'Customer list', 'కస్టమర్ల లిస్ట్', Icons.contacts_rounded, Color(0xFF0F5E63),
      tool: 'customers', perm: 'customers'),
  _SellerSpec('s.crm', 'customers.crm', 'Enquiries', 'ఎంక్వైరీలు', Icons.forum_rounded, Color(0xFF0F5E63),
      tool: 'crm', perm: 'crm'),
  // Owner 2026-11-24: "Who accepts & alerts" is part of Staff & roles now (one page; its order-alert steps open there).
  _SellerSpec('s.qrcodes', 'orders.qr', 'QR codes', 'QR కోడ్‌లు', Icons.qr_code_2_rounded, Color(0xFF463626), who: 'owner'),
  _SellerSpec('s.kiosk', 'staff.kiosk', 'Shop phone attendance', 'షాప్ ఫోన్ హాజరు', Icons.phone_android_rounded,
      Color(0xFF297F74), tool: 'staff', perm: 'members'),
  _SellerSpec('s.people', 'staff.people', 'Staff & roles', 'సిబ్బంది & పాత్రలు', Icons.groups_rounded, Color(0xFF0F5E63),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.attsetup', 'staff.setup', 'Attendance setup', 'హాజరు సెటప్', Icons.schedule_rounded, Color(0xFF4E3C2A),
      tool: 'staff', perm: 'members'),
  _SellerSpec('s.details', 'settings.details', 'Business details', 'బిజినెస్ వివరాలు', Icons.apartment_rounded,
      Color(0xFF4E3C2A), who: 'owner'),
  _SellerSpec('s.printer', 'settings.printer', 'Printer', 'ప్రింటర్', Icons.print_rounded, Color(0xFF297F74),
      tool: 'printer', perm: 'settings'),
  _SellerSpec('s.selfshop', 'settings.selfshop', 'Self-shopping', 'సెల్ఫ్ షాపింగ్', Icons.shopping_cart_rounded,
      Color(0xFF2B823E), tool: 'selfshop', perm: 'settings', need: 'selfshop'),
  // Owner 2026-11-24: the "AI agents" page was unclear -- asking / doing things by voice lives in the guide + chat.
  _SellerSpec('s.reportset', 'reports.settings', 'Report settings', 'రిపోర్ట్ సెట్టింగ్స్', Icons.edit_calendar_rounded,
      Color(0xFF4E3C2A), who: 'owner'),
];

/// Seller pages that live inside the Items page now (see [askodoxSellerPages]).
const _mergedIntoItems = {'s.additem', 's.stock'};

/// Pages the hub has no fixed route for (staff inner pages): their own routes.
String _sellerRoute(String id, String page) => switch (page) {
      'staff.kiosk' => '/biz/$id/staff/kiosk',
      'staff.setup' => '/biz/$id/staff/setup',
      'staff.me' => '/biz/$id/staff/person/me',
      _ => askodoxBizRoute(id, page),
    };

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
List<AskodoxLaunchPage> askodoxSellerPages(String businessId, AskodoxJson business) {
  final food = askodoxBizKindOf(business) == AskodoxBizKind.food;
  final flows = askodoxKitFlows(business);
  final kitTools = askodoxKitTools(business);
  final role = '${business['my_role'] ?? business['role'] ?? ''}';
  final staff = role != 'owner';
  final out = <AskodoxLaunchPage>[];
  // Owner 2026-11-26: Items list + Add an item + Stock & barcodes = ONE tile (the Items page holds the other two) --
  // but a person who is allowed Stock / Add and NOT the Items list keeps theirs.
  final menuSpec = _sellerSpecs.firstWhere((x) => x.id == 's.menu');
  final seesMenu = _sees(menuSpec, role, business);
  for (final s in _sellerSpecs) {
    if (s.food && !food) continue;
    if (s.flow != null && !flows.contains(s.flow)) continue;
    if (s.need != null && kitTools != null && !kitTools.contains(s.need)) continue;
    if (seesMenu && _mergedIntoItems.contains(s.id)) continue;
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
    out.add(const AskodoxLaunchPage('s.voice', 'Payment voice', 'పేమెంట్ వాయిస్', Icons.volume_up_rounded, Color(0xFF297F74),
        action: 'voice'));
  }
  return out;
}

/// Every page on its own (no folders): the person makes their own.
AskodoxLaunchLayout askodoxSellerShippedLayout() => const AskodoxLaunchLayout([
      AskodoxLaunchEntry.page('s.bill'),
      AskodoxLaunchEntry.page('s.counter'),
      AskodoxLaunchEntry.page('s.history'),
      AskodoxLaunchEntry.page('s.orders'),
      AskodoxLaunchEntry.page('s.send'),
      AskodoxLaunchEntry.page('s.team'),
      AskodoxLaunchEntry.page('s.branches'),
      AskodoxLaunchEntry.page('s.meeting'),
      AskodoxLaunchEntry.page('s.mentor'),
      AskodoxLaunchEntry.page('s.reels'),
      AskodoxLaunchEntry.page('s.agentstudy'),
      AskodoxLaunchEntry.page('s.deskphone'),
      AskodoxLaunchEntry.page('s.camstudy'),
      AskodoxLaunchEntry.page('s.shopcams'),
      AskodoxLaunchEntry.page('s.bookings'),
      AskodoxLaunchEntry.page('s.seats'),
      AskodoxLaunchEntry.page('s.jobs'),
      AskodoxLaunchEntry.page('s.monthly'),
      AskodoxLaunchEntry.page('s.op'),
      AskodoxLaunchEntry.page('s.kiosk'),
      AskodoxLaunchEntry.page('s.pharmacy'),
      AskodoxLaunchEntry.page('s.rx'),
      AskodoxLaunchEntry.page('s.print'),
      AskodoxLaunchEntry.page('s.followups'),
      AskodoxLaunchEntry.page('s.members'),
      AskodoxLaunchEntry.page('s.school'),
      AskodoxLaunchEntry.page('s.yield'),
      AskodoxLaunchEntry.page('s.checkin'),
      AskodoxLaunchEntry.page('s.attendance'),
      AskodoxLaunchEntry.page('s.mymonth'),
      AskodoxLaunchEntry.page('s.dues'),
      AskodoxLaunchEntry.page('s.qr'),
      AskodoxLaunchEntry.page('s.link'),
      AskodoxLaunchEntry.page('s.voice'),
      AskodoxLaunchEntry.page('s.sales'),
      AskodoxLaunchEntry.page('s.reports'),
      AskodoxLaunchEntry.page('s.tables'),
      AskodoxLaunchEntry.page('s.kitchen'),
      AskodoxLaunchEntry.page('s.menu'),
      AskodoxLaunchEntry.page('s.tasks'),
      AskodoxLaunchEntry.page('s.customers'),
      AskodoxLaunchEntry.page('s.crm'),
      AskodoxLaunchEntry.page('s.cashbook'),
      AskodoxLaunchEntry.page('s.day'),
      AskodoxLaunchEntry.page('s.gst'),
      AskodoxLaunchEntry.page('s.purchases'),
      AskodoxLaunchEntry.page('s.sort'),
      AskodoxLaunchEntry.page('s.salary'),
      AskodoxLaunchEntry.page('s.people'),
      AskodoxLaunchEntry.page('s.kiosk'),
      AskodoxLaunchEntry.page('s.attsetup'),
      AskodoxLaunchEntry.page('s.post'),
      AskodoxLaunchEntry.page('s.page'),
      AskodoxLaunchEntry.page('s.orderalerts'),
      AskodoxLaunchEntry.page('s.qrcodes'),
      AskodoxLaunchEntry.page('s.details'),
      AskodoxLaunchEntry.page('s.printer'),
      AskodoxLaunchEntry.page('s.selfshop'),
      AskodoxLaunchEntry.page('s.agents'),
      AskodoxLaunchEntry.page('s.reportset'),
    ]);
