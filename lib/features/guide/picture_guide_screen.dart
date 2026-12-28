import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/net/outbound_clicks.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../paymail/paymail_logic.dart' show askodoxGmailForwardingUrl;
import '../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider;
import 'box_walk.dart' show askodoxWalkGold;
import 'guide_help.dart' show askodoxGuideHelpProvider;
import 'in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import 'picture_guide_steps.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-14: "ఫోన్ సెట్టింగ్స్ ... ఒరిజినల్ స్క్రీన్ లాంటి బొమ్మలు చూపించి ఇక్కడ మీరు ఆన్ చేయాలి" — the steps outside
/// ASKODOX (phone notification access, Gmail forwarding) as drawn pictures, one tap per picture, spoken, with
/// ‹ వెనక్కి / తర్వాత › / ముగించు (owner 2026-12-20: no ఆపు; the test question is అవును / సరిచెయ్యి / కాదు). ASKODOX does what it can itself ("నేనే తెరుస్తా", copy, check) and the person only taps.
/// kind: 'phone' (notification access), 'gmailapp' (the Gmail app's notifications, owner 2026-12-16) or 'gmail'
/// (Gmail forwarding, only for people who set it up earlier).
class AskodoxPictureGuideScreen extends ConsumerStatefulWidget {
  const AskodoxPictureGuideScreen({super.key, required this.kind, this.part = 1, this.maker, this.address = '', this.filter = ''});
  final String kind;

  /// Gmail guide: which of the payment-mail page's 4 steps to start at.
  final int part;

  /// For tests: the phone maker (else asked from the phone).
  final String? maker;
  final String address;
  final String filter;

  @override
  ConsumerState<AskodoxPictureGuideScreen> createState() => _PictureGuideState();
}

class _PictureGuideState extends ConsumerState<AskodoxPictureGuideScreen> with WidgetsBindingObserver {
  List<AskodoxPicStep> _steps = const [];
  int _at = 0;
  bool _done = false;
  bool _stopped = false;
  bool _waitingAccess = false;
  String _address = '';
  String _filter = '';
  String _note = '';

