import '../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/flags/askodox_release_phase.dart' show askodoxRouteShownNow;
import '../../core/navigation/link_door.dart';
import '../../core/navigation/top_route.dart';

import '../../core/providers/backend_providers.dart' show apiClientProvider;
import '../../core/startup/startup_hint.dart';
import '../../core/ui/ui_switches.dart';
import '../companion/companion_hub.dart' show AskodoxHubAction;
import '../home/application/conversation_archive.dart';
import '../home/presentation/askodox_primary_home_screen.dart' show askodoxAppActionRoute;
import '../../core/net/outbound_clicks.dart' show askodoxOpenOutside;
import '../../shared/widgets/rich_reply.dart' show askodoxPlainReply;
import '../pos/presentation/pos_shop_tool_screen.dart' show askodoxShopToolRoute, askodoxShopTools;
import '../test_guide/test_guide_logic.dart' show askodoxTestGuideProvider;
import 'eye_bar.dart';
import 'box_walk.dart';
import 'guide_help.dart';
import 'box_check.dart';
import 'box_kinds.dart';
import 'page_help_sheet.dart';
import 'page_questions.dart';
import 'page_says.dart';
import '../growth/data/growth_repository.dart' show AskodoxPlace;
import '../location/application/location_controller.dart' show deviceLocationGatewayProvider, locationControllerProvider;
import '../location/domain/geo_models.dart' show LocationPermissionStatus;
import '../location/presentation/map_pin_picker.dart';
import '../../shared/maps/place_row.dart' show AskodoxPickedPlaces;
import 'guide_watch.dart';
import 'guide_pages.dart';
import 'guide_sheet.dart';
import 'page_brain.dart';
import '../pos/data/pos_repository.dart' show AskodoxPosRepository, askodoxPosMap, askodoxPosRepositoryProvider;
import '../pos/data/pos_payment_alerts.dart'
    show
        AskodoxMyPhoneAlerts,
        askodoxAutoJoinStaffVoices,
        askodoxPayAlertHearsOnly,
        askodoxPayAlertJoinedKey,
        askodoxPaymentAlertsBridgeProvider,
        askodoxStaffVoicesJoining;
import '../money_home/pay_voice_first_logic.dart';
import '../money_home/pay_voice_memory.dart';
import '../../shared/widgets/page_boxes.dart';
import '../../shared/widgets/askodox_fill_bar.dart' show AskodoxFillField;
import '../../shared/widgets/askodox_guided_field.dart' show AskodoxGuidedField;
import 'in_app_guide.dart';
import '../../shared/widgets/chat_pins.dart' show askodoxShellTabRoutes;
import 'screen_help.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import '../page_feedback/page_feedback.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-11-26: no Guide chip, no guide button, no mics inside pages -- ONE "Ask" button on every page. The five
/// bottom-bar pages already carry the centre Ask; every other page gets this small button on its right edge. A tap
/// opens a small sheet ON that page: say or type what you need, the answer comes there (and is spoken) -- the person
/// is never sent to the chat room unless they choose it.
const askodoxAskShellRoots = {'/', '/money-home', '/mode', '/updates', '/profile'};

/// Where the Ask button shows: a page outside the bottom bar, not a private page (sign-in / payment), no keyboard
/// open, no walkthrough running.
bool askodoxAskShownOn(String pattern, String path, {double keyboard = 0, bool guiding = false}) =>
    askodoxAskEverywhereOn &&
    pattern.isNotEmpty &&
    !askodoxAskShellRoots.contains(pattern) &&
    !askodoxAskTalkPages.contains(pattern) &&
    !askodoxGuideIsPrivate(path) &&
    keyboard == 0 &&
    !guiding;

class AskodoxAskLayer extends ConsumerStatefulWidget {
  const AskodoxAskLayer({super.key, required this.child, this.router});
  final Widget child;
  final GoRouter? router;

  @override
  ConsumerState<AskodoxAskLayer> createState() => _AskodoxAskLayerState();
}

class _AskodoxAskLayerState extends ConsumerState<AskodoxAskLayer> {
  bool _queued = false;
  String? _voicePath;
  bool _open = false;

  // Owner 2026-12-04 (app audit): the tab covered list arrows while reading. While a page scrolls it shrinks to a thin
  // handle and comes back 1.5 s after the scrolling stops (a tap on the handle still asks).
  bool _slim = false;
  Timer? _back;

  // ---- The bar on every page (askodoxEyeBarOn, owner 2026-12-07) ----
  final _barFocus = FocusNode(debugLabel: 'askodoxEyeBar');

  /// The page's side tab: put aside while the page is touched, standing above the answer box.
  final _saysAway = ValueNotifier<bool>(false), _saysFoot = ValueNotifier<double>(0);
  final _lineBox = GlobalKey();
  double _lineTall = 0;

  void _measureLine() {
    if (!mounted) return;
    final tall = _eyeLine == null ? 0.0 : (_lineBox.currentContext?.size?.height ?? 0.0);
    if ((tall - _lineTall).abs() > 1) setState(() => _lineTall = tall);
  }
  late final List<OverlayEntry> _barEntries = [OverlayEntry(builder: (_) => const _EyeOverlayContent())];
  String _lastPattern = '';
  Timer? _pageTimer;
  Timer? _boxTimer;
  Timer? _lineTimer;

  /// Bumped by every line: an answer still waiting for its voice is never shown over a newer line.
  int _sayTurn = 0;
  String? _eyeLine;

  /// The eye line's one action (owner 2026-12-08): on an empty box, "నేనే నింపుతా" fills the page for them.
  VoidCallback? _eyeAction;
  List<String> _eyeChips = const [];
  ValueChanged<String>? _eyeChip;
  List<AskodoxEyeButton> _eyeButtons = const [];

  /// Runs when the eye line goes away (its time is up or the person closed it): a page's FIRST visit then opens the
  /// page's chat room with an example (owner 2026-12-08).
  VoidCallback? _lineDone;
  final _boxHelped = <FocusNode>{};

  // ---- Mistake while typing (owner 2026-12-16, box_check.dart): ONE watched box, the one that holds the cursor ----
  TextEditingController? _typing;
  Element? _typingBox;
  AskodoxCheckKind? _typingKind;
  String _typed = '';
  Timer? _typeTimer;
  Timer? _leftTimer;
  final _mutedBoxes = <TextEditingController>{};
  final _mistakesTold = <String>{};
  ({AskodoxBoxMistake what, Element box, TextEditingController controller, String text})? _mistake;

  /// The box guide running on the page in front (owner 2026-12-14): one box lit at a time.
  List<AskodoxWalkBox>? _walk;
  String _walkIntro = '';
  VoidCallback? _walkDone;

  /// Guide OFF: refusals per page (2 = one "సహాయం కావాలా?" line).
  final _refusals = <String, int>{};

  /// Box hints cost a model call: asked once per (page, box, language) while the app runs.
  final _hintCache = <String, ({String hint, List<String> chips})>{};

  /// Boxes put in from the person's own records when the page opened: (box, text before, value). అవును / సరిచెయ్యి / కాదు.
  List<(AskodoxFillField, String, String)> _prefilled = const [];
  bool _prefillOff = false;

  // ---- "ఈ పేజీ మీకు అర్థమైందా?" (owner 2026-12-09, page_feedback.dart) ----
  Timer? _feedbackTimer;
  Set<String>? _feedbackAsked;
  bool _feedbackAskedThisRun = false;
  DateTime? _feedbackLastAt;

