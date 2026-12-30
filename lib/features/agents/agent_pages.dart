import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../money_home/money_home_pages.dart' show AskodoxLaunchPage, askodoxEarnPageIds, askodoxEarnPages;

/// ONE SETUP (owner 2026-12-22, docs/designs/one-setup/): every page has exactly one home. Work pages live under the
/// agent button in the Home chat box; set-once pages live in Settings; the ☰ menu holds no page at all.
///
/// This file is DATA: which page belongs to which agent. Whether THIS person / THIS shop has the page is still decided by
/// `askodoxBuyerPages` / `askodoxSellerPages` (role, staff ticks, kind of business). A new page = its id in one list here
/// (`test/features/agents/agent_pages_test.dart` fails when a page has no home, or two).
const askodoxAutoAgent = 'auto';

/// One agent on the button. Ids = the server's groups (`chat_actions.AGENT_GROUPS`).
class AskodoxAgent {
  const AskodoxAgent(this.id, this.name, this.line, this.icon);
  final String id;

  /// Its name and one short line, in the screen's language (literals, so `tool/app_words.py` finds them).
  final String Function(bool te) name, line;
  final IconData icon;
}

final _auto = AskodoxAgent(askodoxAutoAgent, (te) => askodoxWords(te, 'ఆటో', 'Auto'),
      (te) => askodoxWords(te, 'చెబితే నేనే ఎంచుకుంటా', 'Just say it, I choose'), Icons.auto_awesome_rounded);

final _seller = <AskodoxAgent>[
  _auto,
  AskodoxAgent('shop', (te) => askodoxWords(te, 'షాప్', 'Shop'),
      (te) => askodoxWords(te, 'బిల్లు, ఐటమ్స్, స్టాక్', 'Bills, items, stock'), Icons.storefront_rounded),
  AskodoxAgent('money', (te) => askodoxWords(te, 'డబ్బు', 'Money'),
      (te) => askodoxWords(te, 'బాకీలు, అమ్మకం, GST', 'Dues, sales, GST'), Icons.account_balance_wallet_outlined),
  AskodoxAgent('orders', (te) => askodoxWords(te, 'ఆర్డర్ & డెలివరీ', 'Orders & delivery'),
      (te) => askodoxWords(te, 'ఆర్డర్లు, రిటర్న్స్', 'Orders, returns'), Icons.local_shipping_outlined),
  AskodoxAgent('people', (te) => askodoxWords(te, 'స్టాఫ్ & జాబ్స్', 'Staff & jobs'),
      (te) => askodoxWords(te, 'హాజరు, జీతాలు', 'Attendance, salary'), Icons.groups_rounded),
  AskodoxAgent('camera', (te) => askodoxWords(te, 'కెమెరా', 'Camera'),
      (te) => askodoxWords(te, 'షాప్ కెమెరాలు', 'Shop cameras'), Icons.videocam_rounded),
  AskodoxAgent('marketing', (te) => askodoxWords(te, 'మార్కెటింగ్', 'Marketing'),
      (te) => askodoxWords(te, 'పోస్ట్, రీల్స్, కస్టమర్లు', 'Posts, reels, customers'), Icons.campaign_rounded),
  AskodoxAgent('manager', (te) => askodoxWords(te, 'మేనేజర్', 'Manager'),
      (te) => askodoxWords(te, 'ఈ రోజు పనులు', "Today's work"), Icons.checklist_rounded),
];

final _buyer = <AskodoxAgent>[
  _auto,
  AskodoxAgent('me', (te) => askodoxWords(te, 'నేను', 'Me'),
      (te) => askodoxWords(te, 'ఇల్లు, ఆరోగ్యం, హక్కులు', 'Home, health, rights'), Icons.person_outline_rounded),
  AskodoxAgent('money', (te) => askodoxWords(te, 'డబ్బు', 'Money'),
      (te) => askodoxWords(te, 'బిల్లులు, కట్టాల్సినవి', 'Bills, what is due'), Icons.account_balance_wallet_outlined),
  AskodoxAgent('orders', (te) => askodoxWords(te, 'ఆర్డర్ & డెలివరీ', 'Orders & delivery'),
      (te) => askodoxWords(te, 'షాపులు, ఆర్డర్లు, బుకింగ్స్', 'Shops, orders, bookings'), Icons.local_shipping_outlined),
  AskodoxAgent('people', (te) => askodoxWords(te, 'పని & జాబ్స్', 'Work & jobs'),
      (te) => askodoxWords(te, 'పని కావాలా, మనుషులు కావాలా', 'Find work, hire people'), Icons.engineering_rounded),
  AskodoxAgent('camera', (te) => askodoxWords(te, 'కెమెరా', 'Camera'),
      (te) => askodoxWords(te, 'కెమెరాతో పనులు', 'Camera jobs'), Icons.videocam_rounded),
  AskodoxAgent('marketing', (te) => askodoxWords(te, 'మార్కెటింగ్', 'Marketing'),
      (te) => askodoxWords(te, 'రీల్స్, పోస్ట్‌లు', 'Reels, posts'), Icons.campaign_rounded),
  AskodoxAgent('manager', (te) => askodoxWords(te, 'మేనేజర్', 'Manager'),
      (te) => askodoxWords(te, 'ఈ రోజు పనులు', "Today's work"), Icons.checklist_rounded),
];

