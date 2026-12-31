import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import '../../shared/widgets/focused_page_box.dart';
import 'in_app_guide.dart';
import 'screen_help.dart';
import '../../core/i18n/talk_lines.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-06 / 12-07 (design canvas JQXW2WFbZKus18Cc6MvVMC): the Home chat's bottom bar (+, a text box with an
/// eye inside it, mic, send) sits at the bottom of EVERY page and never goes away. People new to such an app should
/// never need someone else to explain a page: they ask right there, in their own language, and the eye -- when open --
/// watches only the ASKODOX screen (never the person, never other apps) and speaks at once when something goes wrong.
/// Tap the eye = closed (off). Nothing on a page is changed by the eye; it only explains.
const askodoxEyeOnPrefsKey = 'askodox.eye.on.v1';
const askodoxEyeSeenPrefsKey = 'askodox.eye.seen.v1';

/// The eye speaks by itself only in the real app (set in `main()`); widget tests see the bar but hear nothing.
bool askodoxEyeWatchOn = false;

/// Height of the bar itself (the safe area under it is added on top).
const askodoxEyeBarHeight = 64.0;

/// Room the button at the foot of a page with a side mic takes (item page).
const askodoxSidePageFoot = 88.0;

/// Pages that keep their own bottom box: Home IS the chat.
// The guided payment voice setup speaks every step itself (owner 2026-12-13): the eye would talk over it.
const askodoxEyeBarHiddenOn = {'/', '/me/payments/voice-start'};

/// A page that IS a talk has its own box and mic; the bar beside it would be a second pair (owner's phone 2026-12-25 and 12-27).
const askodoxAskTalkPages = {'/shopkeeper-talk'};

/// Pages that explain themselves: no "shall I explain this page?", no feedback question by itself (the bar stays).
const askodoxEyeQuietOn = {'/me/practice', '/pos/:id/desk-phone'};

/// How long an empty box the person is on waits before the eye says what to write in it and shows ready choices
/// (owner 2026-12-08: at once, not after the person is already stuck).
const askodoxEyeIdleBox = Duration(milliseconds: 1500);

/// How long a page settles before the eye says what it is for (first visit only).
const askodoxEyePageSettle = Duration(milliseconds: 1500);

/// How long a spoken eye line stays written above the bar.
const askodoxEyeLineStays = Duration(seconds: 14);

/// Where the bar shows: every page except Home and the private pages (sign-in, payment), not while the person types in
/// a box OF THE PAGE (the keyboard needs the room), not while a walkthrough points at buttons.
bool askodoxEyeBarShownOn(String pattern, String path, {bool pageTyping = false, bool guiding = false}) =>
    askodoxAskEverywhereOn &&
    askodoxEyeBarOn &&
    pattern.isNotEmpty &&
    !askodoxEyeBarHiddenOn.contains(pattern) &&
    !askodoxAskTalkPages.contains(pattern) &&
    !askodoxGuideIsPrivate(path) &&
    !pageTyping &&
    !guiding;

String? _eyeBuild;

/// Owner 2026-12-07 ("the eye reads every page; the cloud must know where things go wrong"): ONE short report of a
/// problem the eye caught -- the page PATTERN (`/pos/:id/dues`, never real ids), the kind and the app's own message.
/// Never a screenshot, never what the person typed into the page, never their number / name. Real app only.
Future<void> askodoxEyeReport(ApiClient api,
    {required String page, required String kind, String message = '', String lang = ''}) async {
  if (!askodoxEyeWatchOn || page.isEmpty) return;
  try {
    _eyeBuild ??= (await PackageInfo.fromPlatform()).buildNumber;
  } catch (_) {
    _eyeBuild = '';
  }
  try {
    await api.post<Map<String, Object?>>('/api/eye/report', body: {
      'page': page,
      'kind': kind,
      'message': message.length > 300 ? message.substring(0, 300) : message,
      'build': _eyeBuild ?? '',
      'lang': lang,
    });
  } catch (_) {}
}

/// A page that answers the bar's words ITSELF while it is in front (owner 2026-12-07: the Mentor page -- what is said
/// on its bar goes to the mentor, not to the page-help sheet). Keyed by the route pattern, so a page pushed on top of
/// it gets the normal help again. Register in initState, [release] in dispose.
class AskodoxEyeBarWords {
  AskodoxEyeBarWords._();
  static final Map<String, ValueChanged<String>> _byPattern = {};

  static void take(String pattern, ValueChanged<String> onWords) => _byPattern[pattern] = onWords;

  static void release(String pattern, ValueChanged<String> onWords) {
    if (identical(_byPattern[pattern], onWords)) _byPattern.remove(pattern);
  }

  /// The page's own handler for the page now in front, or null (= the help sheet answers).
  static ValueChanged<String>? forPattern(String pattern) => _byPattern[pattern];

  static final Map<String, Future<String?> Function(String)> _askers = {};

  /// A page that can DO things by words (a shop's pages). Asked after the page's empty boxes and before the page help.
  /// Answer: null = not for this page (the help answers), '' = done, words = said in the line above the bar.
  static void takeAsks(String pattern, Future<String?> Function(String) asker) => _askers[pattern] = asker;

  static void releaseAsks(String pattern, Future<String?> Function(String) asker) {
    if (_askers[pattern] == asker) _askers.remove(pattern);
  }

  static final Map<String, bool Function(String)> _quick = {};

  /// A page whose one job is done by words (a bill page, owner 2026-12-16): asked FIRST and at once, with no server
  /// call. true = taken (the page showed the result itself); false = not for it, the normal help answers.
  static void takeQuick(String pattern, bool Function(String) take) => _quick[pattern] = take;

  static void releaseQuick(String pattern, bool Function(String) take) {
    if (_quick[pattern] == take) _quick.remove(pattern);
  }

  static bool Function(String)? quickFor(String pattern) => _quick[pattern];

  static Future<String?> Function(String)? askerFor(String pattern) => _askers[pattern];
}

/// A page with its own talk button where the bar would be a second one (owner 2026-12-28, the live camera: one screen, one button):
/// the bar is not drawn while that page is there. Register in initState, [back] in dispose.
class AskodoxEyeBarAway {
  AskodoxEyeBarAway._();
  static final Map<Object, String> _pages = {};

  /// The route patterns without the bar: a page pushed over such a page has it again.
  static final ValueNotifier<Set<String>> now = ValueNotifier(const {});

  static void away(Object page, String pattern) => _set(() => _pages[page] = pattern);
  static void back(Object page) => _set(() => _pages.remove(page));

  /// Told after this frame: a page registers while it is being built.
  static void _set(VoidCallback change) {
    change();
    WidgetsBinding.instance.addPostFrameCallback((_) => now.value = {..._pages.values});
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// A page that is all picture (an item's own page, owner 2026-12-31: "the look must not go and our AI must not go: a small mic
/// in the side button"): the bar waits behind a small mic at the gold tab on the side. A tap brings the bar, already listening;
/// once the words are sent it goes again and the answer stands above the page's own button. Register in initState, [off] in
/// dispose.
class AskodoxSideMic {
  AskodoxSideMic._();
  static final Map<Object, String> _pages = {};

  /// The route patterns whose bar waits at the side.
  static final ValueNotifier<Set<String>> now = ValueNotifier(const {});

  /// What stands on the page in front (the item, its price, its choices), for the AI that answers there.
  static List<String> about = const [];

  /// What one can ask about it, as chips at the tab.
  static List<String> asks = const [];

  /// The bar that comes now starts to listen at once.
  static bool listen = false;

  /// The bar has nothing more to do (words sent, or the mic closed with nothing in the box).
  static VoidCallback? done;

  static void on(Object page, String pattern, {List<String> about = const [], List<String> asks = const []}) {
    _pages[page] = pattern;
    AskodoxSideMic.about = about;
    AskodoxSideMic.asks = asks;
    _tell();
  }

  static void off(Object page) {
    _pages.remove(page);
    if (_pages.isEmpty) about = asks = const [];
    _tell();
  }

  static void _tell() {
    WidgetsBinding.instance.addPostFrameCallback((_) => now.value = {..._pages.values});
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// The eye is open unless the person closed it (default OPEN: new people are the ones who need it).
class AskodoxEyeSwitch extends StateNotifier<bool> {
  AskodoxEyeSwitch() : super(askodoxEyeShown) {
    if (askodoxEyeShown) unawaited(_load()); // no eye in the app (owner 2026-12-25) = closed, whatever was kept
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final on = prefs.getBool(askodoxEyeOnPrefsKey) ?? true;
      if (mounted) state = on;
    } catch (_) {}
  }

  Future<void> set(bool on) async {
    if (!askodoxEyeShown) return;
    state = on;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(askodoxEyeOnPrefsKey, on);
    } catch (_) {}
  }
}

final askodoxEyeOnProvider = StateNotifierProvider<AskodoxEyeSwitch, bool>((ref) => AskodoxEyeSwitch());

/// Pages the eye already explained on this phone (each page is explained once by itself; asking again is always open).
Future<Set<String>> askodoxEyeSeenPages() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(askodoxEyeSeenPrefsKey) ?? const <String>[]).toSet();
  } catch (_) {
    return <String>{};
  }
}

