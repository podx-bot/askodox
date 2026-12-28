import 'package:flutter/material.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-14 (design canvas RJMwMCayFXpPgzVdhMn31W, boards "ఫోన్ సెట్టింగ్స్" + "Gmail ఫార్వర్డింగ్"): steps that
/// happen OUTSIDE ASKODOX are shown on drawn pictures that look like the real screens, one tap per picture, with the
/// exact button words. The pictures are drawn by the app (no screenshots, no other company's logo): a plain phone /
/// browser frame, the page's title, its rows, and the ONE thing to tap ringed in gold. Pure data here; the screen
/// is `picture_guide_screen.dart`.

/// The trailing part of a drawn row.
enum AskodoxMockTrail { none, chevron, switchOff, switchOn, checkOff, checkOn, button, field }

class AskodoxMockRow {
  const AskodoxMockRow(this.text, {this.sub = '', this.trail = AskodoxMockTrail.none, this.icon, this.value = ''});
  final String text;
  final String sub;
  final AskodoxMockTrail trail;
  final IconData? icon;

  /// A button's label / a field's text (the person's own address is put in by the screen).
  final String value;
}

/// One drawn screen.
class AskodoxMockShot {
  const AskodoxMockShot({
    this.browser = false,
    this.url = '',
    this.title = '',
    this.back = true,
    this.topIcon,
    this.hlTop = false,
    this.tabs = const [],
    this.tab = -1,
    this.rows = const [],
    this.hl = -1,
    this.hlValue = false,
    this.menu = const [],
    this.menuHl = -1,
    this.dialogTitle = '',
    this.dialogBody = '',
    this.dialogField = '',
    this.dialogButtons = const [],
    this.dialogHl = -1,
  });

  /// A browser window (Chrome on the phone) instead of a phone settings page.
  final bool browser;
  final String url;
  final String title;
  final bool back;

  /// The icon at the top right (⋮, ⚙, ☰ ...).
  final IconData? topIcon;

  /// The top-right icon is the thing to tap.
  final bool hlTop;
  final List<String> tabs;
  final int tab;
  final List<AskodoxMockRow> rows;

  /// The row to tap (-1 = none).
  final int hl;

  /// Only the row's button / switch / box is ringed, not the whole row.
  final bool hlValue;

  /// A small menu open at the top right.
  final List<String> menu;
  final int menuHl;

  /// A box in the middle of the screen (Allow? / Confirm?).
  final String dialogTitle;
  final String dialogBody;
  final String dialogField;
  final List<String> dialogButtons;
  final int dialogHl;
}

/// What a step's own button does.
enum AskodoxPicAction { none, openSettings, checkAccess, openGmail, openGmailApp, copyAddress, copyFilter }

class AskodoxPicStep {
  const AskodoxPicStep(this.te, this.en, this.shot, {this.action = AskodoxPicAction.none});
  final String te;
  final String en;
  final AskodoxMockShot shot;
  final AskodoxPicAction action;

  String say(bool te) => te ? this.te : askodoxInWords(en);
}

/// The phone maker's family for the pictures (pages differ on every brand).
String askodoxPicFamily(String maker) {
  final m = maker.toLowerCase();
  if (m.contains('samsung')) return 'samsung';
  if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) return 'xiaomi';
  if (m.contains('vivo') || m.contains('iqoo') || m.contains('oppo') || m.contains('realme') || m.contains('oneplus')) {
    return 'list';
  }
  return 'stock'; // Pixel, Motorola, Nokia, Nothing, Lava ... Android's own pages
}

const _back = 'ఫోన్ "Back" (←) నొక్కి ASKODOX కి రండి. ఆన్ అయిందో నేనే చూస్తా.';
const _backEn = 'Press the phone\'s "Back" (←) to come back to ASKODOX. I will check that it is on.';