  bool _onScroll(ScrollNotification n) {
    if (askodoxEyeBarOn) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification && (n.scrollDelta ?? 0).abs() > 0.5 && !_slim) {
      _back?.cancel();
      setState(() => _slim = true);
    } else if (n is ScrollEndNotification && _slim) {
      _back?.cancel();
      _back = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _slim = false);
      });
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    widget.router?.routerDelegate.addListener(_changed);
    if (askodoxEyeBarOn) {
      _barFocus.addListener(_redraw);
      FocusManager.instance.addListener(_focusMoved);
      AskodoxGuideNudges.instance.addListener(_nudged);
      AskodoxPageFeedback.instance.addListener(_jobDone);
      AskodoxPageFeedback.instance.explainAsked.addListener(_explainAsked);
      AskodoxEyeBarAway.now.addListener(_redraw);
      AskodoxSideMic.now.addListener(_redraw);
    }
  }

  @override
  void didUpdateWidget(covariant AskodoxAskLayer old) {
    super.didUpdateWidget(old);
    if (old.router != widget.router) {
      old.router?.routerDelegate.removeListener(_changed);
      widget.router?.routerDelegate.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _saysAway.dispose();
    _saysFoot.dispose();
    widget.router?.routerDelegate.removeListener(_changed);
    _back?.cancel();
    _pageTimer?.cancel();
    _boxTimer?.cancel();
    _lineTimer?.cancel();
    if (askodoxEyeBarOn) {
      FocusManager.instance.removeListener(_focusMoved);
      AskodoxGuideNudges.instance.removeListener(_nudged);
      AskodoxPageFeedback.instance.removeListener(_jobDone);
      AskodoxPageFeedback.instance.explainAsked.removeListener(_explainAsked);
      AskodoxEyeBarAway.now.removeListener(_redraw);
      AskodoxSideMic.now.removeListener(_redraw);
      if (_sideOpen) AskodoxSideMic.done = null;
    }
    _feedbackTimer?.cancel();
    _typingStops();
    _leftTimer?.cancel();
    _barFocus.removeListener(_redraw);
    _barFocus.dispose();
    super.dispose();
  }

  void _redraw() {
    if (!mounted) return;
    setState(() {});
    if (_barFocus.hasFocus) _offerQuestions();
  }

  /// The person tapped the empty bar: this page's ready questions, written (never spoken) above it. A tap answers at
  /// once; typing goes on as before. Never over another line.
  void _offerQuestions() {
    if (_eyeLine != null || _open || _walk != null || !_watching()) return;
    final pattern = _where().$1;
    final lang = _lang();
    if (lang != 'te' && lang != 'en') return; // other languages: the eye's long press opens them (translated there)
    final te = lang == 'te';
    final all = askodoxQuestionsFor(pattern);
    if (all.isEmpty) return;
    final few = all.take(3).toList();
    _say(te ? 'ఏం కావాలి? ఒకటి నొక్కండి, లేదా రాయండి.' : askodoxWordsFor('What do you need? Tap one, or type.'),
        speak: false,
        chips: [for (final q in few) q.ask(te)],
        onChip: (word) {
          _clearLine();
          _barFocus.unfocus();
          unawaited(_pageHelp(few.firstWhere((q) => q.ask(te) == word, orElse: () => few.first)));
        });
  }

  /// "ఈ పేజీ గురించి అడగండి": the page's ready questions (page_help_sheet.dart). Opens only when the person asks.
  /// [unclear] = asked from "అర్థం కాలేదు": the sheet also offers to say what is still not clear.
  Future<void> _pageHelp([AskodoxPageQuestion? first, bool unclear = false]) async {
    final nav = _navContext;
    final (pattern, path) = _where();
    if (nav == null || _open) return;
    askodoxHushGuide();
    final flows = askodoxFlowsOwnedBy(path).where(askodoxGuideAvailable).toList();
    final boxes = askodoxWalkBoxes().any((b) => (b.controller?.text.trim() ?? '').isEmpty);
    setState(() => _open = true);
    final next = await askodoxOpenPageHelp(nav,
        pattern: pattern, lang: _lang(), canShow: boxes || flows.isNotEmpty, canTell: unclear, first: first);
    if (!mounted) return;
    setState(() => _open = false);
    switch (next) {
      case AskodoxPageHelpNext.show:
        if (!_startWalk() && flows.isNotEmpty) ref.read(askodoxGuideProvider.notifier).start(flows.first);
      case AskodoxPageHelpNext.type:
        _barFocus.requestFocus();
      case AskodoxPageHelpNext.tell:
        await _advice(pattern, _lang());
      case null:
    }
  }

  /// Is the help's voice on (help modes, owner 2026-12-16)? OFF = lines are shown, not spoken.
  bool get _voiceOn => ref.read(askodoxGuideHelpProvider).voice;

  void _typingStops() {
    _typeTimer?.cancel();
    try {
      _typing?.removeListener(_typedMore);
    } catch (_) {} // its page is gone
    _typing = null;
    _typingBox = null;
    _typingKind = null;
    _typed = '';
  }

  /// The cursor moved: check the box it left, then watch the new one when its shape can be checked. Only what
  /// `box_check.dart` names; never a hidden / read-only box, the bar itself, or a box that shows its own error.
  void _watchTyping(FocusNode? node) {
    final ctx = node?.context;
    final editable = ctx?.findAncestorWidgetOfExactType<EditableText>();
    if (editable != null && identical(editable.controller, _typing)) return;
    if (_typing != null) {
      final left = (kind: _typingKind!, box: _typingBox!, controller: _typing!, value: _typed);
      _typingStops();
      // A moment later: a page that closed (Save, Cancel, back) took its box with it, and says nothing.
      _leftTimer?.cancel();
      _leftTimer = Timer(const Duration(milliseconds: 200), () => _checkBox(left.kind, left.box, left.controller, left.value));
    }
    if (ctx == null || editable == null || node == _barFocus || editable.obscureText || editable.readOnly) return;
    if (_open || _walk != null || !_watching() || !_guideAllows(AskodoxGuideKind.mistakes)) return;
    if (_mutedBoxes.contains(editable.controller)) return;
    if (ctx.findAncestorWidgetOfExactType<AskodoxGuidedField>() != null) return; // it corrects by itself
    Element? box;
    InputDecoration? deco;
    ctx.visitAncestorElements((above) {
      final w = above.widget;
      if (w is InputDecorator) {
        box = above;
        deco = w.decoration;
        return false;
      }
      return true;
    });
    final info = ctx.findAncestorWidgetOfExactType<AskodoxFieldGuideInfo>();
    final kind = askodoxCheckKind(deco?.labelText ?? info?.titleEn ?? deco?.hintText ?? '', editable.keyboardType);
    if (kind == null || box == null || editable.textInputAction == TextInputAction.search) return;
    _typing = editable.controller;
    _typingBox = box;
    _typingKind = kind;
    _typed = editable.controller.text;
    _typing!.addListener(_typedMore);
  }

  void _typedMore() {
    final c = _typing;
    final kind = _typingKind;
    if (c == null || kind == null || c.text == _typed) return; // only the cursor moved
    _typed = c.text;
    _typeTimer?.cancel();
    final now = _mistake;
    if (now != null && identical(now.controller, c)) {
      if (askodoxBoxMistake(kind, c.text) == null) askodoxHushGuide(); // right now: the card goes by itself
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _mistake = null);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    final box = _typingBox!;
    _typeTimer = Timer(askodoxMistakeAfter, () => _checkBox(kind, box, c, c.text));
  }

  /// "ఇలా కాదు": the ring + the card, said once per box and value. The value stays on the phone.
  Future<void> _checkBox(AskodoxCheckKind kind, Element box, TextEditingController controller, String value) async {
    if (!mounted || _open || _walk != null || !_watching() || !_guideAllows(AskodoxGuideKind.mistakes)) return;
    if (_mutedBoxes.contains(controller) || !box.mounted || !askodoxBoxOnScreen(box)) return;
    if (_eyeButtons.isNotEmpty) return; // a question is waiting for its answer (filled boxes: yes / change / no)
    final what = askodoxBoxMistake(kind, value);
    if (what == null || (box.widget as InputDecorator).decoration.errorText != null) return;
    if (!_mistakesTold.add('${identityHashCode(controller)}|$value')) return;
    final lang = _lang();
    var text = what.line(lang == 'te');
    var said = what.say(lang == 'te');
    if (lang != 'te' && lang != 'en') {
      final other = await ref.read(askodoxGuideSayProvider)(what.sayEn, lang);
      if (!mounted || !box.mounted) return;
      if (other.isNotEmpty) text = said = other;
      var now = value;
      try {
        now = controller.text;
      } catch (_) {}
      if (now != value) return; // written on meanwhile
    }
    _clearLine();
    setState(() => _mistake = (what: what, box: box, controller: controller, text: text));
    if (_voiceOn) unawaited(ref.read(askodoxGuideSpeakerProvider)(said, lang).catchError((_) {}));
  }

  /// Puts the cursor back into [box] (an [InputDecorator]'s element).
  void _focusBox(Element box) {
    if (!box.mounted) return;
    void visit(Element e) {
      final w = e.widget;
      if (w is EditableText) {
        w.focusNode.requestFocus();
        return;
      }
      e.visitChildren(visit);
    }

    box.visitChildren(visit);
  }

  void _mistakeCloses() {
    askodoxHushGuide();
    if (mounted) setState(() => _mistake = null);
  }

  // The router notifies while the app is still building a frame: redraw after it.
  void _changed() {
    // Another page: what was being said about the one before stops (a walkthrough / test run speaks its own steps).
    if (askodoxEyeBarOn && mounted) {
      final path = _where().$2;
      final moved = _voicePath != null && path != _voicePath;
      _voicePath = path;
      final ownVoice = ref.read(askodoxGuideProvider) != null ||
          (ref.exists(askodoxTestGuideProvider) && ref.read(askodoxTestGuideProvider) != null);
      if (moved && !ownVoice && askodoxGuideSpeechTurn != askodoxGuideHushedTurn) askodoxHushGuide();
    }
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The page really in front, pushed pages included (`askodoxTopRoute`).
  (String pattern, String path) _where() => askodoxTopRoute(widget.router);

  String _lang() =>
      _langOf(widget.router?.routerDelegate.navigatorKey.currentContext) ?? (mounted ? _langOf(context) : null) ?? 'en';

  /// The navigator's context can be half-way out while the router is rebuilt (sign-in state loads, staff mode);
  /// asking it for the language then throws "deactivated widget's ancestor" (demo world test 2026-12-19, ~20 pages).
  static String? _langOf(BuildContext? c) {
    if (c == null || !c.mounted) return null;
    try {
      return Localizations.maybeLocaleOf(c)?.languageCode;
    } catch (_) {
      return null;
    }
  }

  /// May the guide give this kind of help on the page in front by itself (the one switch + its kind + this page)?
  bool _guideAllows(AskodoxGuideKind kind) =>
      ref.read(askodoxGuideHelpProvider).allows(kind, _where().$1, on: ref.read(askodoxEyeOnProvider));

  /// Says a walk line aloud (real app only), in the screen's language.
  void _speakOnly(String line, {bool asked = false}) {
    if (!askodoxEyeWatchOn || line.trim().isEmpty || (!asked && !_voiceOn)) return;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _lang()).catchError((_) {}));
  }

  /// Owner 2026-12-14: light up the page's boxes one at a time. False = the page has no box to show.
  bool _startWalk({String intro = '', VoidCallback? done}) {
    if (!mounted || _walk != null) return false;
    final boxes = askodoxWalkBoxes();
    final empty = boxes.where((b) => (b.controller?.text.trim() ?? '').isEmpty).toList();
    if (empty.isEmpty) return false;
    _lineTimer?.cancel();
    setState(() {
      _eyeLine = null;
      _walk = boxes;
      _walkIntro = intro;
      _walkDone = done;
    });
    return true;
  }

  void _endWalk(bool confirmed) {
    askodoxHushGuide();
    final done = _walkDone;
    if (!mounted) return;
    setState(() {
      _walk = null;
      _walkDone = null;
    });
    done?.call();
  }

  /// The words of one box from the server's hint (cached per page + box + language), for the walk.
  Future<AskodoxWalkWords?> _walkWords(AskodoxWalkBox box) async {
    final lang = _lang();
    final key = '${_where().$1}|${box.label}|$lang';
    final keyboard = switch (box.field.kind) {
      'phone' => TextInputType.phone,
      'number' => TextInputType.number,
      _ => TextInputType.text,
    };
    final help = _hintCache[key] ?? await askodoxBoxHelp(ref.read(askodoxPosRepositoryProvider), box.label, keyboard, lang);
    if (help.hint.isNotEmpty || help.chips.isNotEmpty) _hintCache[key] = help;
    return AskodoxWalkWords(help.hint, help.chips.take(3).toList());
  }

  /// "ఈ పేజీ ఒక్కసారి చూపించు": what the page is for, then its boxes one by one -- whatever the switch says.
  Future<void> _showPageOnce() async {
    final help = askodoxEyeHelpFor(_where().$1);
    final lang = _lang();
    var line = '';
    if (help != null) {
      line = lang == 'te' || lang == 'en'
          ? askodoxEyePageLine(help, lang == 'te')
          : await ref.read(askodoxGuidePageLineProvider)(help.titleEn, help.stepsEn, lang);
    }
    if (!mounted) return;
    if (line.isNotEmpty) _speakOnly(line);
    if (!_startWalk(intro: line) && line.isNotEmpty) _say(line, always: true, speak: false, stays: const Duration(seconds: 40));
  }

  /// Press and hold the eye: this page once / the guide on this page / on all pages / all settings.
  Future<void> _quickSheet() async {
    final nav = _navContext;
    if (nav == null) return;
    final pattern = _where().$1;
    final te = _lang() == 'te';
    final what = await showModalBottomSheet<String>(
      context: nav,
      backgroundColor: AskodoxLook.sheet,
      showDragHandle: true,
      builder: (sheet) => Consumer(builder: (sheet, ref, _) {
        final on = ref.watch(askodoxEyeOnProvider);
        final help = ref.watch(askodoxGuideHelpProvider);
        return SafeArea(
          child: Column(key: const Key('askodoxGuideQuick'), mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              key: const Key('askodoxGuideQuickOnce'),
              leading: Icon(Icons.play_circle_outline_rounded, color: AskodoxLook.accentText),
              title: Text(te ? 'ఈ పేజీ ఒక్కసారి చూపించు' : askodoxWordsFor('Show this page once')),
              subtitle: Text(te ? 'పేజీ ఏంటో చెప్పి, ఒక్కో బాక్స్ చూపిస్తా' : askodoxWordsFor('What it is for, then each box')),
              onTap: () => Navigator.of(sheet).pop('once'),
            ),
            if (askodoxQuestionsFor(pattern).isNotEmpty)
              ListTile(
                key: const Key('askodoxGuideQuickAsk'),
                leading: Icon(Icons.help_outline_rounded, color: AskodoxLook.accentText),
                title: Text(te ? 'ఈ పేజీ గురించి అడగండి' : askodoxWordsFor('Ask about this page')),
                subtitle: Text(te ? 'తయారుగా ఉన్న ప్రశ్నలు, వెంటనే జవాబు' : askodoxWordsFor('Ready questions, answered at once')),
                onTap: () => Navigator.of(sheet).pop('ask'),
              ),
            SwitchListTile(
              key: const Key('askodoxGuideQuickAll'),
              value: on,
              title: Text(te ? 'అన్ని పేజీల్లో సహాయం' : askodoxWordsFor('Help on every page')),
              subtitle: Text(on
                  ? (te ? 'ఆన్ · ప్రతి పేజీలో చెప్తా, చూపిస్తా' : askodoxWordsFor('On · I tell and show on every page'))
                  : (te ? 'ఆఫ్ · మీరు అడిగితేనే చెప్తా' : askodoxWordsFor('Off · only when you ask'))),
              onChanged: (v) => Navigator.of(sheet).pop(v ? 'all_on' : 'all_off'),
            ),
            if (pattern.isNotEmpty)
              SwitchListTile(
                key: const Key('askodoxGuideQuickPage'),
                value: on && !help.offPages.contains(pattern),
                title: Text(te ? 'ఈ పేజీలో మాత్రమే సహాయం' : askodoxWordsFor('Help on this page')),
                onChanged: (v) => Navigator.of(sheet).pop(v ? 'page_on' : 'page_off'),
              ),
            ListTile(
              key: const Key('askodoxGuideQuickSettings'),
              leading: const Icon(Icons.tune_rounded),
              title: Text(te ? 'సహాయ మోడ్స్' : askodoxWordsFor('Help modes')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(sheet).pop('settings'),
            ),
          ]),
        );
      }),
    );
    if (!mounted || what == null) return;
    final notifier = ref.read(askodoxGuideHelpProvider.notifier);
    switch (what) {
      case 'ask':
        await _pageHelp();
      case 'once':
        await _showPageOnce();
      case 'all_on' || 'all_off':
        _eyeSwitched(what == 'all_on');
      case 'page_on':
        if (!ref.read(askodoxEyeOnProvider)) _eyeSwitched(true);
        await notifier.setPageOff(pattern, false);
      case 'page_off':
        await notifier.setPageOff(pattern, true);
        if (mounted) unawaited(_sayIn(askodoxGuideStoppedHereLine(false), askodoxGuideStoppedHereLine(true), always: true));
      case 'settings':
        widget.router?.push(Uri(path: '/me/guide-help', queryParameters: {if (pattern.isNotEmpty) 'from': pattern}).toString());
    }
  }

  /// First time (owner 2026-12-14): "ASKODOX మీకు కొత్తా?" -- అవును = guide ON, కాదు = OFF, సరిచెయ్యి = help modes
  /// open to choose each kind of help (asked again tomorrow if still unanswered). (owner 2026-12-20: no ఆపు)
  void _askNew(VoidCallback thenOn) {
    final te = _lang() == 'te';
    final notifier = ref.read(askodoxGuideHelpProvider.notifier);
    void answer(bool isNew) {
      unawaited(notifier.answered());
      unawaited(ref.read(askodoxEyeOnProvider.notifier).set(isNew));
      _clearLine();
      if (isNew) {
        thenOn();
      } else {
        _say(askodoxGuideNewAnswered(false, te), always: true);
      }
    }

    _say('${askodoxGuideNewQuestion(te)} ${askodoxGuideNewWhy(te)}', stays: const Duration(seconds: 40), buttons: [
      AskodoxEyeButton('askodoxGuideNewYes', askodoxWords(te, 'అవును, కొత్త', 'Yes, new'), () => answer(true), main: true),
      AskodoxEyeButton('askodoxGuideNewEdit', askodoxWords(te, 'నేనే ఎంచుకుంటా', 'Let me choose'), () {
        unawaited(notifier.askLater(DateTime.now()));
        _clearLine();
        widget.router?.push('/me/guide-help');
      }, icon: Icons.edit_rounded),
      AskodoxEyeButton('askodoxGuideNewNo', askodoxWords(te, 'అలవాటే', 'I know it'), () => answer(false), icon: Icons.close_rounded),
    ]);
  }

  Future<void> _ask(String pattern, String path) async {
    final navContext = widget.router?.routerDelegate.navigatorKey.currentContext;
    if (navContext == null || _open) return;
    final lang = _langOf(navContext) ?? _lang();
    _lineTimer?.cancel();
    setState(() {
      _open = true;
      _eyeLine = null; // the sheet takes over; its "line done" never fires a second room
      _eyeAction = null;
      _eyeChips = const [];
      _eyeButtons = const [];
      _lineDone = null;
    });
    AskodoxPageBoxes.snapshotScreen(); // every box of the page in front, before the sheet covers it
    final flow = await showModalBottomSheet<AskodoxGuideFlow>(
      context: navContext,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => AskodoxAskSheet(
          help: askodoxEyeHelpFor(pattern),
          path: path,
          pattern: pattern,
          te: lang == 'te',
          lang: lang),
    );
    AskodoxPageBoxes.clearSnapshot();
    if (!mounted) return;
    setState(() => _open = false);
    if (flow != null) ref.read(askodoxGuideProvider.notifier).start(flow);
  }

  /// + on the bar: a photo / video / file goes into the SAME chat (the chat reads pictures and files).
  Future<void> _plus() async {
    final navContext = widget.router?.routerDelegate.navigatorKey.currentContext;
    if (navContext == null) return;
    final te = _lang() == 'te';
    final action = await showModalBottomSheet<AskodoxHubAction>(
      context: navContext,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (a, icon, en, tel) in const [
            (AskodoxHubAction.camera, Icons.photo_camera_outlined, 'Take a photo', 'ఫోటో తీయండి'),
            (AskodoxHubAction.photos, Icons.photo_library_outlined, 'Photo from gallery', 'గ్యాలరీ నుంచి ఫోటో'),
            (AskodoxHubAction.video, Icons.videocam_outlined, 'Video', 'వీడియో'),
            (AskodoxHubAction.files, Icons.attach_file_rounded, 'File', 'ఫైల్'),
          ])
            ListTile(
              key: Key('askodoxEyeBarPlus-${a.name}'),
              leading: Icon(icon),
              title: Text(te ? tel : askodoxInWords(en)),
              onTap: () => Navigator.pop(ctx, a),
            ),
        ]),
      ),
    );
    if (action == null || !mounted) return;
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(action);
    widget.router?.go('/');
  }

  void _eyeSwitched(bool on) {
    unawaited(ref.read(askodoxEyeOnProvider.notifier).set(on));
    unawaited(ref.read(askodoxGuideHelpProvider.notifier).answered()); // the person chose: no new-account question
    unawaited(_sayIn(askodoxEyeSwitchLine(on, false), askodoxEyeSwitchLine(on, true), always: true));
  }

  /// Owner 2026-12-07 ("why only Telugu and English?"): the eye speaks the screen's language. Telugu / English lines
  /// are written in the app; any other language gets the English line put into it on the server (kept there).
  Future<void> _sayIn(String en, String te,
      {bool always = false,
      bool speak = true,
      VoidCallback? action,
      List<String> chips = const [],
      ValueChanged<String>? onChip,
      List<AskodoxEyeButton> buttons = const [],
      Duration stays = askodoxEyeLineStays}) async {
    final lang = _lang();
    if (lang == 'te' || lang == 'en') {
      _say(lang == 'te' ? te : en,
          always: always, speak: speak, action: action, chips: chips, onChip: onChip, buttons: buttons, stays: stays);
      return;
    }
    final said = await ref.read(askodoxGuideSayProvider)(en, lang);
    if (!mounted) return;
    _say(said.isEmpty ? en : said,
        always: always, speak: speak, action: action, chips: chips, onChip: onChip, buttons: buttons, stays: stays);
  }

  /// "అర్థం కాలేదు" under an explaining card of the page in front.
  void _explainAsked() {
    if (!mounted || _open) return;
    _clearLine();
    unawaited(_explainAfterNo(_where().$1, _lang()));
  }

  /// A page finished its main job (the step kit's ✓): ask a moment later, when the ✓ has been seen.
  void _jobDone() {
    if (mounted) unawaited(_countUse(_where().$1));
    if (!askodoxPageFeedbackOn || !askodoxEyeWatchOn || !mounted) return;
    final pattern = _where().$1;
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 1500), () => unawaited(_askFeedback(pattern)));
  }

  /// One finished job on [pattern] (owner 2026-12-14): after 3, "ఈ పేజీలో సహాయం ఆఫ్ చేయనా?" -- అవును = off on this
  /// page, సరిచెయ్యి = help modes for this page (choose which help stays), కాదు = asked again after 10. Never over
  /// another line.
  Future<void> _countUse(String pattern) async {
    if (pattern.isEmpty) return;
    final notifier = ref.read(askodoxGuideHelpProvider.notifier);
    await notifier.countUse(pattern);
    if (!mounted || !askodoxEyeWatchOn) return;
    if (!ref.read(askodoxGuideHelpProvider).offerStopDue(pattern, on: ref.read(askodoxEyeOnProvider))) return;
    await Future<void>.delayed(const Duration(seconds: 4));
    if (!mounted || _where().$1 != pattern || _eyeLine != null || _open || _walk != null) return;
    await notifier.offered(pattern);
    if (!mounted) return;
    final te = _lang() == 'te';
    unawaited(_sayIn(askodoxGuideOfferStopLine(false), askodoxGuideOfferStopLine(true),
        stays: const Duration(seconds: 25),
        buttons: [
          AskodoxEyeButton('askodoxGuideStopPageYes', askodoxWords(te, 'అవును, ఆఫ్', 'Yes, off'), () {
            unawaited(notifier.setPageOff(pattern, true));
            _clearLine();
            unawaited(_sayIn(askodoxGuideStoppedHereLine(false), askodoxGuideStoppedHereLine(true), always: true));
          }, main: true),
          AskodoxEyeButton('askodoxGuideStopPageEdit', askodoxWords(te, 'సహాయం సెట్టింగ్‌లు', 'Help settings'), () {
            _clearLine();
            widget.router?.push(Uri(path: '/me/guide-help', queryParameters: {'from': pattern}).toString());
          }, icon: Icons.edit_rounded),
          AskodoxEyeButton('askodoxGuideStopPageNo', askodoxWords(te, 'వద్దు, ఉంచు', 'Keep it'), _clearLine, icon: Icons.close_rounded),
        ]));
  }

  /// "ఈ పేజీ మీకు అర్థమైందా?" -- once per page, never on Home / private / camera pages, never over another line.
  Future<void> _askFeedback(String pattern) async {
    if (!mounted || !askodoxPageFeedbackOn || !askodoxEyeWatchOn || _where().$1 != pattern) return;
    if (await askodoxPageFeedbackIsOff() || !mounted) return;
    final api = ref.read(askodoxPageFeedbackApiProvider);
    try {
      _feedbackAsked ??= await api.asked().timeout(const Duration(seconds: 6));
    } catch (_) {
      return; // no answer = do not ask now (it may have been asked already)
    }
    if (!mounted) return;
    final (now, path) = _where();
    final asked = _feedbackAsked ?? <String>{};
    final keyboard = MediaQuery.maybeOf(context)?.viewInsets.bottom ?? 0;
    if (now != pattern ||
        !askodoxPageFeedbackAllowed(
            pattern: pattern,
            path: path,
            asked: asked,
            askedThisRun: _feedbackAskedThisRun,
            now: DateTime.now(),
            lastCardAt: _feedbackLastAt,
            busy: _open || _eyeLine != null || keyboard > 0)) {
      return;
    }
    _feedbackAskedThisRun = true;
    _feedbackLastAt = DateTime.now();
    asked.add(pattern);
    unawaited(api.markAsked(pattern).catchError((_) => null));
    final lang = _lang();
    final te = lang == 'te';
    await _sayIn(askodoxPageFeedbackQuestion(false), askodoxPageFeedbackQuestion(true),
        always: true,
        speak: false, // no page speaks by itself
        stays: askodoxPageFeedbackStays,
        buttons: askodoxPageFeedbackButtons(te, onYes: () {
          _clearLine();
          unawaited(api.send(pattern, understood: true, lang: lang).catchError((_) => null));
          unawaited(_sayIn(askodoxPageFeedbackThanks(false), askodoxPageFeedbackThanks(true), always: true, speak: false));
        }, onNotClear: () {
          _clearLine();
          unawaited(_explainAfterNo(pattern, lang));
        }, onNever: () {
          _clearLine();
          asked.add(askodoxPageFeedbackEverywhere);
          unawaited(askodoxPageFeedbackTurnOff());
          unawaited(api.markAsked(askodoxPageFeedbackEverywhere, never: true).catchError((_) => null));
          unawaited(_sayIn(askodoxPageFeedbackGone(false), askodoxPageFeedbackGone(true),
              always: true, speak: false, stays: const Duration(seconds: 4)));
        }));
  }

  /// "అర్థం కాలేదు": the page is explained at once, step by step; a page with no help of its own asks what is unclear.
  int? _unclearRow;
  Future<void> _explainAfterNo(String pattern, String lang) async {
    final api = ref.read(askodoxPageFeedbackApiProvider);
    _unclearRow = null;
    final explain = askodoxExplainPage(pattern);
    unawaited(api.send(pattern, understood: false, lang: lang).then((id) => _unclearRow = id).catchError((_) => null));
    if (explain == null) return _advice(pattern, lang);
    await _pageHelp(explain, true);
  }

  Future<void> _advice(String pattern, String lang) async {
    final nav = _navContext;
    if (nav == null || !nav.mounted) return;
    if (!mounted || _open) return;
    setState(() => _open = true);
    final sent = await showModalBottomSheet<bool>(
      context: nav,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => AskodoxPageAdviceSheet(page: pattern, lang: lang, feedbackId: _unclearRow),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (sent == true) {
      unawaited(_sayIn(askodoxPageFeedbackThanks(false), askodoxPageFeedbackThanks(true), always: true, speak: false));
    }
  }

  /// Show the line above the bar and say it (only in the real app, only with the eye open unless [always]).
  void _say(String line,
      {bool always = false,
      VoidCallback? action,
      List<String> chips = const [],
      ValueChanged<String>? onChip,
      List<AskodoxEyeButton> buttons = const [],
      VoidCallback? onDone,
      bool speak = true,
      bool asked = false,
      bool hear = false,
      Duration stays = askodoxEyeLineStays}) {
    if (line.trim().isEmpty || !mounted) return;
    if (!always && !ref.read(askodoxEyeOnProvider)) return;
    final turn = ++_sayTurn;
    // [asked] = the answer to the person's own question: always spoken (the eye only decides what it says by itself),
    // with the fast answer voice, and the words show when that voice starts (tester 2026-12-11: the voice came long
    // after the words) -- at most [askodoxAnswerTextWait] later.
    if (asked && speak && _voiceOn) {
      void show() {
        if (mounted && turn == _sayTurn) {
          _showLine(line, action: action, chips: chips, onChip: onChip, buttons: buttons, onDone: onDone, stays: stays);
        }
      }

      unawaited(ref
          .read(askodoxAnswerSpeakerProvider)(line, _lang())
          .timeout(askodoxAnswerTextWait)
          .catchError((_) {})
          .whenComplete(show));
      return;
    }
    _showLine(line, action: action, chips: chips, onChip: onChip, buttons: buttons, onDone: onDone, stays: stays);
    if (askodoxEyeWatchOn && speak && (hear || _voiceOn)) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _lang()).catchError((_) {}));
    }
  }

  void _showLine(String line,
      {VoidCallback? action,
      List<String> chips = const [],
      ValueChanged<String>? onChip,
      List<AskodoxEyeButton> buttons = const [],
      VoidCallback? onDone,
      Duration stays = askodoxEyeLineStays}) {
    _lineTimer?.cancel();
    setState(() {
      _eyeLine = line;
      if (chips.isNotEmpty) _saysAway.value = false;
      _eyeAction = action;
      _eyeChips = chips;
      _eyeChip = onChip;
      _eyeButtons = buttons;
      _lineDone = onDone;
    });
    _lineTimer = Timer(stays, () {
      if (mounted) _clearLine();
    });
  }

  void _clearLine() {
    _barAsks = false;
    final done = _lineDone;
    _lineTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _eyeLine = null;
      _eyeAction = null;
      _eyeChips = const [];
      _eyeButtons = const [];
      _lineDone = null;
    });
    done?.call();
  }

  /// [page] = the first-visit line of a page: it is said on Home too (owner 2026-12-07 "every place must speak"),
  /// where the bar itself is hidden because Home is the chat.
  /// [tools] = the map / day buttons of a place / time box: they stay without the eye (owner 2026-12-25).
  bool _watching({bool page = false, bool tools = false}) {
    if (!askodoxEyeWatchOn || !mounted || (!tools && !ref.read(askodoxEyeOnProvider))) return false;
    final (pattern, path) = _where();
    if (pattern.isEmpty || askodoxGuideIsPrivate(path)) return false;
    if (!page && askodoxEyeBarHiddenOn.contains(pattern)) return false;
    if (ref.read(askodoxGuideProvider) != null) return false; // a walkthrough is talking
    // A test run speaks its own steps (the provider only exists where the test card is mounted).
    if (ref.exists(askodoxTestGuideProvider) && ref.read(askodoxTestGuideProvider) != null) return false;
    return true;
  }

  /// Something the person did was refused (a POS / server "no"): say why, at once.
  void _nudged() {
    final nudge = AskodoxGuideNudges.instance.current;
    if (nudge == null || nudge.kind != 'error') return;
    if (!_watching() || !_guideAllows(AskodoxGuideKind.mistakes)) {
      _stuck(nudge.messageEn, nudge.messageTe);
      return;
    }
    final en = askodoxEyeErrorLine(nudge.messageEn, false);
    final te = askodoxEyeErrorLine(nudge.messageTe, true);
    final page = _where().$1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AskodoxGuideNudges.instance.clear();
      unawaited(_sayIn(en, te));
      unawaited(askodoxEyeReport(ref.read(apiClientProvider), page: page, kind: 'refused', message: nudge.messageEn,
          lang: _lang()));
    });
    WidgetsBinding.instance.ensureVisualUpdate(); // a post-frame callback alone waits for some other frame
  }

  /// Guide OFF (owner 2026-12-14): the person was refused twice on one page -- one line "సహాయం కావాలా?" with the
  /// reason; అవును = this page once (what it is for + its boxes), కాదు = nothing more on this page.
  void _stuck(String whyEn, String whyTe) {
    if (!askodoxEyeShown || !askodoxEyeWatchOn || !mounted || _walk != null) return;
    final (pattern, path) = _where();
    if (pattern.isEmpty || askodoxGuideIsPrivate(path)) return;
    if (ref.read(askodoxGuideProvider) != null) return;
    final n = (_refusals[pattern] ?? 0) + 1;
    _refusals[pattern] = n;
    if (n != askodoxGuideStuckAfter) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AskodoxGuideNudges.instance.clear();
      if (!mounted || _where().$1 != pattern) return;
      final te = _lang() == 'te';
      final en = askodoxEyeTechnical(whyEn) ? '' : whyEn;
      final tw = askodoxEyeTechnical(whyTe) ? '' : whyTe;
      unawaited(_sayIn(askodoxGuideStuckLine(en, false), askodoxGuideStuckLine(tw, true),
          always: true,
          stays: const Duration(seconds: 30),
          buttons: [
            AskodoxEyeButton('askodoxGuideStuckYes', askodoxWords(te, 'చూపించు', 'Show me'), () {
              _clearLine();
              unawaited(_showPageOnce());
            }, main: true),
            AskodoxEyeButton('askodoxGuideStuckNo', askodoxWords(te, 'వద్దు', 'No'), _clearLine, icon: Icons.close_rounded),
          ]));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The person stopped on an empty box of the page: after a while, say what to write in it (once per box).
  void _focusMoved() {
    _boxTimer?.cancel();
    _watchTyping(FocusManager.instance.primaryFocus);
    if (_open || _walk != null) return; // the chat room's own box never gets box help; the walk speaks for itself
    final node = FocusManager.instance.primaryFocus;
    final ctx = node?.context;
    if (node == null || ctx == null || node == _barFocus || _boxHelped.contains(node)) return;
    final editable = ctx.findAncestorWidgetOfExactType<EditableText>();
    if (editable == null || editable.obscureText || editable.readOnly) return;
    // Owner phone 2026-12-09 ("location must be taken with the map"): a place / time box shows its map / day
    // buttons at once; other boxes wait for the person to stop.
    final quick = const {AskodoxBoxKind.place, AskodoxBoxKind.time}.contains(askodoxBoxKind(
        '${(ctx.findAncestorWidgetOfExactType<TextField>()?.decoration?.labelText) ?? ''} '
        '${(ctx.findAncestorWidgetOfExactType<TextField>()?.decoration?.hintText) ?? ''}',
        editable.keyboardType));
    _boxTimer = Timer(quick ? const Duration(milliseconds: 250) : askodoxEyeIdleBox, () async {
      // No eye in the app: only the map / day buttons, written and never spoken, with no server call.
      final tools = !askodoxEyeShown && quick;
      if (!_watching(tools: tools) || _open || _walk != null || _mistake != null) return;
      if (FocusManager.instance.primaryFocus != node) return;
      if (!tools && !_guideAllows(AskodoxGuideKind.boxes)) return;
      final here = node.context;
      if (here == null || !here.mounted || editable.controller.text.trim().isNotEmpty) return;
      // Owner phone 2026-12-10: a shop-name box of a page NOT in front was spoken on the pages screen. Only a box the
      // person can see gets help.
      if (!askodoxBoxOnScreen(here)) return;
      final info = here.findAncestorWidgetOfExactType<AskodoxFieldGuideInfo>();
      final deco = here.findAncestorWidgetOfExactType<TextField>()?.decoration;
      final label = deco?.labelText ?? deco?.hintText ?? '';
      _boxHelped.add(node);
      final lang = _lang();
      final te = lang == 'te';
      final title = info == null ? label : (te ? info.titleTe : askodoxInWords(info.titleEn));
      // Owner 2026-12-08: the box's KIND decides how it is filled -- a place gets the map / current place, a time
      // gets day chips; one line for every box was wrong. A search box is the person's own question: left alone.
      final kind = askodoxBoxKind('$title ${deco?.hintText ?? ''}', editable.keyboardType);
      if (kind == AskodoxBoxKind.search) return;
      String line(bool te) => askodoxEyeBoxLine(
          label: info == null ? label : (te ? info.titleTe : askodoxInWords(info.titleEn)),
          help: info == null ? '' : (te ? info.te : askodoxInWords(info.en)),
          example: info == null ? '' : ((te ? info.exampleTe : askodoxInWords(info.exampleEn)) ?? ''),
          te: te);
      final (pattern, path) = _where();
      // Owner 2026-12-08 ("how many times did I tell you"): every box says what to write and how much, and shows
      // ready answers -- the person's own value when ASKODOX knows it, else likely choices. One tap fills the box.
      final cacheKey = '$pattern|$title|$lang';
      final help = tools
          ? (hint: '', chips: const <String>[])
          : _hintCache[cacheKey] ??
              await askodoxBoxHelp(ref.read(askodoxPosRepositoryProvider), title, editable.keyboardType, lang);
      if (help.hint.isNotEmpty || help.chips.isNotEmpty) _hintCache[cacheKey] = help;
      if (!mounted || FocusManager.instance.primaryFocus != node || editable.controller.text.trim().isNotEmpty) return;
      void fillPage() => unawaited(_lineFill());

      void pick(String value) {
        try {
          editable.controller.value =
              TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
        } catch (_) {} // the page went away meanwhile
        _clearLine();
      }

      var chips = help.chips;
      var buttons = const <AskodoxEyeButton>[];
      if (kind == AskodoxBoxKind.place) {
        final saved = [
          for (final l in ref.read(locationControllerProvider).locations)
            if ((l.address.trim().isNotEmpty ? l.address : l.name).trim().isNotEmpty)
              (l.address.trim().isNotEmpty ? l.address : l.name).trim(),
        ];
        chips = {...help.chips, ...saved}.take(4).toList();
        buttons = [
          AskodoxEyeButton('askodoxEyePlaceHere', te ? 'ఇప్పుడున్న చోటు' : askodoxWordsFor('Where I am now'),
              () => unawaited(_pickPlace(title, pick, editable.controller, here: true)),
              icon: Icons.my_location_rounded),
          AskodoxEyeButton('askodoxEyePlaceMap', te ? 'మ్యాప్‌లో ఎంచుకో' : askodoxWordsFor('Pick on the map'),
              () => unawaited(_pickPlace(title, pick, editable.controller)),
              icon: Icons.map_outlined),
        ];
      } else if (kind == AskodoxBoxKind.time) {
        chips = askodoxTimeChoices(DateTime.now(), te);
        buttons = [
          AskodoxEyeButton('askodoxEyeOtherDay', te ? 'వేరే రోజు' : askodoxWordsFor('Another day'), () => unawaited(_pickTime(pick, te)),
              icon: Icons.event_rounded),
        ];
      }
      if (tools) {
        unawaited(_sayIn('Fill it from here, or type it.', 'ఇక్కడి నుంచి నింపండి, లేదా రాయండి.',
            always: true, speak: false, chips: chips, onChip: pick, buttons: buttons));
      } else if (help.hint.isNotEmpty) {
        _say(help.hint, action: fillPage, chips: chips, onChip: pick, buttons: buttons);
      } else {
        unawaited(_sayIn(line(false), line(true), action: fillPage, chips: chips, onChip: pick, buttons: buttons));
      }
    });
  }

  BuildContext? get _navContext => widget.router?.routerDelegate.navigatorKey.currentContext;

  /// "Where I am now" reads the phone's position ONCE (the app's own location is never changed) and opens the map
  /// there; "Pick on the map" opens it as it is. The person confirms on the map with one tap.
  Future<void> _pickPlace(String title, ValueChanged<String> pick, TextEditingController box, {bool here = false}) async {
    final nav = _navContext;
    if (nav == null) return;
    AskodoxPlace? start;
    if (here) {
      try {
        final gate = ref.read(deviceLocationGatewayProvider);
        if (await gate.ensurePermission() == LocationPermissionStatus.granted) {
          final p = await gate.getCurrentPosition();
          if (p != null) start = AskodoxPlace(latitude: p.latitude, longitude: p.longitude, label: '');
        }
      } catch (_) {}
    }
    if (!mounted || !nav.mounted) return;
    final near = ref.read(locationControllerProvider);
    final place = await AskodoxMapPinPicker.open(nav,
        title: title.isEmpty ? 'Location' : title,
        initial: start,
        center: near.hasPlace ? (near.centre.latitude, near.centre.longitude) : null);
    final label = place?.label.trim() ?? '';
    if (place == null || label.isEmpty) return;
    AskodoxPickedPlaces.keep(box, place); // the page gets the point too, not only the words
    pick(label);
  }

  /// "Another day": the phone's own date + time pickers, written back as plain words.
  Future<void> _pickTime(ValueChanged<String> pick, bool te) async {
    final nav = _navContext;
    if (nav == null) return;
    final now = DateTime.now();
    final day = await showDatePicker(
        context: nav, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: now);
    if (day == null || !nav.mounted) return;
    final time = await showTimePicker(context: nav, initialTime: const TimeOfDay(hour: 9, minute: 0));
    if (time == null) return;
    pick(askodoxTimeWords(DateTime(day.year, day.month, day.day, time.hour, time.minute), te));
  }

  /// A page opened: boxes the person already answered (sign-up interview, profile, shop) are put in from THEIR OWN
  /// records -- no model call; only business facts, never another person's box (owner 2026-12-08, Goldfish review).
  Future<void> _prefill(String pattern, String path) async {
    _prefilled = const [];
    if (_prefillOff || _open || !askodoxPrefillPage(pattern) || !askodoxEyeBarShownOn(pattern, path) || !_watching()) {
      return;
    }
    AskodoxPageBoxes.snapshotScreen();
    final boxes = [
      for (final f in AskodoxPageBoxes.current())
        if (f.kind != 'search' && f.controller != null && f.controller!.text.trim().isEmpty) f
    ];
    AskodoxPageBoxes.clearSnapshot();
    if (boxes.isEmpty) return;
    try {
      final out = await ref
          .read(askodoxPosRepositoryProvider)
          .formFill([
            for (final f in boxes) {'key': f.key, 'label': f.label, 'kind': f.kind, 'options': f.options, 'value': ''}
          ], '', locale: _lang(), want: 'records')
          .timeout(const Duration(seconds: 8));
      if (!mounted || _open || _where().$1 != pattern) return;
      final values = askodoxPosMap(out['values']);
      final done = <(AskodoxFillField, String, String)>[];
      for (final f in boxes) {
        final v = values[f.key];
        final c = f.controller;
        if (v == null || c == null || '$v'.trim().isEmpty) continue;
        try {
          if (c.text.trim().isNotEmpty) continue; // the person typed meanwhile: theirs wins
          askodoxPutBox(f, '$v');
          done.add((f, '', '$v'));
        } catch (_) {}
      }
      _prefilled = done;
    } catch (_) {}
  }

  void _undoPrefill() {
    for (final (f, before, _) in _prefilled) {
      try {
        askodoxPutBox(f, before);
      } catch (_) {}
    }
    _prefilled = const [];
  }

  void _sayPrefilled({bool later = false}) {
    final done = _prefilled;
    if (done.isEmpty) return;
    if (later) {
      // after the page line has been read
      _lineDone = () => _sayPrefilled();
      return;
    }
    final te = _lang() == 'te';
    final names = done.map((d) => d.$1.label).take(4).join(', ');
    final line = te ? 'మీ పరిచయం నుంచి నింపాను: $names. సరేనా?' : askodoxFill('I filled these from what you told me: {0}. Is that right?', [names]);
    _say(line, stays: const Duration(seconds: 30), buttons: [
      AskodoxEyeButton('askodoxPrefillYes', te ? 'అవును' : askodoxWordsFor('Yes'), () {
        _prefilled = const [];
        _clearLine();
      }, main: true),
      // సరిచెయ్యి (registry key 'askodoxPrefillNo' kept: its old job, the old values back, is part of this one): the
      // boxes go back and the bar opens for the right words ("పేరు Sri Chicken" fills that box).
      AskodoxEyeButton('askodoxPrefillNo', te ? 'సరిచెయ్యి' : askodoxWordsFor('Change'), () {
        _undoPrefill();
        _clearLine();
        _barFocus.requestFocus();
        _say(te ? 'సరైనది చెప్పండి లేదా రాయండి, నేను బాక్స్‌లో పెడతా.' : askodoxWordsFor('Say or type the right one, I will put it in the box.'),
            speak: false);
      }, icon: Icons.edit_rounded),
      // కాదు (registry key 'askodoxPrefillStop' moved here): the old values back, no more filling while the app runs.
      AskodoxEyeButton('askodoxPrefillStop', te ? 'కాదు' : askodoxWordsFor('No'), () {
        _undoPrefill();
        _prefillOff = true; // not again while the app runs
        _clearLine();
      }, icon: Icons.close_rounded),
    ]);
  }

  /// First visit (owner 2026-12-09): "ఈ పేజీ గురించి చెప్పనా?" -- yes = [line] once, no = the box closes.
  void _offerExplain(String line) {
    final lang = _lang();
    final te = lang == 'te';
    // Owner 2026-12-14: a page with empty boxes gets them shown one at a time after the yes.
    final boxes = _guideAllows(AskodoxGuideKind.boxes) &&
        askodoxWalkBoxes().any((b) => (b.controller?.text.trim() ?? '').isEmpty);
    void said() {
      if (boxes) {
        _clearLine();
        _speakOnly(line);
        if (_startWalk(intro: line, done: _sayPrefilled)) return;
      }
      _say(line, always: true, stays: const Duration(seconds: 40));
      _sayPrefilled(later: true);
    }

    Future<void> ask() async {
      var q = te
          ? (boxes ? 'ఈ పేజీ గురించి చెప్పనా? ఒక్కో బాక్స్ చూపించి ఏం రాయాలో చెప్తా.' : 'ఈ పేజీ గురించి చెప్పనా?')
          : (boxes && lang == 'en'
              ? 'Shall I explain this page? I will show each box and what to write.'
              : 'Shall I explain this page?');
      var yes = te ? 'అవును' : askodoxWordsFor('Yes');
      var no = te ? 'వద్దు' : askodoxWordsFor('No');
      if (!te && lang != 'en') {
        final got = await ref.read(askodoxGuideSayProvider)('$q | $yes | $no', lang);
        final parts = got.split('|').map((x) => x.trim()).toList();
        if (parts.length == 3 && parts.every((x) => x.isNotEmpty)) (q, yes, no) = (parts[0], parts[1], parts[2]);
        if (!mounted) return;
      }
      _say(q, stays: const Duration(seconds: 20), buttons: [
        AskodoxEyeButton('askodoxEyeExplainYes', yes, said, main: true),
        AskodoxEyeButton('askodoxEyeExplainNo', no, () {
          _clearLine();
          _sayPrefilled();
        }, icon: Icons.close_rounded),
      ]);
    }

    unawaited(ask());
  }

  /// The round AI button of the small box: on a page with empty boxes ASKODOX fills them (yes / change / no); on any
  /// other page it says what the page is for.
  Future<void> _lineAi() async {
    AskodoxPageBoxes.snapshotScreen();
    final empty = AskodoxPageBoxes.current()
        .any((f) => f.kind != 'search' && f.controller != null && f.controller!.text.trim().isEmpty);
    AskodoxPageBoxes.clearSnapshot();
    if (empty) {
      await _lineFill();
      return;
    }
    final help = askodoxEyeHelpFor(_where().$1);
    if (help == null) return;
    final lang = _lang();
    final line = lang == 'te' || lang == 'en'
        ? askodoxEyePageLine(help, lang == 'te')
        : await ref.read(askodoxGuidePageLineProvider)(help.titleEn, help.stepsEn, lang);
    if (mounted && line.isNotEmpty) _say(line, always: true, stays: const Duration(seconds: 40));
  }

  /// Owner 2026-12-09: "I will fill it" happens in the small box -- no second chat room. Filled boxes come with
  /// yes / change / no; boxes nothing could fill are named, with likely answers as chips.
  Future<void> _lineFill([String words = '']) async {
    final te = _lang() == 'te';
    _say(te ? 'నింపుతున్నా…' : askodoxWordsFor('Filling…'), always: true, speak: false);
    final got = await _fillBoxes(words, forMe: true);
    if (!mounted) return;
    if (got == null) {
      _say(te ? 'ఈ పేజీలో నింపే బాక్సులు లేవు.' : askodoxWordsFor('There are no boxes to fill on this page.'), always: true);
      return;
    }
    _showFilled(got);
  }

  /// Words on the bar (owner 2026-12-09): fill this page's boxes from them, else answer about the page -- in the
  /// small box above the bar, spoken. Nothing found = one button to take the words to the chat.
  /// [answers] = a tapped answer to the bar's own question.
  /// [chip] = a chip of the page (page_says.dart): never put into a box, and it never leaves the page by itself.
  Future<void> _lineAsk(String words, {bool answers = false, bool chip = false}) async {
    final question = words.trim();
    if (question.isEmpty) return;
    // While the bar's own question is open, the words answer it: never a box of the page, never another reader.
    final answering = askodoxPageBrainOn && (answers || _barAsks);
    _barAsks = false;
    final asked = Stopwatch()..start();
    final (pattern, path) = _where();
    final lang = _lang();
    final te = lang == 'te';
    _say(te ? 'ఆలోచిస్తున్నా…' : askodoxWordsFor('Thinking…'), always: true, speak: false);
    // A page with the side mic has one box, a note to the shop: words said there are asked, never put into it by a guess.
    final got = answering || chip || AskodoxSideMic.now.value.contains(pattern) ? null : await _fillBoxes(question);
    if (!mounted) return;
    if (got != null && got.done.isNotEmpty) {
      _barTalk.clear(); // a later yes is about these boxes, not about something asked before them
      _showFilled(got);
      return;
    }
    final shop = askodoxShopOfPath(path);
    final doer = answering || chip ? null : AskodoxEyeBarWords.askerFor(pattern);
    if (doer != null) {
      final did = await doer(question);
      if (!mounted) return;
      if (did != null) {
        _barTalk.clear();
        if (did.isEmpty) {
          _clearLine();
        } else {
          _say(did, always: true, asked: true, stays: const Duration(seconds: 60));
        }
        return;
      }
    }
    final help = askodoxEyeHelpFor(pattern);
    final front = AskodoxSideMic.now.value.contains(pattern) ? AskodoxSideMic.about : const <String>[];
    if (askodoxPageBrainOn &&
        await _fromBrain(question, lang, help?.title(te) ?? '', front.isNotEmpty ? front : (help?.steps(te) ?? const []), shop,
            stay: chip || front.isNotEmpty)) {
      return;
    }
    if (!mounted) return;
    _barTalk.clear();
    if (askodoxPageBrainOn && asked.elapsed > const Duration(seconds: 15)) {
      _offerChat(question, te); // slow net: no second long wait
      return;
    }
    final pick = ref.read(askodoxGuidePagePickProvider);
    final pages = await ref.read(askodoxGuidePagesProvider)(path);
    if (!mounted) return;
    pick.start(pages, shop: shop);
    final answer = await ref.read(askodoxGuideAnswererProvider)(
        question,
        help?.title(te) ?? path,
        help?.steps(te) ?? const <String>[],
        [for (final f in askodoxGuideFlows.where(askodoxGuideAvailable)) te ? f.titleTe : askodoxInWords(f.titleEn)],
        lang);
    if (!mounted) return;
    final page = pick.picked;
    if (page != null && !askodoxAlreadyOn(_where().$2, page.route)) {
      final name = te ? page.te : askodoxInWords(page.en);
      if (pick.open) {
        _openPage(page.route);
        // The page comes first; the words come on it (a page change hushes the voice of the page before).
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (!mounted) return;
        final line = answer.isNotEmpty ? answer : (te ? '"$name" పేజీ తెరిచాను.' : askodoxFill('I opened "{0}".', [name]));
        _say(line, always: true, asked: true, stays: _overPage(line));
        return;
      }
      _say(answer.isNotEmpty ? answer : name, always: true, asked: true, stays: const Duration(seconds: 60), buttons: [
        AskodoxEyeButton('askodoxEyeOpenPage', te ? '$name తెరువు' : askodoxFill('Open {0}', [name]), () {
          _clearLine();
          _openPage(page.route);
        }, icon: Icons.arrow_forward_rounded, main: true),
      ]);
      return;
    }
    final flow = askodoxFlowForQuestion(question);
    if (answer.isNotEmpty) {
      _say(answer, always: true, asked: true, stays: const Duration(seconds: 60), buttons: [
        if (flow != null && askodoxGuideAvailable(flow))
          AskodoxEyeButton('askodoxEyeShowMe', te ? 'చూపించు' : askodoxWordsFor('Show me'), () {
            _clearLine();
            ref.read(askodoxGuideProvider.notifier).start(flow);
          }, icon: Icons.touch_app_rounded, main: true),
      ]);
      return;
    }
    _offerChat(question, te);
  }

  void _offerChat(String question, bool te, {String? line}) {
    _say(line ?? (te ? 'దీనికి ఇక్కడ జవాబు దొరకలేదు. చాట్‌లో అడగనా?' : askodoxWordsFor('No answer for this here. Ask it in the chat?')),
        always: true,
        stays: const Duration(seconds: 30),
        buttons: [
          AskodoxEyeButton('askodoxEyeToChat', te ? 'చాట్‌లో అడుగు' : askodoxWordsFor('Ask in the chat'), () {
            _clearLine();
            ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(question);
            widget.router?.go('/');
          }, icon: Icons.chat_bubble_outline_rounded, main: true),
        ]);
  }

  /// What was said on the bar and answered by the chat's brain, oldest first; forgotten after a quarter of an hour.
  final List<(String, String)> _barTalk = [];
  DateTime _barTalkAt = DateTime.fromMillisecondsSinceEpoch(0);
  static final _link = RegExp(r'\[([^\]]*)\]\((https?://[^)\s]+)\)');

  /// The answer in front asks something back (its chips are shown, or it holds a question).
  bool _barAsks = false;

  /// `/my-shop/<tool>` opens the shop chosen on Home; said on a page of one shop, it means THAT shop.
  String _ofShop(String route, String shop) {
    final uri = Uri.parse(route);
    if (shop.isEmpty || uri.pathSegments.length != 2 || uri.pathSegments.first != 'my-shop') return route;
    final tool = uri.pathSegments.last;
    return askodoxShopTools.containsKey(tool) ? askodoxShopToolRoute(tool, shop, uri.query) : route;
  }

  /// The Home chat's own brain answers here (owner 2026-12-25: one AI). False = it gave nothing.
  Future<bool> _fromBrain(String question, String lang, String title, List<String> steps, String shop, {bool stay = false}) async {
    if (DateTime.now().difference(_barTalkAt) >= const Duration(minutes: 15)) _barTalk.clear();
    final from = _where().$2;
    final pages = await ref.read(askodoxGuidePagesProvider)(from);
    if (!mounted) return true;
    final said = await ref.read(askodoxPageBrainProvider)(AskodoxPageAsk(
        words: question, lang: lang, title: title, steps: steps, shop: shop, history: List.of(_barTalk),
        // The page they are on is not one to open.
        pages: [for (final p in pages) if (!askodoxAlreadyOn(from, p.route)) (p.key, p.en)]));
    if (!mounted) return true;
    if (said == null) return false;
    final stayed = _where().$2 == from;
    if (said.toChat) {
      _barTalk.clear();
      AskodoxPageBoxes.snapshotScreen();
      final typed = AskodoxPageBoxes.current().any((f) => f.kind != 'search' && (f.controller?.text.trim() ?? '').isNotEmpty);
      AskodoxPageBoxes.clearSnapshot();
      if (!stayed || typed || stay) {
        // Going to the chat leaves this page: never with a half-filled form, never after they moved on.
        final te = lang == 'te';
        _offerChat(question, te,
            line: te ? 'ఇది చాట్‌లో చూపిస్తాను. వెళ్దామా?' : askodoxWordsFor('I will show this in the chat. Shall we go there?'));
        return true;
      }
      _clearLine();
      ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(question);
      widget.router?.go('/');
      return true;
    }
    final action = said.action;
    var route = '';
    for (final p in pages) {
      if (p.key == said.openPage) route = p.route;
    }
    if (route.isEmpty && action != null && !action.stay && askodoxRouteShownNow(action.route)) {
      route = _ofShop(askodoxAppActionRoute(action.route, question), shop);
    }
    if (said.reply.isEmpty && route.isEmpty) return false;
    _barTalk.add(('user', question));
    if (said.reply.isNotEmpty) _barTalk.add(('assistant', said.reply));
    if (_barTalk.length > 10) _barTalk.removeRange(0, _barTalk.length - 10);
    _barTalkAt = DateTime.now();
    final opens = route.isNotEmpty && stayed && !askodoxAlreadyOn(from, route);
    if (opens) {
      _openPage(route);
      // The page comes first; the words come on it (a page change hushes the voice of the page before).
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return true;
    }
    if (said.wrote && stayed && !opens) _readAgain(from);
    if (said.reply.isEmpty) {
      _clearLine();
      return true;
    }
    // A link (the UPI QR page, a WhatsApp reminder) is a button; the line and the voice carry only words.
    final links = [
      for (final m in _link.allMatches(said.reply))
        if (Uri.tryParse(m.group(2)!) case final Uri uri) (m.group(1)!.trim(), uri)
    ];
    final line = askodoxPlainReply(said.reply.replaceAllMapped(_link, (m) => m.group(1)!));
    _say(line,
        always: true,
        asked: true,
        stays: opens && said.chips.isEmpty && links.isEmpty && !line.contains('?') ? _overPage(line) : const Duration(seconds: 60),
        chips: said.chips.take(4).toList(),
        onChip: (v) => unawaited(_lineAsk(v, answers: true)),
        buttons: [
          for (final (i, (label, uri)) in links.take(2).indexed)
            AskodoxEyeButton('askodoxEyeLink-$i', label.isEmpty ? (lang == 'te' ? 'తెరువు' : 'Open') : label,
                () => unawaited(askodoxOpenOutside(null, uri, source: 'page_bar')),
                icon: Icons.open_in_new_rounded, main: i == 0),
        ]);
    _barAsks = said.chips.isNotEmpty || said.reply.contains('?');
    return true;
  }

  /// "Ravi paid 200" was written while Ravi still stands in the list in front (owner 2026-12-28: saying it is enough): the same
  /// page opens fresh in its own place. Only pages whose work is said there, and never over something half typed.
  void _readAgain(String path) {
    if (!askodoxPageSaysOn || askodoxPageSays[_where().$1]?.example == null) return;
    AskodoxPageBoxes.snapshotScreen();
    final typed = AskodoxPageBoxes.current().any((f) => f.kind != 'search' && (f.controller?.text.trim() ?? '').isNotEmpty);
    AskodoxPageBoxes.clearSnapshot();
    if (!typed) unawaited(widget.router?.pushReplacement<Object?>(path));
  }

  /// Opens a page picked by the AI: a bottom-bar tab is gone to, any other page goes on top (Back comes back here).
  /// How long the words stay on a page the bar just opened: they lie over that page's own buttons (owner's phone
  /// 2026-12-25), so "opening it" goes by itself; a real answer stays long enough to read.
  static Duration _overPage(String line) => Duration(seconds: line.length <= 60 ? 4 : 15);

  void _openPage(String route) {
    final router = widget.router;
    if (router == null) return;
    if (askodoxShellTabRoutes.contains(route.split('?').first)) {
      router.go(route);
    } else {
      unawaited(router.push<Object?>(route));
    }
  }

  /// Puts the person's words / records into this page's boxes. Null = the page has no boxes.
  Future<({List<(AskodoxFillField, String, String)> done, List<(AskodoxFillField, List<String>)> guesses, List<String> unknown})?>
      _fillBoxes(String words, {bool forMe = false}) async {
    AskodoxPageBoxes.snapshotScreen();
    final boxes = [for (final f in AskodoxPageBoxes.current()) if (f.kind != 'search' && f.controller != null) f];
    AskodoxPageBoxes.clearSnapshot();
    if (boxes.isEmpty) return null;
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).formFill([
        for (final f in boxes)
          {'key': f.key, 'label': f.label, 'kind': f.kind, 'options': f.options, 'value': f.controller?.text ?? ''}
      ], words, locale: _lang(), want: forMe ? 'fill' : '').timeout(const Duration(seconds: 25));
      final values = askodoxPosMap(out['values']);
      final forMeToo = forMe || '${out['intent'] ?? ''}' == 'fill_for_me';
      final done = <(AskodoxFillField, String, String)>[];
      for (final f in boxes) {
        final v = values[f.key];
        final c = f.controller;
        if (v == null || c == null || '$v'.trim().isEmpty) continue;
        try {
          done.add((f, c.text, '$v'));
          askodoxPutBox(f, '$v');
        } catch (_) {}
      }
      final guessMap = forMeToo ? askodoxPosMap(out['guesses']) : const <String, Object?>{};
      final guesses = <(AskodoxFillField, List<String>)>[
        for (final f in boxes)
          if (guessMap[f.key] is List && (guessMap[f.key] as List).isNotEmpty && values[f.key] == null)
            (f, [for (final g in guessMap[f.key] as List) '$g']),
      ];
      final unknown = !forMeToo
          ? const <String>[]
          : [
              for (final f in boxes)
                if (values[f.key] == null &&
                    (f.controller?.text.trim() ?? '').isEmpty &&
                    !guesses.any((g) => g.$1.key == f.key))
                  f.label,
            ];
      return (done: done, guesses: guesses, unknown: unknown);
    } catch (_) {
      return (done: const <(AskodoxFillField, String, String)>[], guesses: const <(AskodoxFillField, List<String>)>[], unknown: const <String>[]);
    }
  }

  void _showFilled(
      ({List<(AskodoxFillField, String, String)> done, List<(AskodoxFillField, List<String>)> guesses, List<String> unknown}) got) {
    final te = _lang() == 'te';
    final done = got.done;
    final guess = got.guesses.isEmpty ? null : got.guesses.first;
    final parts = <String>[
      if (done.isNotEmpty)
        (te ? 'నింపాను: ' : askodoxWordsFor('Filled: ')) + done.map((d) => '${d.$1.label} ${d.$3}').take(5).join(', '),
      if (guess != null) te ? '${guess.$1.label}: కింద ఒకటి నొక్కండి' : askodoxFill('{0}: tap one below', [guess.$1.label]),
      if (got.unknown.isNotEmpty) askodoxAskUnknownLine(got.unknown, te),
    ];
    if (parts.isEmpty) {
      _say(te ? 'నింపడానికి నా దగ్గర వివరాలు లేవు. కింద బార్‌లో చెప్పండి, నేను నింపుతా.'
              : askodoxWordsFor('I have nothing to fill these with. Say it on the bar below and I will fill it.'),
          always: true);
      return;
    }
    var line = parts.join('. ');
    if (done.isNotEmpty) line = te ? '$line. సరేనా?' : askodoxFill('{0}. Is that right?', [line]);
    void undo() {
      for (final (f, before, _) in done) {
        try {
          askodoxPutBox(f, before);
        } catch (_) {}
      }
      unawaited(askodoxEyeReport(ref.read(apiClientProvider),
          page: _where().$1, kind: 'wrong_fill', message: done.map((d) => d.$1.label).join(', '), lang: _lang()));
    }

    _say(line,
        always: true,
        stays: const Duration(seconds: 45),
        chips: guess?.$2.take(4).toList() ?? const [],
        onChip: guess == null
            ? null
            : (v) {
                try {
                  askodoxPutBox(guess.$1, v);
                } catch (_) {}
                _clearLine();
              },
        buttons: done.isEmpty
            ? const []
            : [
                AskodoxEyeButton('askodoxEyeFillYes', te ? 'అవును' : askodoxWordsFor('Yes'), _clearLine, main: true),
                // సరిచెయ్యి: the old values back and the bar opens for the right words (they fill the boxes again).
                AskodoxEyeButton('askodoxEyeFillEdit', te ? 'సరిచెయ్యి' : askodoxWordsFor('Change'), () {
                  undo();
                  _clearLine();
                  _barFocus.requestFocus();
                  _say(te ? 'సరైనది చెప్పండి లేదా రాయండి, నేను బాక్స్‌లో పెడతా.' : askodoxWordsFor('Say or type the right one, I will put it in the box.'),
                      always: true, speak: false);
                }, icon: Icons.edit_rounded),
                AskodoxEyeButton('askodoxEyeFillNo', te ? 'కాదు' : askodoxWordsFor('No'), () {
                  undo();
                  _clearLine();
                }, icon: Icons.close_rounded),
              ]);
  }

  /// A page opened: the first time ever on this phone, the eye says what the page is for.
  void _pageOpened(String pattern) {
    _pageTimer?.cancel();
    _feedbackTimer?.cancel();
    if (askodoxPageFeedbackOn && askodoxEyeWatchOn && !askodoxEyeQuietOn.contains(pattern)) {
      _feedbackTimer = Timer(askodoxPageFeedbackAfter, () => unawaited(_askFeedback(pattern)));
    }
    _boxHelped.clear();
    _typingStops();
    _mutedBoxes.clear();
    _mistakesTold.clear();
    _mistake = null;
    _walk = null;
    _walkDone = null;
    if (_eyeLine != null) _eyeLine = null;
    _eyeAction = null;
    _eyeChips = const [];
    _eyeButtons = const [];
    _lineDone = null;
    _prefilled = const [];
    if (!askodoxEyeWatchOn || askodoxEyeQuietOn.contains(pattern)) return;
    _pageTimer = Timer(askodoxEyePageSettle, () async {
      if (pattern == '/' && await _homeChecks()) return;
      if (!_watching(page: true) || _where().$1 != pattern) return;
      final path = _where().$2;
      await _prefill(pattern, path);
      if (!mounted || _where().$1 != pattern) return;
      // The guide help settings come from the phone; the first page may open before they are read.
      if (!ref.read(askodoxGuideHelpProvider).loaded) await ref.read(askodoxGuideHelpProvider.notifier).load();
      if (!mounted || _where().$1 != pattern) return;
      // Owner 2026-12-14: the first time, ask whether ASKODOX is new to them (yes = guide ON, no = OFF).
      if (ref.read(askodoxGuideHelpProvider).questionDue(DateTime.now())) {
        _askNew(() {
          unawaited(askodoxEyeMarkSeen(pattern));
          unawaited(_showPageOnce());
        });
        return;
      }
      if (!_guideAllows(AskodoxGuideKind.page)) {
        _sayPrefilled();
        return;
      }
      final help = askodoxEyeHelpFor(pattern);
      final seen = await askodoxEyeSeenPages();
      if (help == null || seen.contains(pattern) || !mounted || _where().$1 != pattern) {
        _sayPrefilled(); // not the first visit: only the yes / change / no about what was filled
        return;
      }
      final lang = _lang();
      String line;
      if (lang == 'te' || lang == 'en') {
        line = askodoxEyePageLine(help, lang == 'te');
      } else {
        line = await ref.read(askodoxGuidePageLineProvider)(help.titleEn, help.stepsEn, lang);
      }
      if (line.isEmpty || !mounted || _where().$1 != pattern) return;
      await askodoxEyeMarkSeen(pattern);
      // Owner 2026-12-09 (phone video: the page was explained twice and a second chat room opened): first visit =
      // ONE question in the small box, "shall I explain this page?". Yes = the line, once. No = nothing more.
      // Questions go on the bottom bar; the answers come back in the same small box. No room opens by itself.
      _offerExplain(line);
    });
  }

  bool _homeChecking = false;

  /// Home is in front and nobody is using it: no keyboard, nothing written, picked or asked, no mic, nothing lying over it
  /// (a sheet, a video, the camera), the app itself on the screen.
  bool get _homeFree {
    if (!mounted || _where().$1 != '/' || View.of(context).viewInsets.bottom > 0) return false;
    if (AskodoxStartupHint.homeBusy?.call() == true) return false;
    if (AskodoxLinkDoor.waiting.value != null) return false; // what they tapped comes first; this asks when they are back
    final app = WidgetsBinding.instance.lifecycleState;
    if (app != null && app != AppLifecycleState.resumed) return false;
    return !askodoxCovered(widget.router?.routerDelegate.navigatorKey.currentState);
  }

  /// Once after a start or a sign-in: the payment voice setup FIRST (owner 2026-12-13), then the introduction. True = a page
  /// was opened. One runner, never two at once. A check that could decide nothing (the phone / the server did not answer,
  /// another page came in front, somebody began to write) keeps its flag for the next time Home opens.
  Future<bool> _homeChecks() async {
    if (_homeChecking || !(AskodoxStartupHint.checkPayVoice || AskodoxStartupHint.checkInterview) || !_homeFree) return false;
    _homeChecking = true;
    try {
      if (AskodoxStartupHint.checkPayVoice && await _payVoiceFirst()) return true;
      return AskodoxStartupHint.checkInterview && _homeFree && await _interviewFirst();
    } finally {
      _homeChecking = false;
    }
  }

  /// At start / after sign-in: when this PHONE's payment voice is not set up (or its voice stopped), open the guided
  /// setup -- at most once a day, never in the 12 hours after the person said no, weekly after three no's in a row.
  Future<bool> _payVoiceFirst() async {
    AskodoxStartupHint.checkPayVoice = false;
    if (!askodoxPayVoiceFirstOn) return false;
    try {
      final status = await ref.read(askodoxPaymentAlertsBridgeProvider).status().timeout(const Duration(seconds: 4));
      // A staff phone is joining its shop's voice at this very moment: known before it is asked anything.
      await askodoxStaffVoicesJoining?.timeout(const Duration(seconds: 4), onTimeout: () => 0);
      final prefs = await SharedPreferences.getInstance();
      final ordinary = !AskodoxStartupHint.signedInNow;
      if (ordinary && askodoxAutoJoinStaffVoices && prefs.getBool(askodoxPayAlertJoinedKey) == null) {
        // Nobody has said yet whether this is a shop's staff phone (no net, a slow answer): it is not asked on a guess.
        AskodoxStartupHint.checkPayVoice = true;
        return false;
      }
      final memory = askodoxPayVoiceRemembered(prefs);
      final now = DateTime.now();
      final reason = askodoxPayVoiceShouldOpen(status, memory, now,
          confirmed: (prefs.getStringList(askodoxPayVoiceConfirmedKey) ?? const []).toSet(),
          ordinaryStart: ordinary,
          hearsShopOnly: askodoxPayAlertHearsOnly(prefs),
          offByHand: askodoxPayVoiceOffByHand(await AskodoxMyPhoneAlerts.load(), memory, status));
      if (reason == null) return false;
      if (!_homeFree) {
        AskodoxStartupHint.checkPayVoice = true;
        return false;
      }
      memory.askedDay = askodoxPayVoiceDay(now);
      await askodoxPayVoiceKeep(prefs, memory);
      widget.router?.go('${askodoxPayVoiceFirstLocation('/')}&reason=$reason');
      return true;
    } catch (_) {
      AskodoxStartupHint.checkPayVoice = true;
      return false;
    }
  }

  /// After sign-up (new or returning number): when this account's sign-up interview is not done, open it once. At an
  /// ordinary start only when it was never begun (its page was lost at sign-up): one begun and left is never forced open.
  Future<bool> _interviewFirst() async {
    AskodoxStartupHint.checkInterview = false;
    try {
      final state = await ref.read(askodoxPosRepositoryProvider).interviewState().timeout(const Duration(seconds: 6));
      final status = '${state['status'] ?? ''}';
      if (status == 'done' || status == 'skipped') return false;
      if (!AskodoxStartupHint.signedInNow && status != 'none') return false;
      if (!_homeFree) {
        AskodoxStartupHint.checkInterview = true;
        return false;
      }
      widget.router?.go('/me/interview');
      return true;
    } catch (_) {
      AskodoxStartupHint.checkInterview = true;
      return false;
    }
  }

  /// The bar that waits behind the side mic is out now (AskodoxSideMic).
  bool _sideOpen = false;

  void _openSide() {
    askodoxHushGuide();
    AskodoxSideMic.listen = true;
    AskodoxSideMic.done = _closeSide;
    setState(() => _sideOpen = true);
  }

  void _closeSide() {
    AskodoxSideMic.done = null;
    AskodoxSideMic.listen = false;
    if (mounted && _sideOpen) setState(() => _sideOpen = false);
  }

  Widget _barLayout(BuildContext context, String pattern, String path, bool guiding) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    final typingHere = _barFocus.hasFocus;
    final here = !AskodoxEyeBarAway.now.value.contains(pattern) &&
        askodoxEyeBarShownOn(pattern, path, pageTyping: keyboard > 0 && !typingHere, guiding: guiding);
    final side = AskodoxLook.fresh && AskodoxSideMic.now.value.contains(pattern);
    if (!side && _sideOpen) {
      _sideOpen = false; // the page is gone: the bar is the bar again
      AskodoxSideMic.done = null;
    }
    final show = here && (!side || _sideOpen);
    if (pattern != _lastPattern) {
      _lastPattern = pattern;
      if (show || askodoxEyeBarHiddenOn.contains(pattern)) _pageOpened(pattern);
    }
    final lift = show && typingHere ? keyboard : 0.0;
    final te = _lang() == 'te';
    // The small jobs of the page, at the gold tab on its side.
    final fits = here && AskodoxLook.fresh && (side || (askodoxPageSaysOn && askodoxPageSaysFits(pattern, path, mq.size.height)));
    final have = fits && !side ? ref.watch(askodoxPageSaysHaveProvider(askodoxShopOfPath(path))).valueOrNull : null;
    final says = !fits || keyboard > 0
        ? const <AskodoxPageChip>[]
        : side
            ? [for (final a in AskodoxSideMic.asks) AskodoxAskChip(a)]
            : askodoxPageChips(pattern, path, te: te, have: have);
    // Without the bar the page's own button stands at the foot: the line and the tab keep above it.
    final foot = side && !show && keyboard == 0 ? mq.padding.bottom + askodoxSidePageFoot : 0.0;
    // The answer's own choices stand at the side too, never in its box (while typing they stay in the box).
    final atSide = fits && keyboard == 0 && _barAsks && _eyeLine != null && _eyeChips.isNotEmpty && _eyeChip != null;
    if (fits) WidgetsBinding.instance.addPostFrameCallback((_) => _measureLine());
    final reserved = show ? askodoxEyeBarHeight + mq.padding.bottom + lift : 0.0;
    final page = MediaQuery(
      data: show
          ? mq.copyWith(
              padding: mq.padding.copyWith(bottom: 0),
              viewPadding: mq.viewPadding.copyWith(bottom: 0),
              viewInsets: typingHere ? mq.viewInsets.copyWith(bottom: 0) : mq.viewInsets)
          : mq,
      child: Listener(onPointerDown: (_) => _saysAway.value = true, child: widget.child),
    );
    bool pageFirst(String words) {
      if (!(AskodoxEyeBarWords.quickFor(pattern)?.call(words) ?? false)) return false;
      _clearLine();
      return true;
    }

    return _EyeScope(
      show: show,
      hint: says.isNotEmpty ? askodoxPageSaysHint(te) : '',
      onFirst: pageFirst,
      lift: lift,
      bottomSafe: mq.padding.bottom,
      lineBottom: (show ? reserved : keyboard) + foot + 8,
      line: _eyeLine,
      lineBox: _lineBox,
      action: _eyeAction,
      chips: atSide ? const [] : _eyeChips,
      onChip: _eyeChip == null
          ? null
          : (word) {
              askodoxHushGuide();
              _eyeChip?.call(word);
            },
      // Whatever the answer is, the question stops being read out the moment a button is pressed.
      buttons: [
        for (final b in _eyeButtons)
          AskodoxEyeButton(b.key, b.label, () {
            askodoxHushGuide();
            b.onTap();
          }, icon: b.icon, main: b.main),
      ],
      te: _lang() == 'te',
      focusNode: _barFocus,
      onSend: (text) {
        askodoxHushGuide();
        if (pageFirst(text)) return;
        final page = AskodoxEyeBarWords.forPattern(pattern);
        if (page != null) {
          page(text);
          return;
        }
        unawaited(_lineAsk(text));
      },
      onPlus: _plus,
      onEye: _eyeSwitched,
      onEyeLong: () => unawaited(_quickSheet()),
      onHear: () {
        final line = _eyeLine;
        if (line != null) _say(line, always: true, hear: true);
      },
      onClose: () {
        askodoxHushGuide(); // X = be quiet, the same as కాదు
        _sayTurn++; // an answer still waiting for its voice is not shown either
        _lineTimer?.cancel();
        _lineDone = null; // closed by the person: nothing follows by itself
        _clearLine();
      },
      onAi: () => unawaited(_lineAi()),
      child: Stack(fit: StackFit.expand, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: page),
          SizedBox(height: reserved),
        ]),
        Positioned.fill(child: Overlay(clipBehavior: Clip.none, initialEntries: _barEntries)),
        if ((says.isNotEmpty || atSide || (side && fits && keyboard == 0)) && !_open && _walk == null && _mistake == null)
          Positioned(
            key: const ValueKey('askodoxPageSaysSlot'),
            left: 0,
            right: 0,
            top: mq.padding.top + 56,
            // Above the page's own button at its foot, or above the answer box.
            bottom: reserved + foot + (_eyeLine != null ? _lineTall + 8 : (side && !show ? 0 : 76)),
            child: AskodoxPageSaysRow(
              chips: says,
              te: te,
              away: _saysAway,
              foot: _saysFoot,
              onMic: side && !_sideOpen ? _openSide : null,
              token: atSide ? 'answer-$_eyeLine' : (side ? 'item-${AskodoxSideMic.about.firstOrNull}' : path),
              answers: atSide ? _eyeChips : const [],
              onAnswer: (word) {
                askodoxHushGuide();
                _eyeChip?.call(word);
              },
              onTap: (chip) {
                askodoxHushGuide();
                _clearLine();
                switch (chip) {
                  case AskodoxAskChip(:final label):
                    unawaited(_lineAsk(label, chip: true));
                  case AskodoxSampleChip(:final words):
                    AskodoxEyeBar.draft.value = words;
                    _barFocus.requestFocus();
                  case AskodoxOpenChip(:final route):
                    _openPage(route);
                  case AskodoxQuestionChip(:final question):
                    unawaited(_pageHelp(question));
                }
              },
            ),
          ),
        if (_mistake != null && !_open && _walk == null)
          Positioned.fill(
            child: AskodoxMistakeLayer(
              element: _mistake!.box,
              text: _mistake!.text,
              te: _lang() == 'te',
              onFix: () {
                final box = _mistake!.box;
                _mistakeCloses();
                _focusBox(box);
              },
              onMute: () {
                _mutedBoxes.add(_mistake!.controller);
                _mistakeCloses();
              },
              onClose: _mistakeCloses,
            ),
          ),
        if (_walk != null)
          Positioned.fill(
            child: AskodoxBoxWalkLayer(
              key: ValueKey('walk-$pattern'),
              boxes: _walk!,
              intro: _walkIntro,
              te: _lang() == 'te',
              onEnd: _endWalk,
              words: _walkWords,
              speak: _speakOnly,
              hear: (line) => _speakOnly(line, asked: true),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!askodoxAskEverywhereOn) return widget.child;
    final (pattern, path) = _where();
    final guiding = ref.watch(askodoxGuideProvider) != null;
    if (askodoxEyeBarOn) {
      ref.watch(askodoxEyeOnProvider);
      return _barLayout(context, pattern, path, guiding);
    }
    final keyboard = MediaQuery.maybeOf(context)?.viewInsets.bottom ?? 0;
    final te = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
    final show = !_open && askodoxAskShownOn(pattern, path, keyboard: keyboard, guiding: guiding);
    return Stack(children: [
      NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
      if (show)
        Positioned(
          right: 0,
          bottom: 168,
          child: SafeArea(
            child: Semantics(
              button: true,
              label: te ? 'అడగండి' : askodoxWordsFor('Ask'),
              child: Material(
                color: AskodoxLook.adapt(const Color(0xFF2B8257)),
                elevation: 3,
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(left: Radius.circular(22))),
                child: InkWell(
                  key: const Key('askodoxAskHere'),
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(22)),
                  onTap: () => _ask(pattern, path),
                  child: _slim
                      ? const SizedBox(key: Key('askodoxAskHereSlim'), width: 8, height: 52)
                      : Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.mic_rounded, color: AskodoxLook.sheet, size: 22),
                      Text(te ? 'అడుగు' : askodoxWordsFor('Ask'),
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AskodoxLook.sheet)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// What the bar overlay needs from the layer (the overlay entry is built once and reads this).
class _EyeScope extends InheritedWidget {
  const _EyeScope({
    required this.show,
    this.hint = '',
    required this.lift,
    required this.bottomSafe,
    required this.lineBottom,
    required this.line,
    this.lineBox,
    this.action,
    this.chips = const [],
    this.onChip,
    this.buttons = const [],
    required this.te,
    required this.focusNode,
    required this.onSend,
    required this.onPlus,
    required this.onEye,
    this.onEyeLong,
    this.onFirst,
    required this.onHear,
    required this.onClose,
    this.onAi,
    required super.child,
  });

  final bool show;
  final String hint;
  final double lift;
  final double bottomSafe;
  final double lineBottom;
  final Key? lineBox;
  final String? line;
  final VoidCallback? action;
  final List<String> chips;
  final ValueChanged<String>? onChip;
  final List<AskodoxEyeButton> buttons;
  final bool te;
  final FocusNode focusNode;
  final ValueChanged<String> onSend;
  final VoidCallback onPlus;
  final ValueChanged<bool> onEye;
  final VoidCallback? onEyeLong;
  final bool Function(String words)? onFirst;
  final VoidCallback onHear;
  final VoidCallback onClose;

  /// The round AI button of the small box (owner 2026-12-09): explains the page / fills its boxes.
  final VoidCallback? onAi;

  static _EyeScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_EyeScope>();

  @override
  bool updateShouldNotify(_EyeScope old) =>
      show != old.show ||
      hint != old.hint ||
      lift != old.lift ||
      bottomSafe != old.bottomSafe ||
      lineBottom != old.lineBottom ||
      line != old.line ||
      action != old.action ||
      chips != old.chips ||
      buttons != old.buttons ||
      te != old.te ||
      onSend != old.onSend;
}

/// Lives in the bar's own Overlay (a text box needs one for its copy / paste menu): the bar at the bottom and the
/// eye's last line above it. Taps anywhere else go through to the page.
class _EyeOverlayContent extends StatelessWidget {
  const _EyeOverlayContent();

  @override
  Widget build(BuildContext context) {
    final scope = _EyeScope.of(context);
    if (scope == null) return const SizedBox.shrink();
    final line = scope.line;
    return Stack(children: [
      if (line != null)
        Positioned(
          key: const ValueKey('askodoxEyeLineSlot'),
          left: 12,
          right: 12,
          bottom: scope.lineBottom,
          child: AskodoxEyeLine(
              key: scope.lineBox,
              text: line,
              te: scope.te,
              onHear: scope.onHear,
              onClose: scope.onClose,
              onFill: scope.action,
              onAi: scope.onAi,
              chips: scope.chips,
              onChip: scope.onChip,
              buttons: scope.buttons),
        ),
      if (scope.show)
        Positioned(
          // Keyed: a line coming or going above it must never rebuild the bar (the words typed in it were lost).
          key: const ValueKey('askodoxEyeBarSlot'),
          left: 0,
          right: 0,
          bottom: scope.lift,
          child: Container(
            padding: EdgeInsets.only(bottom: scope.bottomSafe),
            // New look: the teal counter reaches the edge of the screen (its own round top corners stay the page's colour).
            color: AskodoxLook.fresh ? AskodoxLook.dock : null,
            child: AskodoxEyeBar(
                hint: scope.hint,
                focusNode: scope.focusNode,
                onSend: scope.onSend,
                onPlus: scope.onPlus,
                onEye: scope.onEye,
                onEyeLong: scope.onEyeLong,
                onFirst: scope.onFirst),
          ),
        ),
    ]);
  }
}

/// Say or type what you need on THIS page; the answer shows here and is spoken. Nothing else on the sheet.
class AskodoxAskSheet extends ConsumerStatefulWidget {
  const AskodoxAskSheet(
      {super.key,
      required this.help,
      required this.path,
      required this.te,
      this.lang,
      this.initial = '',
      this.pattern = '',
      this.fillForMe = false,
      this.welcome = '',
      this.prefilled = const []});
  final AskodoxScreenHelp? help;
  final String path;

  /// The route pattern of the page below (`/pos/:id/dues`): eye reports name the page by it, never by real ids.
  final String pattern;
  final bool te;

  /// The screen's language (te, hi, ta ...): the answer is written and spoken in it. Null = Telugu / English by [te].
  final String? lang;

  /// Words typed or said on the page's bottom bar: asked at once when the sheet opens.
  final String initial;

  /// Owner 2026-12-08 ("people do not know what to say"): open straight into "fill this page for me".
  final bool fillForMe;

  /// First visit of a page: ASKODOX's opening turn (what the page is + an example + "say anything here").
  final String welcome;

  /// Boxes put in from the person's own records when the page opened: (box, before, value) -> yes / change / no here.
  final List<(AskodoxFillField, String, String)> prefilled;

  @override
  ConsumerState<AskodoxAskSheet> createState() => _AskodoxAskSheetState();
}

class _AskodoxAskSheetState extends ConsumerState<AskodoxAskSheet> {
  static const _device = MethodChannel('com.askodox.app/device');
  final _box = TextEditingController();
  String? _answer;
  String _asked = '';
  bool _asking = false;
  bool _none = false;
  AskodoxGuideFlow? _flow;

  /// Boxes the person's words filled on the page below: (label, new value), and the values before (for సరిచెయ్యి /
  /// కాదు).
  List<(String, String)> _filled = const [];
  List<(AskodoxFillField, String)> _before = const [];

  /// "Fill it for me": choices for the empty boxes ASKODOX's records do not cover (tap = fill), and the boxes
  /// nothing could fill (asked one by one, by name).
  List<(AskodoxFillField, List<String>)> _guesses = const [];
  List<String> _unknown = const [];
  bool _forMe = false;

  bool get _hasEmptyBoxes =>
      AskodoxPageBoxes.current().any((f) => (f.controller?.text.trim() ?? '').isEmpty);

  /// Owner 2026-12-04 ("users only say yes / change / no"): words said on a page with boxes fill those boxes first; the
  /// person checks and says అవును. Returns true when something was filled. Nothing is saved here.
  Future<bool> _fillPage(String words, {bool forMe = false}) async {
    final boxes = AskodoxPageBoxes.current();
    if (boxes.isEmpty) return false;
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).formFill([
        for (final f in boxes)
          {'key': f.key, 'label': f.label, 'kind': f.kind, 'options': f.options, 'value': f.controller?.text ?? ''}
      ], words, locale: _lang, want: forMe ? 'fill' : '');
      final values = askodoxPosMap(out['values']);
      final intent = '${out['intent'] ?? ''}';
      final before = <(AskodoxFillField, String)>[];
      final filled = <(String, String)>[];
      for (final f in boxes) {
        final v = values[f.key];
        final c = f.controller;
        if (v == null || c == null || '$v'.trim().isEmpty) continue;
        before.add((f, c.text));
        _put(f, '$v');
        filled.add((f.label, '$v'));
      }
      if (!mounted) return false;
      if (forMe || intent == 'fill_for_me') {
        // Never "say it in the chat": what ASKODOX knew is filled, the rest gets choices or ONE plain question.
        final guessMap = askodoxPosMap(out['guesses']);
        final guesses = <(AskodoxFillField, List<String>)>[
          for (final f in boxes)
            if (guessMap[f.key] is List && (guessMap[f.key] as List).isNotEmpty && values[f.key] == null)
              (f, [for (final g in guessMap[f.key] as List) '$g']),
        ];
        final unknown = [
          for (final f in boxes)
            if (values[f.key] == null &&
                (f.controller?.text.trim() ?? '').isEmpty &&
                !guesses.any((g) => g.$1.key == f.key))
              f.label,
        ];
        setState(() {
          _forMe = true;
          _filled = filled;
          _before = before;
          _guesses = guesses;
          _unknown = unknown;
        });
        return true;
      }
      if (filled.isEmpty) return false;
      setState(() {
        _filled = filled;
        _before = before;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  void _put(AskodoxFillField f, String value) => askodoxPutBox(f, value);

  /// The talk on this page (owner 2026-12-08: a small chat room inside every page), kept per real path.
  void _addTurn(bool mine, String text) {
    if (text.trim().isEmpty) return;
    final all = Map<String, List<AskodoxTalkTurn>>.of(ref.read(askodoxPageTalkProvider));
    final list = [...?all[widget.path], AskodoxTalkTurn(mine, text.trim())];
    all[widget.path] = list.length > 40 ? list.sublist(list.length - 40) : list;
    ref.read(askodoxPageTalkProvider.notifier).state = all;
  }

  void _clearTalk() {
    final all = Map<String, List<AskodoxTalkTurn>>.of(ref.read(askodoxPageTalkProvider))..remove(widget.path);
    ref.read(askodoxPageTalkProvider.notifier).state = all;
    setState(() {
      _answer = null;
      _none = false;
      _asked = '';
    });
  }

  /// A tapped choice fills its box (and can be undone with సరిచెయ్యి / కాదు like the rest).
  void _pickGuess(AskodoxFillField f, String value) {
    final c = f.controller;
    if (c == null) return;
    setState(() {
      _before = [..._before, (f, c.text)];
      _put(f, value);
      _filled = [..._filled, (f.label, value)];
      _guesses = [for (final g in _guesses) if (g.$1.key != f.key) g];
    });
  }

  /// "Fill it for me" (button, or the eye's నింపు): no words needed.
  Future<void> _fillForMe() async {
    if (_asking) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _answer = null;
      _none = false;
      _filled = const [];
      _before = const [];
      _guesses = const [];
      _unknown = const [];
    });
    final ok = await _fillPage('', forMe: true);
    if (!mounted) return;
    setState(() => _asking = false);
    if (ok) _sayFillResult();
  }

  void _sayFillResult() {
    final te = _te;
    final parts = <String>[
      if (_filled.isNotEmpty) _filled.map((f) => '${f.$1} ${f.$2}').join(', '),
      if (_guesses.isNotEmpty)
        te
            ? '${_guesses.map((g) => g.$1.label).join(', ')} కి కింద ఒకటి నొక్కండి'
            : askodoxFill('For {0}, tap one below', [_guesses.map((g) => g.$1.label).join(', ')]),
      if (_unknown.isNotEmpty) askodoxAskUnknownLine(_unknown, te),
    ];
    if (parts.isEmpty) return;
    final line = parts.join('. ');
    unawaited(ref.read(askodoxGuideSpeakerProvider)(_filled.isEmpty ? line : (te ? '$line. సరేనా?' : askodoxFill('{0}. Is that right?', [line])),
            te ? 'te' : 'en')
        .catchError((_) {}));
  }

  void _undoFill({bool close = false, bool edit = false}) {
    // Owner 2026-12-07: the person said the filled boxes were wrong -- the cloud learns WHICH boxes (labels only,
    // never the values) on which page.
    unawaited(askodoxEyeReport(ref.read(apiClientProvider),
        page: widget.pattern, kind: 'wrong_fill', message: _filled.map((f) => f.$1).join(', '), lang: _lang));
    for (final (f, old) in _before) {
      _put(f, old);
    }
    setState(() {
      _filled = const [];
      _before = const [];
      _guesses = const [];
      _unknown = const [];
      _forMe = false;
    });
    if (edit && _asked.trim().isNotEmpty && _box.text.trim().isEmpty) {
      _box.text = _asked;
      _box.selection = TextSelection.collapsed(offset: _asked.length);
    }
    if (close) Navigator.pop(context);
  }

  bool get _te => widget.te;
  String get _lang => widget.lang ?? (_te ? 'te' : 'en');

  @override
  void initState() {
    super.initState();
    final first = widget.initial.trim();
    if (widget.prefilled.isNotEmpty) {
      _forMe = true;
      _filled = [for (final (f, _, v) in widget.prefilled) (f.label, v)];
      _before = [for (final (f, before, _) in widget.prefilled) (f, before)];
    }
    if (widget.welcome.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _addTurn(false, widget.welcome);
        unawaited(ref.read(askodoxGuideSpeakerProvider)(widget.welcome, _lang).catchError((_) {}));
      });
    }
    if (widget.fillForMe) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_fillForMe());
      });
    } else if (first.isNotEmpty) {
      _box.text = first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_go());
      });
    }
  }

  @override
  void dispose() {
    _box.dispose();
    askodoxGuideSpeechTurn++; // a closed sheet never keeps talking
    unawaited(_device.invokeMethod<bool>('stopSpeaking').then<void>((_) {}, onError: (Object _) {}));
    super.dispose();
  }

  Future<void> _go([String? spoken]) async {
    final question = (spoken ?? _box.text).trim();
    if (question.isEmpty || _asking) return;
    if (spoken != null) _box.text = spoken;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _asked = question;
      _answer = null;
      _none = false;
      _filled = const [];
      _before = const [];
      _guesses = const [];
      _unknown = const [];
      _forMe = false;
      _flow = askodoxFlowForQuestion(question);
    });
    _box.clear();
    _addTurn(true, question);
    if (await _fillPage(question)) {
      if (!mounted) return;
      setState(() => _asking = false);
      if (_filled.isNotEmpty) {
        _addTurn(false, (_te ? 'నింపాను: ' : askodoxWordsFor('Filled: ')) + _filled.map((f) => '${f.$1} ${f.$2}').join(', '));
      }
      _sayFillResult();
      return;
    }
    if (!mounted) return;
    final help = widget.help;
    final answer = await ref.read(askodoxGuideAnswererProvider)(
        question,
        help?.title(_te) ?? widget.path,
        help?.steps(_te) ?? const <String>[],
        [for (final f in askodoxGuideFlows.where(askodoxGuideAvailable)) _te ? f.titleTe : askodoxInWords(f.titleEn)],
        _lang);
    if (!mounted) return;
    setState(() {
      _asking = false;
      _answer = answer.isEmpty ? null : answer;
      _none = answer.isEmpty;
    });
    if (answer.isNotEmpty) _addTurn(false, answer);
    if (answer.isNotEmpty) {
      unawaited(ref.read(askodoxAnswerSpeakerProvider)(answer, _lang).catchError((_) {}));
    }
  }

  /// The person's own choice: take the same words to the chat (for things this page's helper cannot answer).
  void _toChat() {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(_asked);
    final router = GoRouter.maybeOf(context);
    Navigator.pop(context);
    router?.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final talk = ref.watch(askodoxPageTalkProvider)[widget.path] ?? const <AskodoxTalkTurn>[];
    final lastBot = talk.lastIndexWhere((t) => !t.mine);
    return SafeArea(
      child: Padding(
        key: const Key('askodoxAskSheet'),
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.78),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.visibility_rounded, color: AskodoxLook.accentText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(te ? 'ఈ పేజీ గురించి మాట్లాడదాం' : askodoxWordsFor('Let us talk about this page'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            if (talk.isNotEmpty)
              TextButton(
                key: const Key('askodoxAskClear'),
                onPressed: _asking ? null : _clearTalk,
                child: Text(te ? 'క్లియర్' : askodoxWordsFor('Clear')),
              ),
            IconButton(
              key: const Key('askodoxAskClose'),
              tooltip: te ? 'మూసేయి' : askodoxWordsFor('Close'),
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(top: 4, bottom: 8), children: [
              for (final (i, t) in talk.indexed)
                AskodoxTalkBubble(
                  key: !t.mine && i == lastBot && _answer != null && t.text == _answer!.trim()
                      ? const Key('askodoxAskAnswer')
                      : Key('askodoxAskTurn-$i'),
                  turn: t,
                ),
              if (_asking)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                ),
          if (!_forMe && _filled.isEmpty && _hasEmptyBoxes) ...[
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const Key('askodoxAskFillForMe'),
                  onPressed: _asking ? null : _fillForMe,
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  label: Text(te ? 'ఏం రాయాలో తెలియదా? నేనే నింపుతా' : askodoxWordsFor('Not sure what to write? I will fill it')),
                ),
              ],
              if (_guesses.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final (f, picks) in _guesses) ...[
                  Text(f.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final p in picks)
                      ActionChip(
                        key: Key('askodoxAskGuess-${f.key}-$p'),
                        label: Text(p),
                        onPressed: () => _pickGuess(f, p),
                      ),
                  ]),
                  const SizedBox(height: 8),
                ],
              ],
              if (_forMe && _unknown.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(askodoxAskUnknownLine(_unknown, te),
                    key: const Key('askodoxAskUnknown'), style: const TextStyle(fontSize: 15, height: 1.35)),
              ],
              if (_filled.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('askodoxAskFilled'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(te ? 'ఇవి నింపాను:' : askodoxWordsFor('I filled these:'), style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    for (final (label, value) in _filled) Text('$label: $value', style: const TextStyle(fontSize: 15)),
                  ]),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: FilledButton(
                      key: const Key('askodoxAskFilledYes'),
                      onPressed: () => Navigator.pop(context),
                      child: Text(te ? 'అవును' : askodoxWordsFor('Yes')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // సరిచెయ్యి (registry key 'askodoxAskFilledNo' kept: its old job is this one): the old values go
                  // back and the person's words come back into the box below to change and send again.
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('askodoxAskFilledNo'),
                      onPressed: () => _undoFill(edit: true),
                      child: Text(te ? 'సరిచెయ్యి' : askodoxWordsFor('Change')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // కాదు (registry key 'askodoxAskFilledStop' moved here): the old values back, the sheet closes.
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('askodoxAskFilledStop'),
                      onPressed: () => _undoFill(close: true),
                      child: Text(te ? 'కాదు' : askodoxWordsFor('No')),
                    ),
                  ),
                ]),
              ],
              if (_none) ...[
                const SizedBox(height: 12),
                Text(te ? 'దీనికి జవాబు ఈ పేజీలో దొరకలేదు.' : askodoxWordsFor('I could not answer that from this page.'),
                    key: const Key('askodoxAskNone')),
              ],
              if (_answer != null || _none)
                Wrap(spacing: 8, children: [
                  if (_flow != null)
                    FilledButton.tonalIcon(
                      key: const Key('askodoxAskShow'),
                      onPressed: () => Navigator.pop(context, _flow),
                      icon: const Icon(Icons.touch_app_outlined),
                      label: Text(te ? 'స్క్రీన్ మీద చూపించు' : askodoxWordsFor('Show me on the screen')),
                    ),
                  TextButton(
                    key: const Key('askodoxAskToChat'),
                    onPressed: _toChat,
                    child: Text(te ? 'చాట్‌లో అడుగు' : askodoxWordsFor('Ask in the chat')),
                  ),
                ]),
            ]),
          ),
          // Owner 2026-12-12: the same Claude-style bar as every chat box (+ none here · words · mic · Talk / Send).
          AskodoxPageChatBar(
            keyPrefix: 'askodoxAskSheet',
            fieldKey: const Key('askodoxAskBox'),
            sendKey: const Key('askodoxAskSend'),
            controller: _box,
            lang: _lang,
            enabled: !_asking,
            hint: te ? 'ఇక్కడ రాయండి, లేదా మైక్ నొక్కి చెప్పండి' : askodoxWordsFor('Type here, or tap the mic and speak'),
            onSend: (text) => _go(text),
          ),
        ]),
        ),
      ),
    );
  }
}