Future<void> askodoxEyeMarkSeen(String pattern) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final seen = (prefs.getStringList(askodoxEyeSeenPrefsKey) ?? const <String>[]).toList();
    if (seen.contains(pattern)) return;
    seen.add(pattern);
    await prefs.setStringList(askodoxEyeSeenPrefsKey, seen.length > 600 ? seen.sublist(seen.length - 600) : seen);
  } catch (_) {}
}

/// "What is this page" in Telugu / English straight from the page's own help (free, the same words for everyone).
String askodoxEyePageLine(AskodoxScreenHelp help, bool te) {
  final steps = help.steps(te);
  final first = steps.isEmpty ? '' : steps.first.trim();
  final title = help.title(te).trim();
  // A title that already says "page" / "పేజీ" is not doubled (owner 2026-12-07 phone: "కొను / అమ్ము పేజీ పేజీ").
  final named = te
      ? (title.endsWith('పేజీ') ? 'ఇది $title.' : 'ఇది $title పేజీ.')
      : (title.toLowerCase().endsWith('page') ? 'This is the $title.' : 'This is the $title page.');
  return first.isEmpty ? named : '$named $first';
}

/// Something the person did was refused: say it plainly, and what to do next.
String askodoxEyeErrorLine(String reason, bool te) {
  // A server / code message (validation lists, exception names, links) is never read to a person (owner phone
  // 2026-12-09: "[{type: string_pattern_mismatch, loc: ...}]" was shown and spoken).
  final raw = reason.trim();
  final why = askodoxEyeTechnical(raw) ? '' : raw;
  if (te) {
    return why.isEmpty
        ? askodoxTalk('అది జరగలేదు. ఒకసారి చూసి మళ్ళీ ప్రయత్నించండి.')
        : 'ఇప్పుడు కాలేదు. $why ఎరుపులో ఉన్నది సరిచేసి మళ్ళీ నొక్కండి.';
  }
  return why.isEmpty ? 'That did not go through. Please check and try again.' : 'That did not go through. $why Fix the part in red and try again.';
}