/// Notification access, tap by tap, for the phone's family.
List<AskodoxPicStep> askodoxNotificationAccessSteps(String family) {
  const allowedRows = [
    AskodoxMockRow('Allow notification access', sub: 'ASKODOX', trail: AskodoxMockTrail.switchOn),
  ];
  switch (family) {
    case 'direct': // Android 11+: ASKODOX's own page, one switch
      return const [
        AskodoxPicStep('కింద "నేనే తెరుస్తా" నొక్కండి. ASKODOX స్విచ్ ఉన్న పేజీ నేరుగా తెరుచుకుంటుంది.',
            'Tap "I will open it" below. The page with ASKODOX\'s own switch opens straight away.',
            AskodoxMockShot(title: 'Notification access', rows: [
              AskodoxMockRow('Allow notification access', sub: 'ASKODOX', trail: AskodoxMockTrail.switchOff),
            ]),
            action: AskodoxPicAction.openSettings),
        AskodoxPicStep('"Allow notification access" స్విచ్ నొక్కండి.', 'Tap the "Allow notification access" switch.',
            AskodoxMockShot(title: 'Notification access', rows: [
              AskodoxMockRow('Allow notification access', sub: 'ASKODOX', trail: AskodoxMockTrail.switchOff),
            ], hl: 0, hlValue: true)),
        AskodoxPicStep('ఒక బాక్స్ వస్తుంది. "Allow" లేదా "OK" నొక్కండి.', 'A box comes up. Tap "Allow" or "OK".',
            AskodoxMockShot(
                title: 'Notification access',
                rows: [AskodoxMockRow('Allow notification access', sub: 'ASKODOX', trail: AskodoxMockTrail.switchOff)],
                dialogTitle: 'Allow notification access for ASKODOX?',
                dialogBody: 'ASKODOX will be able to read all notifications, including names and the text of messages.',
                dialogButtons: ['Don\'t allow', 'Allow'],
                dialogHl: 1)),
        AskodoxPicStep('ASKODOX దానంతట అదే తిరిగి వస్తుంది. రాకపోతే ఫోన్ "Back" (←) నొక్కండి.',
            'ASKODOX comes back by itself. If not, press the phone\'s "Back" (←).',
            AskodoxMockShot(title: 'Notification access', rows: allowedRows),
            action: AskodoxPicAction.checkAccess),
      ];
    case 'samsung':
      return const [
        AskodoxPicStep('ఫోన్ "Settings" తెరిచి కిందకి స్క్రోల్ చేసి "Apps" నొక్కండి.',
            'Open the phone\'s "Settings", scroll down and tap "Apps".',
            AskodoxMockShot(title: 'Settings', back: false, rows: [
              AskodoxMockRow('Connections', icon: Icons.wifi_rounded),
              AskodoxMockRow('Sounds and vibration', icon: Icons.volume_up_rounded),
              AskodoxMockRow('Notifications', icon: Icons.notifications_rounded),
              AskodoxMockRow('Display', icon: Icons.brightness_6_rounded),
              AskodoxMockRow('Battery', icon: Icons.battery_full_rounded),
              AskodoxMockRow('Apps', icon: Icons.apps_rounded),
            ], hl: 5),
            action: AskodoxPicAction.openSettings),
        AskodoxPicStep('పైన కుడివైపు మూడు చుక్కల "⋮" నొక్కండి.', 'Tap the three dots "⋮" at the top right.',
            AskodoxMockShot(title: 'Apps', topIcon: Icons.more_vert_rounded, hlTop: true, rows: [
              AskodoxMockRow('ASKODOX', icon: Icons.circle),
              AskodoxMockRow('Calculator', icon: Icons.calculate_rounded),
              AskodoxMockRow('Google Pay', icon: Icons.circle_outlined),
              AskodoxMockRow('PhonePe', icon: Icons.circle_outlined),
            ])),
        AskodoxPicStep('"Special access" నొక్కండి.', 'Tap "Special access".',
            AskodoxMockShot(title: 'Apps', topIcon: Icons.more_vert_rounded, menu: [
              'Default apps',
              'Special access',
              'Reset app preferences',
            ], menuHl: 1)),
        AskodoxPicStep('"Notification read, reply and control" నొక్కండి.', 'Tap "Notification read, reply and control".',
            AskodoxMockShot(title: 'Special access', rows: [
              AskodoxMockRow('All files access'),
              AskodoxMockRow('Appear on top'),
              AskodoxMockRow('Notification read, reply and control'),
              AskodoxMockRow('Do not disturb permission'),
              AskodoxMockRow('Alarms and reminders'),
            ], hl: 2)),
        AskodoxPicStep('లిస్ట్‌లో "ASKODOX" పక్కన స్విచ్ నొక్కండి.', 'Tap the switch beside "ASKODOX" in the list.',
            AskodoxMockShot(title: 'Notification read, reply and control', rows: [
              AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOff, icon: Icons.circle),
              AskodoxMockRow('Android Auto', trail: AskodoxMockTrail.switchOff, icon: Icons.circle_outlined),
              AskodoxMockRow('Galaxy Wearable', trail: AskodoxMockTrail.switchOn, icon: Icons.circle_outlined),
            ], hl: 0, hlValue: true)),
        AskodoxPicStep('ఒక బాక్స్ వస్తుంది. "Allow" నొక్కండి.', 'A box comes up. Tap "Allow".',
            AskodoxMockShot(
                title: 'Notification read, reply and control',
                rows: [AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOff, icon: Icons.circle)],
                dialogTitle: 'Allow ASKODOX to read, reply and control notifications?',
                dialogBody: 'ASKODOX will be able to read all notifications, including names and the text of messages.',
                dialogButtons: ['Cancel', 'Allow'],
                dialogHl: 1)),
        AskodoxPicStep(_back, _backEn,
            AskodoxMockShot(title: 'Notification read, reply and control', rows: [
              AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOn, icon: Icons.circle),
            ]),
            action: AskodoxPicAction.checkAccess),
      ];
    case 'xiaomi':
    case 'list':
      final warn = family == 'xiaomi';
      return [
        const AskodoxPicStep('కింద "నేనే తెరుస్తా" నొక్కండి. "Notification access" పేజీ నేరుగా తెరుచుకుంటుంది.',
            'Tap "I will open it" below. The "Notification access" page opens straight away.',
            AskodoxMockShot(title: 'Notification access', rows: [
              AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOff, icon: Icons.circle),
              AskodoxMockRow('Mi Fit', trail: AskodoxMockTrail.switchOff, icon: Icons.circle_outlined),
            ]),
            action: AskodoxPicAction.openSettings),
        const AskodoxPicStep('లిస్ట్‌లో "ASKODOX" పక్కన స్విచ్ నొక్కండి.', 'Tap the switch beside "ASKODOX" in the list.',
            AskodoxMockShot(title: 'Notification access', rows: [
              AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOff, icon: Icons.circle),
              AskodoxMockRow('Mi Fit', trail: AskodoxMockTrail.switchOff, icon: Icons.circle_outlined),
            ], hl: 0, hlValue: true)),
        AskodoxPicStep(
            warn ? 'హెచ్చరిక బాక్స్ వస్తుంది. కొన్ని సెకన్లు ఆగి "OK" నొక్కండి.' : 'ఒక బాక్స్ వస్తుంది. "Allow" నొక్కండి.',
            warn ? 'A warning box comes up. Wait a few seconds, then tap "OK".' : 'A box comes up. Tap "Allow".',
            AskodoxMockShot(
                title: 'Notification access',
                rows: const [AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOff, icon: Icons.circle)],
                dialogTitle: warn ? 'Warning' : 'Allow notification access for ASKODOX?',
                dialogBody: 'ASKODOX will be able to read all notifications, including personal information such as '
                    'contact names and the text of messages you receive.',
                dialogButtons: warn ? const ['Cancel', 'OK'] : const ['Don\'t allow', 'Allow'],
                dialogHl: 1)),
        AskodoxPicStep(_back, _backEn,
            const AskodoxMockShot(title: 'Notification access', rows: [
              AskodoxMockRow('ASKODOX', trail: AskodoxMockTrail.switchOn, icon: Icons.circle),
            ]),
            action: AskodoxPicAction.checkAccess),
      ];
    default:
      return const [
        AskodoxPicStep('ఫోన్ "Settings" తెరిచి "Apps" నొక్కండి.', 'Open the phone\'s "Settings" and tap "Apps".',
            AskodoxMockShot(title: 'Settings', back: false, rows: [
              AskodoxMockRow('Network & internet', icon: Icons.wifi_rounded),
              AskodoxMockRow('Connected devices', icon: Icons.devices_rounded),
              AskodoxMockRow('Apps', sub: 'Assistant, recent apps, default apps', icon: Icons.apps_rounded),
              AskodoxMockRow('Notifications', icon: Icons.notifications_rounded),
              AskodoxMockRow('Battery', icon: Icons.battery_full_rounded),
            ], hl: 2),
            action: AskodoxPicAction.openSettings),
        AskodoxPicStep('కిందకి స్క్రోల్ చేసి "Special app access" నొక్కండి.', 'Scroll down and tap "Special app access".',
            AskodoxMockShot(title: 'Apps', rows: [
              AskodoxMockRow('See all apps'),
              AskodoxMockRow('Default apps'),
              AskodoxMockRow('App battery usage'),
              AskodoxMockRow('Special app access'),
            ], hl: 3)),
        AskodoxPicStep('"Device & app notifications" నొక్కండి.', 'Tap "Device & app notifications".',
            AskodoxMockShot(title: 'Special app access', rows: [
              AskodoxMockRow('All files access'),
              AskodoxMockRow('Device & app notifications'),
              AskodoxMockRow('Display over other apps'),
              AskodoxMockRow('Do Not Disturb access'),
            ], hl: 1)),
        AskodoxPicStep('లిస్ట్‌లో "ASKODOX" నొక్కండి.', 'Tap "ASKODOX" in the list.',
            AskodoxMockShot(title: 'Device & app notifications', rows: [
              AskodoxMockRow('ASKODOX', sub: 'Not allowed', icon: Icons.circle),
              AskodoxMockRow('Google Pay', sub: 'Not allowed', icon: Icons.circle_outlined),
              AskodoxMockRow('PhonePe', sub: 'Not allowed', icon: Icons.circle_outlined),
            ], hl: 0)),
        AskodoxPicStep('"Allow notification access" స్విచ్ ఆన్ చేయండి.', 'Switch "Allow notification access" on.',
            AskodoxMockShot(title: 'ASKODOX', rows: [
              AskodoxMockRow('Allow notification access', trail: AskodoxMockTrail.switchOff),
            ], hl: 0, hlValue: true)),
        AskodoxPicStep('ఒక బాక్స్ వస్తుంది. "Allow" నొక్కండి.', 'A box comes up. Tap "Allow".',
            AskodoxMockShot(
                title: 'ASKODOX',
                rows: [AskodoxMockRow('Allow notification access', trail: AskodoxMockTrail.switchOff)],
                dialogTitle: 'Allow notification access for ASKODOX?',
                dialogBody: 'ASKODOX will be able to read all notifications, including personal information such as '
                    'contact names and the text of messages you receive.',
                dialogButtons: ['Don\'t allow', 'Allow'],
                dialogHl: 1)),
        AskodoxPicStep(_back, _backEn, AskodoxMockShot(title: 'ASKODOX', rows: allowedRows),
            action: AskodoxPicAction.checkAccess),
      ];
  }
}