List<AskodoxAgent> askodoxAgentsFor({required bool seller}) => seller ? _seller : _buyer;

/// The agent with this id on this side; an id the side does not have = Auto.
AskodoxAgent askodoxAgentById(String id, {required bool seller}) =>
    askodoxAgentsFor(seller: seller).firstWhere((a) => a.id == id, orElse: () => _auto);

/// A named part of an agent's pages. Order (owner 2026-12-26): what is needed first and most often comes first -- daily,
/// then weekly, then once. Groups only some kinds of shop have (tables, bookings, hospital) stand right after the bills.
class AskodoxAgentSection {
  const AskodoxAgentSection(this.title, this.pages);
  final String Function(bool te) title;
  final List<String> pages;
}

final _sellerSections = <String, List<AskodoxAgentSection>>{
  'shop': [
    AskodoxAgentSection((te) => askodoxWords(te, 'బిల్లు', 'Bills'), ['s.bill', 's.counter', 's.history']),
    AskodoxAgentSection((te) => askodoxWords(te, 'టేబుల్స్ & వంటగది', 'Tables & kitchen'), ['s.tables', 's.kitchen']),
    AskodoxAgentSection((te) => askodoxWords(te, 'బుకింగ్స్ & సభ్యులు', 'Bookings & members'), ['s.bookings', 's.seats', 's.jobs', 's.monthly', 's.members', 's.school', 's.followups']),
    AskodoxAgentSection((te) => askodoxWords(te, 'హాస్పిటల్ & మెడికల్', 'Hospital & medical'), ['s.op', 's.pharmacy', 's.rx', 's.opkiosk']),
    AskodoxAgentSection((te) => askodoxWords(te, 'ఐటమ్స్ & స్టాక్', 'Items & stock'), ['s.menu', 's.additem', 's.prices', 's.stock', 's.expiry', 's.sort']),
    AskodoxAgentSection((te) => askodoxWords(te, 'కొనుగోళ్లు', 'Buying stock'), ['s.purchases', 's.yield', 's.purchaseorders']),
    AskodoxAgentSection((te) => askodoxWords(te, 'షాప్‌లో పెట్టేవి', 'Things kept in the shop'), ['s.qrcodes', 's.deskphone', 's.print']),
  ],
  'money': [
    AskodoxAgentSection((te) => askodoxWords(te, 'వసూలు', 'Collect'), ['s.dues', 's.collect', 's.qr', 's.advance']),
    AskodoxAgentSection((te) => askodoxWords(te, 'లెక్కలు', 'Accounts'), ['s.payments', 's.day', 's.sales', 's.cashbook', 's.reports', 's.gst']),
    // Owner 2026-12-30: a supplier's bill he gave the chat to keep stood only on the Me side, and he works on this one.
    AskodoxAgentSection((te) => askodoxWords(te, 'నేను కట్టాల్సినవి', 'What I have to pay'), ['s.topay']),
  ],
  'orders': [
    AskodoxAgentSection((te) => askodoxWords(te, 'ఆర్డర్లు', 'Orders'), ['s.orders', 's.send', 's.bargains', 's.returns', 's.recharge']),
  ],
  'people': [
    AskodoxAgentSection((te) => askodoxWords(te, 'నా పని', 'My own work'), ['s.checkin', 's.tasks', 's.mymonth']),
    AskodoxAgentSection((te) => askodoxWords(te, 'సిబ్బంది', 'Staff'), ['s.attendance', 's.salary', 's.split', 's.people', 's.team', 's.kiosk', 's.branches']),
    // Owner 2026-12-29: who earns is on the business side, who spends is on Me -- these three stood on Me.
    AskodoxAgentSection((te) => askodoxWords(te, 'నా సంపాదన పనులు', 'Work I earn from'), askodoxEarnPageIds),
  ],
  'camera': [
    AskodoxAgentSection((te) => askodoxWords(te, 'కెమెరాలు', 'Cameras'), ['s.camera']),
  ],
  'marketing': [
    AskodoxAgentSection((te) => askodoxWords(te, 'కస్టమర్లు', 'Customers'), ['s.notice', 's.crm', 's.customers']),
    AskodoxAgentSection((te) => askodoxWords(te, 'షాప్ పేరు పెంచడం', 'Grow the shop'), ['s.post', 's.link', 's.reels', 's.page']),
  ],
  'manager': [
    AskodoxAgentSection((te) => askodoxWords(te, 'ఈ రోజు', 'Today'), ['s.brief', 's.noticed', 's.today', 's.meeting', 's.mentor', 's.agentstudy']),
  ],
};