/// True for text a person should never see: JSON / validation lists, exception names, links, code words.
bool askodoxEyeTechnical(String text) =>
    RegExp(r'[{}\[\]<>]|type:|loc:|msg:|Exception|Error:|https?://|_[a-z]+_|\b(null|undefined|status code)\b')
        .hasMatch(text);

/// The person stopped on an empty box: what to write in it (from the box's own guide when it has one).
String askodoxEyeBoxLine({required String label, String help = '', String example = '', required bool te}) {
  final name = label.trim();
  final why = help.trim();
  final eg = example.trim();
  final buf = StringBuffer();
  if (te) {
    buf.write(name.isEmpty ? 'ఈ బాక్స్‌లో అడిగిన వివరం రాయండి.' : '"$name" బాక్స్‌లో ఆ వివరం రాయండి.');
    if (why.isNotEmpty) buf.write(' $why');
    if (eg.isNotEmpty) buf.write(' ఉదాహరణ: $eg.');
    buf.write(' ఏం రాయాలో తెలియకపోతే "నేనే నింపుతా" నొక్కండి.');
  } else {
    buf.write(name.isEmpty ? 'Type what is asked in this box.' : 'Type the "$name" in this box.');
    if (why.isNotEmpty) buf.write(' $why');
    if (eg.isNotEmpty) buf.write(' Example: $eg.');
    buf.write(' Not sure what to write? Tap "I will fill it".');
  }
  return buf.toString();
}