/// Owner 2026-12-16 (no forwarding): the Gmail APP's own notifications, so that a bank mail is notified and said.
/// part 1 = set "All"; part 2 = add another Gmail account first, then "All" for it.
List<AskodoxPicStep> askodoxGmailAppSteps(int part) {
  const inbox = [
    AskodoxMockRow('☰  Search in mail', trail: AskodoxMockTrail.button, value: '●'),
    AskodoxMockRow('Your bank', sub: 'Rs 500 credited to your account'),
    AskodoxMockRow('Shop offers', sub: 'Weekend sale'),
  ];
  const all = [
    AskodoxPicStep('కింద "Gmail తెరువు" నొక్కండి. Gmail లో పైన ఎడమవైపు "☰" నొక్కండి.', 'Tap "Open Gmail" below. In Gmail tap "☰" at the top left.',
        AskodoxMockShot(title: 'Gmail', back: false, rows: inbox, hl: 0), action: AskodoxPicAction.openGmailApp),
    AskodoxPicStep('లిస్ట్ చివరికి జరిపి "Settings" నొక్కండి.', 'Scroll to the end of the list and tap "Settings".',
        AskodoxMockShot(title: 'Gmail', back: false, rows: [
          AskodoxMockRow('Inbox', icon: Icons.inbox_rounded),
          AskodoxMockRow('Starred', icon: Icons.star_border_rounded),
          AskodoxMockRow('Settings', icon: Icons.settings_rounded),
        ], hl: 2)),
    AskodoxPicStep('బ్యాంక్ మెయిల్స్ వచ్చే మీ Gmail ఖాతా నొక్కండి.', 'Tap the Gmail account that gets your bank mails.',
        AskodoxMockShot(title: 'Settings', rows: [
          AskodoxMockRow('General settings'),
          AskodoxMockRow('yourname@gmail.com', trail: AskodoxMockTrail.chevron),
          AskodoxMockRow('Add account'),
        ], hl: 1)),
    AskodoxPicStep('"Notifications" నొక్కండి. (కొన్ని ఫోన్లలో "Email notifications" అని ఉంటుంది.)',
        'Tap "Notifications". (On some phones it says "Email notifications".)',
        AskodoxMockShot(title: 'yourname@gmail.com', rows: [
          AskodoxMockRow('Inbox type', sub: 'Default inbox'),
          AskodoxMockRow('Notifications', sub: 'High priority only', trail: AskodoxMockTrail.chevron),
          AskodoxMockRow('Signature'),
        ], hl: 1)),
    AskodoxPicStep('"All" నొక్కండి.', 'Tap "All".',
        AskodoxMockShot(
            title: 'yourname@gmail.com',
            rows: [AskodoxMockRow('Notifications', sub: 'High priority only')],
            dialogTitle: 'Notifications',
            dialogButtons: ['All', 'High priority only', 'None'],
            dialogHl: 0)),
    // Owner's phone 2026-12-16: "All" alone was not enough. Gmail puts bank mails under "Updates", whose label
    // notifications are off, and "Primary" notifies once for many mails.
    AskodoxPicStep('అదే పేజీలో కింద "Manage labels" నొక్కండి.', 'On the same page tap "Manage labels".',
        AskodoxMockShot(title: 'yourname@gmail.com', rows: [
          AskodoxMockRow('Notifications', sub: 'All'),
          AskodoxMockRow('Inbox notifications'),
          AskodoxMockRow('Manage labels', trail: AskodoxMockTrail.chevron),
        ], hl: 2)),
    AskodoxPicStep('"Updates" నొక్కండి. బ్యాంక్ మెయిల్స్ ఎక్కువగా ఇందులో పడతాయి. (Updates లేకపోతే "Primary" నొక్కండి.)',
        'Tap "Updates": bank mails mostly land there. (No Updates? Tap "Primary".)',
        AskodoxMockShot(title: 'Manage labels', rows: [
          AskodoxMockRow('Primary', sub: 'Last 30 days · Notify once'),
          AskodoxMockRow('Promotions', sub: 'Last 30 days'),
          AskodoxMockRow('Updates', sub: 'Last 30 days', trail: AskodoxMockTrail.chevron),
        ], hl: 2)),
    AskodoxPicStep('"Label notifications" కి టిక్ పెట్టండి.', 'Tick "Label notifications".',
        AskodoxMockShot(title: 'Updates', rows: [
          AskodoxMockRow('Sync messages', sub: 'The previous 30 days of messages'),
          AskodoxMockRow('Label notifications', trail: AskodoxMockTrail.checkOff),
          AskodoxMockRow('Notify for every message', trail: AskodoxMockTrail.checkOff),
        ], hl: 1, hlValue: true)),
    AskodoxPicStep('"Notify for every message" కి కూడా టిక్ పెట్టండి. అప్పుడే ప్రతి పేమెంట్ మెయిల్‌కి నోటిఫికేషన్ వస్తుంది.',
        'Tick "Notify for every message" too, so that every payment mail is notified.',
        AskodoxMockShot(title: 'Updates', rows: [
          AskodoxMockRow('Sync messages', sub: 'The previous 30 days of messages'),
          AskodoxMockRow('Label notifications', trail: AskodoxMockTrail.checkOn),
          AskodoxMockRow('Notify for every message', trail: AskodoxMockTrail.checkOff),
        ], hl: 2, hlValue: true)),
    AskodoxPicStep('వెనక్కి (←) వెళ్లి "Primary" లో కూడా "Notify for every message" కి టిక్ పెట్టండి. అంతే, పూర్తయింది.',
        'Go back (←) and tick "Notify for every message" in "Primary" too. That is all.',
        AskodoxMockShot(title: 'Primary', rows: [
          AskodoxMockRow('Label notifications', trail: AskodoxMockTrail.checkOn),
          AskodoxMockRow('Notify for every message', trail: AskodoxMockTrail.checkOff),
        ], hl: 1, hlValue: true)),
  ];
  if (part != 2) return all;
  return const [
    AskodoxPicStep('కింద "Gmail తెరువు" నొక్కండి. పైన కుడివైపు మీ ఫోటో / అక్షరం ఉన్న గుండ్రం నొక్కండి.',
        'Tap "Open Gmail" below. Tap the round photo / letter at the top right.',
        AskodoxMockShot(title: 'Gmail', back: false, topIcon: Icons.person_rounded, hlTop: true, rows: inbox),
        action: AskodoxPicAction.openGmailApp),
    AskodoxPicStep('"Add another account" నొక్కండి.', 'Tap "Add another account".',
        AskodoxMockShot(title: 'Google', back: false, rows: [
          AskodoxMockRow('yourname@gmail.com', icon: Icons.person_rounded),
          AskodoxMockRow('Add another account', icon: Icons.person_add_alt_1_rounded),
          AskodoxMockRow('Manage accounts on this device'),
        ], hl: 1)),
    AskodoxPicStep('"Google" నొక్కి, ఆ Gmail ID, పాస్‌వర్డ్ ఇవ్వండి. పాస్‌వర్డ్ Google కి మాత్రమే; ASKODOX దాన్ని చూడదు, అడగదు.',
        'Tap "Google" and enter that Gmail ID and password. The password goes to Google only; ASKODOX never sees or asks for it.',
        AskodoxMockShot(title: 'Set up email', rows: [
          AskodoxMockRow('Google', trail: AskodoxMockTrail.chevron),
          AskodoxMockRow('Outlook, Hotmail, and Live'),
          AskodoxMockRow('Yahoo'),
        ], hl: 0)),
    ...all,
  ];
}