/// Pages that hold the person's OWN business / profile (owner 2026-12-09 phone: a buyer page that FINDS a shop got the
/// person's own shop name). Only these get boxes put in from the person's records when they open.
const askodoxPrefillPrefixes = [
  '/pos/:id', '/biz/:id', '/desk/:id', '/me/business', '/me/interview', '/me/auto-setup', '/me/tell-business', '/profile',
];

bool askodoxPrefillPage(String pattern) => askodoxPrefillPrefixes.any((p) => pattern == p || pattern.startsWith('$p/'));

/// One turn of the page's talk: the person's words (right) or ASKODOX's answer (left).
class AskodoxTalkTurn {
  const AskodoxTalkTurn(this.mine, this.text);
  final bool mine;
  final String text;
}

/// The page talks, per real path (two shops never share one); gone when the app restarts after sign-out.
final askodoxPageTalkProvider = StateProvider<Map<String, List<AskodoxTalkTurn>>>((ref) => const {});

class AskodoxTalkBubble extends StatelessWidget {
  const AskodoxTalkBubble({super.key, required this.turn});
  final AskodoxTalkTurn turn;

  @override
  Widget build(BuildContext context) => Align(
        alignment: turn.mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
          decoration: BoxDecoration(
            color: turn.mine ? AskodoxLook.accentText : AskodoxLook.sheet,
            border: turn.mine ? null : Border.all(color: AskodoxLook.line),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(turn.text,
              style: TextStyle(fontSize: 15, height: 1.4, color: turn.mine ? AskodoxLook.sheet : AskodoxLook.text)),
        ),
      );
}