final _buyerSections = <String, List<AskodoxAgentSection>>{
  'me': [
    AskodoxAgentSection((te) => askodoxWords(te, 'ఇల్లు & ఆరోగ్యం', 'Home & health'), ['b.myhome', 'b.kitchen', 'b.health', 'b.measures', 'b.buddy']),
    AskodoxAgentSection((te) => askodoxWords(te, 'సలహా & సహాయం', 'Advice & help'), ['b.solutions', 'b.rights', 'b.moneystudy', 'b.story']),
  ],
  'money': [
    AskodoxAgentSection((te) => askodoxWords(te, 'నా డబ్బు', 'My money'), ['b.payments', 'b.dues', 'b.bills', 'b.qr']),
    AskodoxAgentSection((te) => askodoxWords(te, 'గుర్తులు & దాచినవి', 'Reminders & saved items'), ['b.duephoto', 'b.vault', 'b.advances']),
  ],
  'orders': [
    AskodoxAgentSection((te) => askodoxWords(te, 'కొనడం', 'Buying'), ['b.updates', 'b.directory', 'b.ordercode', 'b.cart', 'b.returns', 'b.prescription', 'b.following', 'b.shopfeed', 'b.groupbuy', 'b.posts']),
    AskodoxAgentSection((te) => askodoxWords(te, 'బుకింగ్స్', 'Bookings'), ['b.bookings', 'b.tickets', 'b.jobs', 'b.monthly', 'b.memberships', 'b.followups']),
  ],
  'people': [
    AskodoxAgentSection((te) => askodoxWords(te, 'పని', 'Work'), ['b.hire']),
  ],
  'camera': [
    AskodoxAgentSection((te) => askodoxWords(te, 'కెమెరాతో', 'With the camera'), ['b.cameraai', 'b.creatorcam']),
  ],
  'marketing': [
    AskodoxAgentSection((te) => askodoxWords(te, 'నా పోస్ట్‌లు', 'My posts'), ['b.reels', 'b.myposts', 'b.notice']),
  ],
  'manager': [
    AskodoxAgentSection((te) => askodoxWords(te, 'ఈ రోజు', 'Today'), ['b.meeting', 'b.mentor', 'b.skills']),
  ],
};

/// Agents that ARE one page (owner 2026-12-25): the page opens at once, never a list with one button.
const askodoxOnePageAgents = {'s.camera'};

List<AskodoxAgentSection> askodoxAgentSections(String agent, {required bool seller}) =>
    (seller ? _sellerSections : _buyerSections)[agent] ?? const [];

/// Pages set once and left alone: their one home is Settings (`/me/setup`), in this order.
const askodoxSellerSetupIds = ['s.details', 's.alerts', 's.printer', 's.attsetup', 's.reportset', 's.plans', 's.selfshop', 's.voice'];
const askodoxBuyerSetupIds = ['b.voice', 'b.apps', 'b.language'];

/// Pages that were only a card or a row on the old grids / old ☰ menu; here they are pages like any other.
/// [shop] = the shop in view (null = the person's own side).
List<AskodoxLaunchPage> askodoxAgentExtraPages({String? shop, bool rechargeWork = false, bool owner = true}) => shop == null
    ? [
        AskodoxLaunchPage('b.payments', 'All my payments', 'నా పేమెంట్లు అన్నీ', Icons.payments_outlined, AskodoxLook.accentText,
            route: '/money?owner=me&lock=1'),
        AskodoxLaunchPage('b.notice', 'Send a notification', 'నోటిఫికేషన్ పంపండి', Icons.campaign_rounded, AskodoxLook.accentText,
            route: '/notices/new'),
      ]
    : [
        AskodoxLaunchPage('s.payments', 'All shop payments', 'షాప్ పేమెంట్లు అన్నీ', Icons.payments_outlined, AskodoxLook.accentText,
            route: '/money?owner=$shop&lock=1'),
        if (owner)
          AskodoxLaunchPage('s.notice', 'Send an offer', 'ఆఫర్ అందరికీ పంపు', Icons.campaign_rounded, AskodoxLook.accentText,
              route: '/notices/new?shop=$shop'),
        AskodoxLaunchPage('s.topay', 'Due reminders', 'గడువు గుర్తులు', Icons.alarm_add, AskodoxLook.warnStrong,
            route: '/me/due-reminders'),
        ...askodoxEarnPages,
        if (rechargeWork)
          AskodoxLaunchPage('s.recharge', 'Recharge requests', 'రీఛార్జ్ రిక్వెస్ట్‌లు', Icons.phone_android_rounded,
              AskodoxLook.accentText,
              route: '/services/shop'),
      ];

/// The sections of [agent] with the pages this person really has; a section with none is left out.
List<(AskodoxAgentSection, List<AskodoxLaunchPage>)> askodoxAgentView(String agent, List<AskodoxLaunchPage> have,
    {required bool seller}) {
  final byId = {for (final p in have) p.id: p};
  return [
    for (final s in askodoxAgentSections(agent, seller: seller))
      if ([for (final id in s.pages) if (byId[id] != null) byId[id]!] case final pages when pages.isNotEmpty) (s, pages),
  ];
}