/// Where each part of the payment-mail Gmail guide (its 4 steps) starts in [askodoxGmailForwardSteps].
const askodoxGmailPartStart = {1: 0, 2: 4, 3: 9, 4: 10};

/// Gmail forwarding, bank mails only (Gmail's own forwarding settings are only on the desktop site).
List<AskodoxPicStep> askodoxGmailForwardSteps() {
  const gmail = 'mail.google.com';
  const settingsTabs = ['General', 'Labels', 'Inbox', 'Accounts and Import', 'Filters and Blocked Addresses', 'Forwarding and POP/IMAP'];
  return const [
    // ---- part 1: Gmail in Chrome, desktop site, settings
    AskodoxPicStep('కింద "Gmail తెరువు" నొక్కండి. Chrome లో Gmail తెరుచుకుంటుంది. పైన కుడివైపు "⋮" నొక్కండి.',
        'Tap "Open Gmail" below. Gmail opens in Chrome. Tap "⋮" at the top right.',
        AskodoxMockShot(browser: true, url: gmail, title: 'Inbox', topIcon: Icons.more_vert_rounded, hlTop: true, rows: [
          AskodoxMockRow('Your bank', sub: 'Rs 500 credited to your account'),
          AskodoxMockRow('Shop offers', sub: 'Weekend sale'),
        ]),
        action: AskodoxPicAction.openGmail),
    AskodoxPicStep('"Desktop site" టిక్ చేయండి. (Gmail ఫార్వర్డింగ్ సెట్టింగ్స్ డెస్క్‌టాప్ సైట్‌లో మాత్రమే ఉంటాయి.)',
        'Tick "Desktop site". (Gmail\'s forwarding settings are only on the desktop site.)',
        AskodoxMockShot(browser: true, url: gmail, title: 'Inbox', topIcon: Icons.more_vert_rounded, menu: [
          'New tab',
          'History',
          'Downloads',
          'Desktop site  ☐',
        ], menuHl: 3)),
    AskodoxPicStep('పేజీ పెద్దగా మారుతుంది. పైన కుడివైపు ⚙ (Settings) నొక్కండి. చిన్నగా ఉంటే రెండు వేళ్లతో పెద్దది చేయండి.',
        'The page turns wide. Tap ⚙ (Settings) at the top right. Zoom in with two fingers if it is small.',
        AskodoxMockShot(browser: true, url: gmail, title: 'Gmail', topIcon: Icons.settings_rounded, hlTop: true, rows: [
          AskodoxMockRow('Inbox', icon: Icons.inbox_rounded),
          AskodoxMockRow('Starred', icon: Icons.star_border_rounded),
          AskodoxMockRow('Sent', icon: Icons.send_rounded),
        ])),
    AskodoxPicStep('"See all settings" నొక్కండి.', 'Tap "See all settings".',
        AskodoxMockShot(browser: true, url: gmail, title: 'Quick settings', topIcon: Icons.settings_rounded, rows: [
          AskodoxMockRow('Quick settings', trail: AskodoxMockTrail.button, value: 'See all settings'),
          AskodoxMockRow('Density', sub: 'Default'),
          AskodoxMockRow('Theme'),
        ], hl: 0, hlValue: true)),
    // ---- part 2: add the ASKODOX address
    AskodoxPicStep('పైన ట్యాబ్‌లలో "Forwarding and POP/IMAP" నొక్కండి.', 'Tap the "Forwarding and POP/IMAP" tab at the top.',
        AskodoxMockShot(browser: true, url: gmail, title: 'Settings', tabs: settingsTabs, tab: 5, rows: [
          AskodoxMockRow('Language', sub: 'English'),
        ])),
    AskodoxPicStep('"Add a forwarding address" నొక్కండి.', 'Tap "Add a forwarding address".',
        AskodoxMockShot(browser: true, url: gmail, title: 'Settings', tabs: settingsTabs, rows: [
          AskodoxMockRow('Forwarding:', trail: AskodoxMockTrail.button, value: 'Add a forwarding address'),
          AskodoxMockRow('POP download:', sub: 'Status: POP is disabled'),
        ], hl: 0, hlValue: true)),
    AskodoxPicStep('మీ ASKODOX అడ్రస్ పేస్ట్ చేసి "Next" నొక్కండి. (కింద "అడ్రస్ కాపీ" నొక్కితే కాపీ అవుతుంది.)',
        'Paste your ASKODOX address and tap "Next". (Tap "Copy address" below to copy it.)',
        AskodoxMockShot(
            browser: true,
            url: gmail,
            title: 'Settings',
            tabs: settingsTabs,
            dialogTitle: 'Add a forwarding address',
            dialogBody: 'Please enter a new forwarding email address:',
            dialogField: '@address',
            dialogButtons: ['Cancel', 'Next'],
            dialogHl: 1),
        action: AskodoxPicAction.copyAddress),
    AskodoxPicStep('కొత్త బాక్స్‌లో "Proceed" నొక్కండి.', 'In the new box, tap "Proceed".',
        AskodoxMockShot(
            browser: true,
            url: gmail,
            title: 'Settings',
            tabs: settingsTabs,
            dialogTitle: 'Confirm forwarding address',
            dialogBody: 'Forward to: @address',
            dialogButtons: ['Cancel', 'Proceed'],
            dialogHl: 1)),
    AskodoxPicStep('"OK" నొక్కండి. Google పంపే కన్ఫర్మేషన్ మెయిల్‌ను ASKODOX తానే ఓకే చేస్తుంది.',
        'Tap "OK". ASKODOX confirms Google\'s confirmation mail by itself.',
        AskodoxMockShot(
            browser: true,
            url: gmail,
            title: 'Settings',
            tabs: settingsTabs,
            dialogTitle: 'A confirmation code has been sent to verify permission.',
            dialogButtons: ['OK'],
            dialogHl: 0)),
    // ---- part 3: confirmed
    AskodoxPicStep('పేజీ రిఫ్రెష్ చేయండి. "Disable forwarding" అలాగే ఉంచండి: బ్యాంక్ మెయిల్స్ మాత్రమే తర్వాతి ఫిల్టర్‌తో వెళ్తాయి.',
        'Refresh the page. Keep "Disable forwarding" as it is: only bank mails go, through the filter next.',
        AskodoxMockShot(browser: true, url: gmail, title: 'Settings', tabs: settingsTabs, tab: 5, rows: [
          AskodoxMockRow('Disable forwarding', trail: AskodoxMockTrail.checkOn),
          AskodoxMockRow('Forward a copy of incoming mail to', sub: '@address', trail: AskodoxMockTrail.checkOff),
        ], hl: 0)),
    // ---- part 4: the bank-only filter
    AskodoxPicStep('పైన సెర్చ్ బాక్స్ కుడివైపు ఉన్న "Show search options" (☰ లాంటి గుర్తు) నొక్కండి.',
        'Tap "Show search options" (the sliders mark) at the right of the search box at the top.',
        AskodoxMockShot(browser: true, url: gmail, title: 'Search mail', topIcon: Icons.tune_rounded, hlTop: true, rows: [
          AskodoxMockRow('Inbox', icon: Icons.inbox_rounded),
        ])),
    AskodoxPicStep('"From" బాక్స్‌లో ASKODOX ఇచ్చిన బ్యాంక్ పదాలు పేస్ట్ చేయండి. (కింద "ఫిల్టర్ పదాలు కాపీ")',
        'Paste the bank words ASKODOX gave into the "From" box. (Tap "Copy filter words" below.)',
        AskodoxMockShot(browser: true, url: gmail, title: 'Search options', rows: [
          AskodoxMockRow('From', trail: AskodoxMockTrail.field, value: '@filter'),
          AskodoxMockRow('To', trail: AskodoxMockTrail.field),
          AskodoxMockRow('Subject', trail: AskodoxMockTrail.field),
          AskodoxMockRow('', trail: AskodoxMockTrail.button, value: 'Create filter'),
        ], hl: 0, hlValue: true),
        action: AskodoxPicAction.copyFilter),
    AskodoxPicStep('"Create filter" నొక్కండి.', 'Tap "Create filter".',
        AskodoxMockShot(browser: true, url: gmail, title: 'Search options', rows: [
          AskodoxMockRow('From', trail: AskodoxMockTrail.field, value: '@filter'),
          AskodoxMockRow('To', trail: AskodoxMockTrail.field),
          AskodoxMockRow('Subject', trail: AskodoxMockTrail.field),
          AskodoxMockRow('', trail: AskodoxMockTrail.button, value: 'Create filter'),
        ], hl: 3, hlValue: true)),
    AskodoxPicStep('"Forward it to" టిక్ చేసి, పక్కన మీ ASKODOX అడ్రస్ ఎంచుకోండి.',
        'Tick "Forward it to" and choose your ASKODOX address beside it.',
        AskodoxMockShot(browser: true, url: gmail, title: 'When a message is an exact match:', rows: [
          AskodoxMockRow('Skip the Inbox (Archive it)', trail: AskodoxMockTrail.checkOff),
          AskodoxMockRow('Mark as read', trail: AskodoxMockTrail.checkOff),
          AskodoxMockRow('Forward it to:', sub: '@address', trail: AskodoxMockTrail.checkOff),
          AskodoxMockRow('Delete it', trail: AskodoxMockTrail.checkOff),
        ], hl: 2)),
    AskodoxPicStep('కింద "Create filter" నొక్కండి. అయిపోయింది! ఇక బ్యాంక్ మెయిల్ రాగానే ASKODOX చెప్తుంది.',
        'Tap "Create filter" at the bottom. Done! ASKODOX now speaks when a bank mail comes.',
        AskodoxMockShot(browser: true, url: gmail, title: 'When a message is an exact match:', rows: [
          AskodoxMockRow('Forward it to:', sub: '@address', trail: AskodoxMockTrail.checkOn),
          AskodoxMockRow('Also apply filter to matching conversations.', trail: AskodoxMockTrail.checkOff),
          AskodoxMockRow('', trail: AskodoxMockTrail.button, value: 'Create filter'),
        ], hl: 2, hlValue: true)),
  ];
}