/// A found box also tells its page (onChanged), a wrapped box only gets the text.
void askodoxPutBox(AskodoxFillField f, String value) {
  final apply = f.apply;
  if (apply != null) {
    apply(value);
  } else {
    f.controller?.text = value;
  }
}

/// The boxes nothing could fill (owner 2026-12-08): named plainly, with the easy way to give them -- never "ask in
/// the chat".
String askodoxAskUnknownLine(List<String> labels, bool te) {
  final names = labels.take(3).join(', ');
  return te
      ? '$names నాకు ఇంకా తెలియదు. పైన మైక్ నొక్కి చెప్పండి, ఉదా: "$names ..." -- నేనే బాక్స్‌లో పెడతా.'
      : askodoxFill('I do not know {0} yet. Tap the mic above and just say it -- I will put it in the box.', [names]);
}

/// True only for a box the person can see now: its tab is in front (not an offstage shell tab), its page is the
/// top page, and it is laid out inside the screen. The eye never speaks about any other box.
bool askodoxBoxOnScreen(BuildContext context) {
  if (!context.mounted || !TickerMode.valuesOf(context).enabled) return false;
  final route = ModalRoute.of(context);
  if (route != null && !route.isCurrent) return false;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return false;
  final view = View.maybeOf(context);
  if (view == null) return true;
  final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return screen.overlaps(rect);
}