/// What the eye says when it is opened / closed.
String askodoxEyeSwitchLine(bool on, bool te) => on
    ? (te ? 'కన్ను తెరిచాను. ఏదైనా తప్పు జరిగితే వెంటనే చెప్తాను.' : askodoxWordsFor('Eye open. I will tell you at once if something goes wrong.'))
    : (te ? 'కన్ను మూశాను. అడిగితే మాత్రమే చెప్తాను.' : askodoxWordsFor('Eye closed. I will only answer when you ask.'));

/// The page line in any other language (Hindi, Tamil ...): one short line made once per page + language on the server
/// (`/api/in-app/guide/ask` mode `page`). "" = none came (the eye then says nothing rather than the wrong language).
typedef AskodoxGuidePageLine = Future<String> Function(String screen, List<String> steps, String locale);

final askodoxGuidePageLineProvider = Provider<AskodoxGuidePageLine>((ref) => (screen, steps, locale) async {
      try {
        final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/guide/ask', body: {
          'question': 'what is this page',
          'screen': screen,
          'steps': steps,
          'locale': locale,
          'mode': 'page',
        });
        if (out case ApiSuccess<Map<String, Object?>>(:final data)) return '${data['answer'] ?? ''}'.trim();
      } catch (_) {}
      return '';
    });

/// Any eye line (something did not go through, what to write in a box, eye open / closed) in another language: the
/// English line is put into that language once on the server (`/api/in-app/guide/ask` mode `say`) and kept there.
/// "" = none came (the eye then shows the English line).
typedef AskodoxGuideSay = Future<String> Function(String english, String locale);

final askodoxGuideSayProvider = Provider<AskodoxGuideSay>((ref) => (english, locale) async {
      try {
        final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/guide/ask', body: {
          'question': english,
          'locale': locale,
          'mode': 'say',
        });
        if (out case ApiSuccess<Map<String, Object?>>(:final data)) return '${data['answer'] ?? ''}'.trim();
      } catch (_) {}
      return '';
    });

/// The bar itself (owner 2026-12-12: like Claude's, the same as Home's): + (photo / file into the chat), the words, the
/// eye, mic, and the round Talk (hands-free voice talk) / Send button. The mic shows the words being heard in a reading
/// box above the bar; X throws them away, Stop puts them in the box, Send sends at once.
class AskodoxEyeBar extends ConsumerStatefulWidget {
  const AskodoxEyeBar({
    super.key,
    required this.focusNode,
    required this.onSend,
    required this.onPlus,
    required this.onEye,
    this.onEyeLong,
    this.onFirst,
    this.hint = '',
  });

  /// Words put into the box for the person to change and send (a sample chip); taken once.
  static final ValueNotifier<String> draft = ValueNotifier('');

  /// The hint beside the page's chips (page_says.dart); empty = the usual hint.
  final String hint;

  /// Spoken words the page itself takes first (a bill page), before the cursor box and the help. true = taken.
  final bool Function(String words)? onFirst;

  final FocusNode focusNode;
  final ValueChanged<String> onSend;
  final VoidCallback onPlus;
  final ValueChanged<bool> onEye;

  /// Press and hold the eye: the guide's quick sheet.
  final VoidCallback? onEyeLong;

  @override
  ConsumerState<AskodoxEyeBar> createState() => _AskodoxEyeBarState();
}

class _AskodoxEyeBarState extends ConsumerState<AskodoxEyeBar> {
  final _box = TextEditingController();
  final _chat = GlobalKey<AskodoxPageChatBarState>();