  bool get _gmail => widget.kind == 'gmail';
  bool get _gmailApp => widget.kind == 'gmailapp';
  static const _device = MethodChannel('com.askodox.app/device');
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _address = widget.address;
    _filter = widget.filter;
    if (_gmailApp) {
      _steps = askodoxGmailAppSteps(widget.part);
    } else if (_gmail) {
      _steps = askodoxGmailForwardSteps();
      _at = askodoxGmailPartStart[widget.part] ?? 0;
      if (_address.isEmpty) unawaited(_loadAddress());
    } else {
      _steps = askodoxNotificationAccessSteps(askodoxPicFamily(widget.maker ?? ''));
      if (widget.maker == null) unawaited(_loadMaker());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _speak());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_gmail && _waitingAccess) unawaited(_checkAccess());
  }

  Future<void> _loadMaker() async {
    try {
      final s = await ref.read(askodoxPaymentAlertsBridgeProvider).status();
      if (!mounted) return;
      if (s['listenerAllowed'] == true) {
        setState(() {
          _done = true;
          _note = askodoxWords(_te, 'ఈ ఫోన్‌లో ఇది ఇప్పటికే ఆన్‌లో ఉంది.', 'This is already on on this phone.');
        });
        return;
      }
      final steps = askodoxNotificationAccessSteps(s['listenerPageDirect'] == true ? 'direct' : askodoxPicFamily('${s['maker'] ?? ''}'));
      setState(() {
        _steps = steps;
        _at = 0;
      });
    } catch (_) {/* not a phone: Android's own pages */}
  }

  Future<void> _loadAddress() async {
    try {
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/paymail');
      if (!mounted || out is! ApiSuccess<Map<String, Object?>>) return;
      setState(() => _address = '${out.data['address'] ?? ''}');
    } catch (_) {}
  }

  void _speak({bool asked = false}) {
    if (!mounted || _steps.isEmpty) return;
    final line = _done ? _note : _steps[_at].say(_te);
    if (!asked && !ref.read(askodoxGuideHelpProvider).voice) return; // shown, not spoken (help modes)
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _te ? 'te' : 'en').catchError((_) {}));
  }

  void _go(int to) {
    if (to < 0) return;
    if (to >= _steps.length) {
      setState(() {
        _done = true;
        _note = _gmail || _gmailApp
            ? (askodoxWords(_te, 'అయిపోయింది. బ్యాంక్ మెయిల్ రాగానే ASKODOX చెప్తుంది.', 'Done. ASKODOX speaks when a bank mail comes.'))
            : (askodoxWords(_te, 'అయిపోయింది.', 'Done.'));
      });
    } else {
      setState(() => _at = to);
    }
    _speak();
  }

  Future<void> _checkAccess() async {
    _waitingAccess = false;
    bool on = false;
    try {
      on = (await ref.read(askodoxPaymentAlertsBridgeProvider).status())['listenerAllowed'] == true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _done = on;
      _note = on
          ? (askodoxWords(_te, 'ఆన్ అయింది! ఇప్పుడు ఒక టెస్ట్ వాయిస్ వినిపించనా?', 'It is on! Shall I play a test voice now?'))
          : (askodoxWords(_te, 'ఇంకా ఆన్ కాలేదు. ఈ బొమ్మ చూసి మళ్లీ ప్రయత్నించండి.', 'Not on yet. Look at this picture and try again.'));
    });
    if (on) {
      _speak();
    } else if (ref.read(askodoxGuideHelpProvider).voice) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(_note, _te ? 'te' : 'en').catchError((_) {}));
    }
  }

  Future<void> _copy(String text, String said) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _action(AskodoxPicAction a) async {
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    switch (a) {
      case AskodoxPicAction.openSettings:
        _waitingAccess = true;
        try {
          await bridge.openListenerSettings();
        } catch (_) {}
        // The page opens straight at the list: the picture follows it.
        final list = _steps.indexWhere((s) => s.shot.hl >= 0 && s.shot.hl < s.shot.rows.length && s.shot.rows[s.shot.hl].text == 'ASKODOX');
        if (list > _at && mounted) _go(list);
      case AskodoxPicAction.checkAccess:
        await _checkAccess();
      case AskodoxPicAction.openGmail:
        await askodoxOpenOutside(context, Uri.parse(askodoxGmailForwardingUrl), source: 'picture_guide_gmail');
      case AskodoxPicAction.openGmailApp:
        try {
          await _device.invokeMethod<bool>('openPackage', {'package': 'com.google.android.gm'});
        } catch (_) {/* not a phone: the picture still shows the tap */}
      case AskodoxPicAction.copyAddress:
        await _copy(_address, askodoxWords(_te, 'అడ్రస్ కాపీ అయింది', 'Address copied'));
      case AskodoxPicAction.copyFilter:
        if (_filter.isEmpty) {
          if (mounted) context.push('/me/payments/mail?step=4');
          return;
        }
        await _copy(_filter, askodoxWords(_te, 'ఫిల్టర్ పదాలు కాపీ అయ్యాయి', 'Filter words copied'));
      case AskodoxPicAction.none:
        break;
    }
  }

  String _actionLabel(AskodoxPicAction a) => switch (a) {
        AskodoxPicAction.openSettings => askodoxWords(_te, 'నేనే తెరుస్తా', 'I will open it'),
        AskodoxPicAction.checkAccess => askodoxWords(_te, 'ఆన్ అయిందా చూడు', 'Check it is on'),
        AskodoxPicAction.openGmail || AskodoxPicAction.openGmailApp => askodoxWords(_te, 'Gmail తెరువు', 'Open Gmail'),
        AskodoxPicAction.copyAddress => askodoxWords(_te, 'అడ్రస్ కాపీ', 'Copy address'),
        AskodoxPicAction.copyFilter => askodoxWords(_te, 'ఫిల్టర్ పదాలు కాపీ', 'Copy filter words'),
        AskodoxPicAction.none => '',
      };

  @override
  Widget build(BuildContext context) {
    final title = _gmailApp
        ? (askodoxWords(_te, 'Gmail నోటిఫికేషన్ బొమ్మలతో', 'Gmail notifications in pictures'))
        : _gmail
        ? (askodoxWords(_te, 'Gmail ఫార్వర్డింగ్ బొమ్మలతో', 'Gmail forwarding in pictures'))
        : (askodoxWords(_te, 'నోటిఫికేషన్ యాక్సెస్ బొమ్మలతో', 'Notification access in pictures'));
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(title), actions: [
        IconButton(
            key: const Key('askodoxPicGuideHear'),
            tooltip: askodoxWords(_te, 'వినిపించు', 'Hear it'),
            onPressed: () => _speak(asked: true),
            icon: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText)),
      ]),
      body: SafeArea(
        child: _stopped || _done ? _endCard() : _stepView(),
      ),
    );
  }

  Widget _endCard() {
    final text = _stopped ? (askodoxWords(_te, 'సరే, ఇప్పటికి ముగించాను. ఎప్పుడైనా మళ్లీ ఇక్కడ మొదలుపెట్టండి.', 'OK, finished for now. Start again here any time.')) : _note;
    final askTest = !_gmail && _done && !_stopped && _note.contains('?');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(_stopped ? Icons.pause_circle_outline_rounded : Icons.check_circle_rounded,
              size: 64, color: _stopped ? AskodoxLook.muted : AskodoxLook.good),
          const SizedBox(height: 16),
          Text(text, key: const Key('askodoxPicGuideEnd'), textAlign: TextAlign.center, style: TextStyle(fontSize: 18, color: AskodoxLook.text)),
          const SizedBox(height: 20),
          if (askTest)
            Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
              FilledButton(
                  key: const Key('askodoxPicGuideTestYes'),
                  onPressed: () async {
                    try {
                      await ref.read(askodoxPaymentAlertsBridgeProvider).speakTest(100, personal: true);
                    } catch (_) {}
                    if (mounted) Navigator.of(context).maybePop();
                  },
                  child: Text(askodoxWords(_te, 'అవును', 'Yes'))),
              // సరిచెయ్యి: back to the first picture to change the setting.
              OutlinedButton(
                  key: const Key('askodoxPicGuideTestEdit'),
                  onPressed: () {
                    setState(() {
                      _done = false;
                      _at = 0;
                    });
                    _speak();
                  },
                  child: Text(askodoxWords(_te, 'సరిచెయ్యి', 'Change'))),
              TextButton(
                  key: const Key('askodoxPicGuideTestNo'),
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(askodoxWords(_te, 'కాదు', 'No'))),
            ])
          else
            FilledButton(
                key: const Key('askodoxPicGuideClose'),
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(askodoxWords(_te, 'సరే', 'OK'))),
        ]),
      ),
    );
  }

  Widget _stepView() {
    if (_steps.isEmpty) return const SizedBox.shrink();
    final step = _steps[_at];
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Row(children: [
          Text(_te ? 'బొమ్మ ${_at + 1} / ${_steps.length}' : askodoxFill('Picture {0} of {1}', [_at + 1, _steps.length]),
              key: const Key('askodoxPicGuideCount'), style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w600)),
          const Spacer(),
          IconButton(
              key: const Key('askodoxPicGuideSay'),
              tooltip: askodoxWords(_te, 'మళ్లీ చెప్పు', 'Say again'),
              onPressed: _speak,
              icon: const Icon(Icons.volume_up_rounded)),
        ]),
      ),
      Expanded(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: AspectRatio(
              aspectRatio: 0.56,
              // Drawn at one phone size and scaled to fit, so every phone sees the same picture.
              child: FittedBox(
                child: SizedBox(
                  width: 300,
                  height: 536,
                  child: AskodoxMockScreen(shot: step.shot, address: _address, filter: _filter, key: ValueKey('mock-$_at')),
                ),
              ),
            ),
          ),
        ),
      ),
      Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: askodoxWalkGold, width: 1.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(step.say(_te), key: const Key('askodoxPicGuideLine'), style: TextStyle(fontSize: 17, height: 1.35, color: AskodoxLook.text)),
          if (step.action != AskodoxPicAction.none) ...[
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: Key('askodoxPicGuideAction-${step.action.name}'),
              onPressed: () => _action(step.action),
              icon: const Icon(Icons.touch_app_rounded),
              label: Text(_actionLabel(step.action)),
            ),
          ],
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            OutlinedButton(
                key: const Key('askodoxPicGuideBack'),
                onPressed: _at == 0 ? null : () => _go(_at - 1),
                child: Text(askodoxWords(_te, '‹ వెనక్కి', '‹ Back'))),
            const SizedBox(width: 8),
            TextButton(
                key: const Key('askodoxPicGuideStop'),
                onPressed: () {
                  askodoxHushGuide();
                  setState(() => _stopped = true);
                },
                child: Text(askodoxWords(_te, 'ముగించు', 'Finish'))),
          ]),
          FilledButton(
              key: const Key('askodoxPicGuideNext'),
              onPressed: () => _go(_at + 1),
              child: Text(_at == _steps.length - 1 ? (askodoxWords(_te, 'అయిపోయింది', 'Done')) : (askodoxWords(_te, 'తర్వాత ›', 'Next ›')))),
        ])),
      ),
    ]);
  }
}