/// What the eye shows for ONE empty box (owner 2026-12-08): a plain line (what to write, how much, one example) and
/// ready answers -- the person's own value when ASKODOX knows it first, then likely choices. Never throws: no answer
/// = empty (the eye then says its own line).
Future<({String hint, List<String> chips})> askodoxBoxHelp(
    AskodoxPosRepository repo, String label, TextInputType keyboard, String lang) async {
  if (label.trim().isEmpty) return (hint: '', chips: const <String>[]);
  final kind = keyboard.index == TextInputType.phone.index
      ? 'phone'
      : keyboard.index == TextInputType.number.index
          ? 'number'
          : 'text';
  try {
    final out = await repo
        .formFill([
          {'key': 'box', 'label': label, 'kind': kind, 'value': ''}
        ], '', locale: lang, want: 'fill')
        .timeout(const Duration(seconds: 8));
    final value = askodoxPosMap(out['values'])['box'];
    final guesses = askodoxPosMap(out['guesses'])['box'];
    final chips = <String>[
      if (value != null && '$value'.trim().isNotEmpty) '$value',
      if (guesses is List) for (final g in guesses) '$g',
    ];
    return (hint: '${askodoxPosMap(out['hints'])['box'] ?? ''}'.trim(), chips: chips.toSet().take(4).toList());
  } catch (_) {
    return (hint: '', chips: const <String>[]);
  }
}