  /// Behind the side mic the bar is only there while it is used.
  void _maybeDone() {
    if (AskodoxSideMic.done == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _box.text.trim().isEmpty && !widget.focusNode.hasFocus && _chat.currentState?.phase == AskodoxBarMicPhase.idle) {
        AskodoxSideMic.done?.call();
      }
    });
  }

  /// The page box that held the cursor when the mic was tapped (owner 2026-12-16: spoken words go to the cursor).
  AskodoxFocusedPageBox? _target;

  bool _toCursor(String words) {
    if (widget.onFirst?.call(words) ?? false) {
      _target = null;
      return true;
    }
    final box = AskodoxFocusedPageBox.now() ?? _target;
    _target = null;
    return box?.put(words) ?? false;
  }

  @override
  void initState() {
    super.initState();
    AskodoxEyeBar.draft.addListener(_drafted);
    if (AskodoxSideMic.listen) {
      AskodoxSideMic.listen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_chat.currentState?.start() ?? Future.value()));
    }
  }

  void _drafted() {
    final words = AskodoxEyeBar.draft.value;
    if (words.isEmpty) return;
    _box.value = TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length));
    AskodoxEyeBar.draft.value = '';
  }

  @override
  void dispose() {
    AskodoxEyeBar.draft.removeListener(_drafted);
    _box.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final te = lang == 'te';
    final eyeOn = ref.watch(askodoxEyeOnProvider);
    return Material(
      key: const Key('askodoxEyeBar'),
      color: AskodoxLook.fresh ? AskodoxLook.bg : AskodoxLook.sheet,
      child: Container(
        constraints: const BoxConstraints(minHeight: askodoxEyeBarHeight),
        decoration: AskodoxLook.fresh
            ? BoxDecoration(
                color: AskodoxLook.dock, borderRadius: const BorderRadius.vertical(top: Radius.circular(26)))
            : BoxDecoration(border: Border(top: BorderSide(color: AskodoxLook.line))),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 3),
        child: AskodoxPageChatBar(
          key: _chat,
          keyPrefix: 'askodoxEyeBar',
          fieldKey: const Key('askodoxEyeBarBox'),
          sendKey: const Key('askodoxEyeBarSend'),
          plusKey: const Key('askodoxEyeBarPlus'),
          eyeKey: const Key('askodoxEyeBarEye'),
          controller: _box,
          focusNode: widget.focusNode,
          lang: lang,
          hint: widget.hint.isNotEmpty
              ? widget.hint
              : te ? 'ఈ పేజీ గురించి ఏదైనా అడగండి' : askodoxWordsFor('Ask anything about this page'),
          onPlus: widget.onPlus,
          eyeOn: eyeOn,
          onEye: askodoxEyeShown ? widget.onEye : null,
          onEyeLong: askodoxEyeShown ? widget.onEyeLong : null,
          onPhase: (phase) {
            if (phase == AskodoxBarMicPhase.listening) _target = AskodoxFocusedPageBox.now();
            if (phase == AskodoxBarMicPhase.idle) _maybeDone();
          },
          onWords: _toCursor,
          onSend: (words) {
            widget.onSend(words);
            _maybeDone();
          },
        ),
      ),
    );
  }
}

/// The line the eye just said, written above the bar (so a person who could not hear it can read it).
/// One button on the eye line (owner 2026-12-08: a place box offers "current place" / "pick on the map", the page-open
/// prefill offers yes / no / stop).
/// Small buttons for the eye line: the three answers sit in one row on a phone and still give a 40 px tap height.
final ButtonStyle _compact = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  visualDensity: VisualDensity.compact,
  tapTargetSize: MaterialTapTargetSize.padded,
);

class AskodoxEyeButton {
  const AskodoxEyeButton(this.key, this.label, this.onTap, {this.icon, this.main = false});
  final String key;
  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// The filled (main) button; the others are outlined.
  final bool main;
}