/// A drawn screen: a plain phone page or a browser window, with the one thing to tap ringed in gold and a finger on it.
class AskodoxMockScreen extends StatelessWidget {
  const AskodoxMockScreen({super.key, required this.shot, this.address = '', this.filter = ''});
  final AskodoxMockShot shot;
  final String address;
  final String filter;

  String _fill(String s) => s
      .replaceAll('@address', address.isEmpty ? 'yourname@fwd.askodox.com' : address)
      .replaceAll('@filter', filter.isEmpty ? 'from:(bank)' : filter);

  static const _ink = AskodoxLook.mockInk;
  static const _sub = AskodoxLook.mockSub;
  static const _blue = AskodoxLook.mockBlue;

  Widget _ring(Widget child, {bool on = true, double r = 10}) {
    if (!on) return child;
    return Stack(clipBehavior: Clip.none, children: [
      Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(r),
          border: Border.all(color: askodoxWalkGold, width: 3),
          boxShadow: [BoxShadow(color: askodoxWalkGold.withValues(alpha: 0.45), blurRadius: 10)],
        ),
        child: child,
      ),
      const Positioned(right: -6, bottom: -14, child: Icon(Icons.touch_app_rounded, color: askodoxWalkGold, size: 30)),
    ]);
  }

  Widget _trail(AskodoxMockRow r, bool ring) {
    final Widget w = switch (r.trail) {
      AskodoxMockTrail.none => const SizedBox.shrink(),
      AskodoxMockTrail.chevron => const Icon(Icons.chevron_right_rounded, color: _sub),
      AskodoxMockTrail.switchOff => const _MockSwitch(on: false),
      AskodoxMockTrail.switchOn => const _MockSwitch(on: true),
      AskodoxMockTrail.checkOff => const Icon(Icons.check_box_outline_blank_rounded, color: _sub),
      AskodoxMockTrail.checkOn => const Icon(Icons.check_box_rounded, color: _blue),
      AskodoxMockTrail.button => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(border: Border.all(color: AskodoxLook.mockLine), borderRadius: BorderRadius.circular(6)),
          child: Text(_fill(r.value), style: const TextStyle(color: _blue, fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      AskodoxMockTrail.field => Container(
          width: 120,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AskodoxLook.mockLine))),
          child: Text(_fill(r.value), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: _ink)),
        ),
    };
    return _ring(Padding(padding: const EdgeInsets.all(2), child: w), on: ring);
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      for (var i = 0; i < shot.rows.length; i++)
        _ring(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(children: [
              if (shot.rows[i].icon != null) ...[
                Icon(shot.rows[i].icon, size: 20, color: shot.rows[i].text == 'ASKODOX' ? AskodoxLook.accentText : _sub),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (shot.rows[i].text.isNotEmpty)
                    Text(shot.rows[i].text, style: const TextStyle(fontSize: 14, color: _ink)),
                  if (shot.rows[i].sub.isNotEmpty)
                    Text(_fill(shot.rows[i].sub), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: _sub)),
                ]),
              ),
              Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: _trail(shot.rows[i], i == shot.hl && shot.hlValue))),
            ]),
          ),
          on: i == shot.hl && !shot.hlValue,
        ),
    ];
    final top = Container(
      color: shot.browser ? AskodoxLook.mockBar : AskodoxLook.mockPage,
      child: Column(children: [
        // status bar
        Container(
          height: 18,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: const Row(children: [
            Text('9:41', style: TextStyle(fontSize: 12, color: _ink)),
            Spacer(),
            Icon(Icons.signal_cellular_alt_rounded, size: 11, color: _ink),
            Icon(Icons.battery_full_rounded, size: 11, color: _ink),
          ]),
        ),
        if (shot.browser)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 4, 6),
            child: Row(children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: AskodoxLook.mockPage, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    const Icon(Icons.lock_outline_rounded, size: 12, color: _sub),
                    const SizedBox(width: 4),
                    Flexible(child: Text(shot.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: _ink))),
                  ]),
                ),
              ),
              _ring(const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.more_vert_rounded, size: 18, color: _ink)),
                  on: shot.hlTop && shot.topIcon == Icons.more_vert_rounded, r: 20),
            ]),
          ),
      ]),
    );
    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(children: [
        if (shot.back && !shot.browser) const Icon(Icons.arrow_back_rounded, size: 20, color: _ink),
        const SizedBox(width: 8),
        Expanded(
          child: Text(shot.title,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: shot.browser ? 15 : 20, color: _ink)),
        ),
        if (shot.topIcon != null && !(shot.browser && shot.topIcon == Icons.more_vert_rounded))
          _ring(Padding(padding: const EdgeInsets.all(4), child: Icon(shot.topIcon, size: 20, color: _ink)), on: shot.hlTop, r: 20),
      ]),
    );
    final tabs = shot.tabs.isEmpty
        ? const SizedBox.shrink()
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              for (var i = 0; i < shot.tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 4, bottom: 6),
                  child: _ring(
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Text(shot.tabs[i], style: const TextStyle(fontSize: 12, color: _blue)),
                      ),
                      on: i == shot.tab,
                      r: 6),
                ),
            ]),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AskodoxLook.mockPage,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AskodoxLook.mockFrame, width: 6),
        ),
        child: Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            top,
            bar,
            tabs,
            Expanded(child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: Column(children: rows))),
          ]),
          if (shot.menu.isNotEmpty)
            Positioned(
              top: shot.browser ? 50 : 40,
              right: 8,
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (var i = 0; i < shot.menu.length; i++)
                      _ring(
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            child: Text(shot.menu[i], style: const TextStyle(fontSize: 13, color: _ink)),
                          ),
                          on: i == shot.menuHl,
                          r: 6),
                  ]),
                ),
              ),
            ),
          if (shot.dialogTitle.isNotEmpty)
            Positioned.fill(
              child: Container(
                color: AskodoxLook.mockScrim,
                alignment: Alignment.center,
                padding: const EdgeInsets.all(16),
                child: Material(
                  borderRadius: BorderRadius.circular(18),
                  color: AskodoxLook.mockPage,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_fill(shot.dialogTitle), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _ink)),
                      if (shot.dialogBody.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_fill(shot.dialogBody), style: const TextStyle(fontSize: 12, color: _sub)),
                      ],
                      if (shot.dialogField.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(border: Border.all(color: askodoxWalkGold, width: 2), borderRadius: BorderRadius.circular(4)),
                          child: Text(_fill(shot.dialogField), style: const TextStyle(fontSize: 12, color: _ink)),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(spacing: 4, children: [
                          for (var i = 0; i < shot.dialogButtons.length; i++)
                            _ring(
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  child: Text(shot.dialogButtons[i],
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _blue)),
                                ),
                                on: i == shot.dialogHl,
                                r: 18),
                        ]),
                      ),
                      const SizedBox(height: 8),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _MockSwitch extends StatelessWidget {
  const _MockSwitch({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 22,
        padding: const EdgeInsets.all(3),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          color: on ? AskodoxLook.mockBlue : AskodoxLook.mockOff,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Container(width: 16, height: 16, decoration: const BoxDecoration(color: AskodoxLook.mockPage, shape: BoxShape.circle)),
      );
}