class AskodoxEyeLine extends StatelessWidget {
  const AskodoxEyeLine(
      {super.key,
      required this.text,
      required this.onHear,
      required this.onClose,
      required this.te,
      this.onFill,
      this.onAi,
      this.chips = const [],
      this.onChip,
      this.buttons = const []});
  final String text;

  /// Kind-specific ways to fill the box in focus, or the page-open prefill's yes / no / stop.
  final List<AskodoxEyeButton> buttons;

  /// On an empty box (owner 2026-12-08): "నేనే నింపుతా" -- ASKODOX fills the page, the person only says yes / no.
  final VoidCallback? onFill;

  /// Owner 2026-12-09 (design "పేజీ AI బాక్స్"): the round AI button on the left of the small box -- explains the
  /// page, or fills its boxes ([onFill] when the box in focus asked for it). The box IS the page's chat room; the
  /// bottom bar is its only text box.
  final VoidCallback? onAi;

  /// Ready answers for the box in focus (from the person's own records, or likely choices): one tap fills it.
  final List<String> chips;
  final ValueChanged<String>? onChip;
  final VoidCallback onHear;
  final VoidCallback onClose;
  final bool te;

  @override
  Widget build(BuildContext context) => Material(
        key: const Key('askodoxEyeLine'),
        color: AskodoxLook.sheet,
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.accentText, width: 1.2)),
          // Owner's phone 2026-12-25 ("the box takes half the screen"): the words get the width (the two small buttons
          // stand one under the other beside a long text), and the answers to tap lie below them, full width.
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (onFill != null || onAi != null)
              Semantics(
                button: true,
                label: te ? 'AI: పేజీ చెప్పు / నేనే నింపుతా' : askodoxWordsFor('AI: explain the page / fill it for me'),
                child: InkWell(
                  key: Key(onFill != null ? 'askodoxEyeLineFill' : 'askodoxEyeLineAi'),
                  customBorder: const CircleBorder(),
                  onTap: onFill ?? onAi,
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                          center: Alignment(-0.4, -0.4),
                          colors: [AskodoxLook.warnText, AskodoxLook.accent, AskodoxLook.warnStrong]),
                    ),
                    child: const Text('AI',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.onAccent)),
                  ),
                ),
              )
            else if (askodoxEyeShown)
              Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.visibility_rounded, size: 20, color: AskodoxLook.accentText)),
            const SizedBox(width: 8),
            // A long answer (a list of dues) scrolls here, it is never cut.
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                    child: Text(text, style: TextStyle(fontSize: 15, height: 1.35, color: AskodoxLook.text))),
              ),
            ),
            Flex(
              direction: text.length > 70 ? Axis.vertical : Axis.horizontal,
              mainAxisSize: MainAxisSize.min,
              children: [
            IconButton(
              key: const Key('askodoxEyeLineHear'),
              tooltip: te ? 'మళ్ళీ వినండి' : askodoxWordsFor('Hear again'),
              onPressed: onHear,
              icon: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText),
            ),
            IconButton(
              key: const Key('askodoxEyeLineClose'),
              tooltip: te ? 'మూసేయి' : askodoxWordsFor('Close'),
              onPressed: onClose,
              icon: Icon(Icons.close_rounded, color: AskodoxLook.muted),
            ),
            ]),
          ]),
              if (chips.isNotEmpty && onChip != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final (i, c) in chips.indexed)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(key: Key('askodoxEyeChip-$i'), label: Text(c), onPressed: () => onChip!(c)),
                        ),
                    ]),
                  ),
                ),
              if (buttons.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    // Compact (demo test 2026-12-22: three full-size buttons stacked took half the screen).
                    for (final b in buttons)
                      b.main
                          ? FilledButton.icon(
                              key: Key(b.key),
                              style: _compact,
                              onPressed: b.onTap,
                              icon: Icon(b.icon ?? Icons.check_rounded, size: 18),
                              label: Text(b.label))
                          : OutlinedButton.icon(
                              key: Key(b.key),
                              style: _compact,
                              onPressed: b.onTap,
                              icon: Icon(b.icon ?? Icons.arrow_forward_rounded, size: 18),
                              label: Text(b.label)),
                  ]),
                ),
          ]),
        ),
      );
}
