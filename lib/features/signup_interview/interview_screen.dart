import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/app_files/app_picture.dart';
import '../../core/providers/backend_providers.dart';
import '../agents/agent_picker.dart' show askodoxShowNewShop;
import '../auth/presentation/opening_look.dart';
import '../early_access/ready_for_you.dart';
import '../guide/in_app_guide.dart' show AskodoxGuideFlow, AskodoxGuideStep, askodoxGuideProvider, askodoxAnswerSpeakerProvider, askodoxHushGuide;
import '../../shared/widgets/askodox_page_chat_bar.dart';
import '../location/application/location_controller.dart';
import '../location/domain/geo_models.dart' show LocationPermissionStatus;
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import '../shops/domain/shop_pin.dart';
import 'interview_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// The sign-up interview (owner 2026-12-06): "నమస్తే మనోహర్ గారు, మీరు ఏం చేస్తుంటారు?" -> one question at a time (voice,
/// typing or a tap answer) while the strip on top shows what is being filled for Me and My Business -> the review of what
/// ASKODOX built, each line with ✕ -> ONE yes (అవును) saves it all -> the features that fit, each with "why for you".
/// సరిచెయ్యి = back to the talk to change something; కాదు = later (owner 2026-12-20: no ఆపు). Nothing is saved before
/// the yes.
class AskodoxSignupInterviewScreen extends ConsumerStatefulWidget {
  const AskodoxSignupInterviewScreen({super.key});

  @override
  ConsumerState<AskodoxSignupInterviewScreen> createState() => _InterviewState();
}

class _InterviewState extends ConsumerState<AskodoxSignupInterviewScreen> {
  AskodoxInterview _it = const AskodoxInterview();
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final Set<String> _later = {};
  final Set<String> _howOpen = {};
  String _lastSaid = '';

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return const ['te', 'hi', 'en'].contains(code) ? code : 'en';
  }

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _place => ref.read(locationControllerProvider).displayLocation ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await _run(() async {
      var json = await _repo.interviewState();
      final status = '${json['status'] ?? 'none'}';
      if (status == 'none' || status == 'skipped') {
        final name = (ref.read(askodoxUserProfileProvider).valueOrNull?.name ?? '').trim();
        json = await _repo.interviewStart(name, _lang, restart: status == 'skipped');
      }
      return json;
    });
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _run(Future<AskodoxJson> Function() call) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final json = await call();
      if (!mounted) return;
      final before = _it.status;
      setState(() => _it = AskodoxInterview.fromJson(json));
      if (_it.talking) {
        _toBottom();
      } else if (_it.status != before) {
        _toTop();
      }
      _sayLatest();
    } catch (_) {
      if (mounted) {
        setState(() => _error = askodoxWords(_te, 'ఇప్పుడు కుదరలేదు. మళ్లీ ప్రయత్నించండి.', 'Could not do that now. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _doneLine(bool te) => askodoxWords(te, 'అయిపోయింది! ప్రొఫైల్ సెటప్ పూర్తి. మీరు ఈ రోజే బిజినెస్ నడపొచ్చు.', 'Done! Your profile is set up. You can run your business today.');

  /// Said once when the setup is done: the done line, then how to learn each feature below.
  String _doneSaid(bool te) => '${_doneLine(te)} ${askodoxInterviewFeaturesIntro(te)}';

  /// Every new question is spoken (many people cannot read); the same app voice as the page guide.
  void _sayLatest() {
    if (!askodoxInterviewSpeaks) return;
    final line = askodoxInterviewLineToSay(_it, _lastSaid, doneLine: _doneSaid(_te));
    if (line == null) return;
    _speak(line);
  }

  void _speak(String line) {
    _lastSaid = line;
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(line, _lang).catchError((_) {}));
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          unawaited(_scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
        }
      });

  /// What was built is read from its first line.
  void _toTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  Future<void> _say(String text) async {
    final said = text.trim();
    if (said.isEmpty || _busy) return;
    _input.clear();
    if (_it.reviewing) {
      await _run(() => _repo.interviewChange(said, place: _place));
    } else {
      final seen = _it.turns.length;
      await _run(() => _repo.interviewAnswer(said, place: _place, seen: seen));
    }
  }

  /// 📍 "I am at the shop now": the phone's own location becomes the shop's map pin (owner 2026-12-07: "గూగుల్ మ్యాప్
  /// లొకేషన్ అయితే కావాలిగా"). Asked only while the talk asks the shop's location; never a guess.
  Future<void> _pin() async {
    final te = _te;
    final gate = ref.read(deviceLocationGatewayProvider);
    try {
      if (await gate.ensurePermission() != LocationPermissionStatus.granted) {
        setState(() => _error = askodoxWords(te, 'లొకేషన్ అనుమతి లేదు. షాప్ ఉన్న వీధి / దగ్గరి గుర్తు మాటతో చెప్పండి.', 'Location is not allowed. Say the street or a landmark instead.'));
        return;
      }
      final point = await gate.getCurrentPosition();
      if (point == null || point.mocked || !mounted) return;
      await _run(() => _repo.interviewPin(point.latitude, point.longitude, label: _place, ref: _it.askingRef));
    } catch (_) {
      if (mounted) {
        setState(() => _error = askodoxWords(te, 'లొకేషన్ దొరకలేదు. మళ్లీ నొక్కండి లేదా వీధి పేరు చెప్పండి.', 'Could not get the location. Try again or say the street.'));
      }
    }
  }

  /// The shop's place for somebody who sits at home now: chosen on the map, never the phone's own place.
  Future<void> _pinOnMap() async {
    final here = ref.read(locationControllerProvider);
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(_te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
        center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null);
    if (place == null || !mounted) return;
    var words = askodoxShopAddress(place.label);
    if (words.length > 160) words = words.substring(0, 160); // the server takes 160
    await _run(() => _repo.interviewPin(place.latitude, place.longitude, label: words, ref: _it.askingRef, fromMap: true));
  }

  /// The one yes; then the pages the interview opened for this person are read before any of them is opened, so
  /// "Open" / "Show" never lands on 🚧 (Early Access, owner 2026-12-09).
  Future<AskodoxJson> _confirm() async {
    final json = await _repo.interviewConfirm();
    // A shop was made: Home opens on My Business with that shop (nothing made = the side stays as it is).
    if (mounted) await askodoxShowNewShop(ref, AskodoxInterview.fromJson(json).newShopId);
    if (!mounted) return json;
    await askodoxRefreshEarlyAccessPages(ref.read(askodoxSignedApiProvider));
    return json;
  }

  /// Opening a feature's page from here is the person's yes for that page.
  void _openFeature(String route) {
    unawaited(askodoxEarlyAccessOpened(ref.read(askodoxSignedApiProvider), route));
    unawaited(context.push(route));
  }

  /// 👆 Show: open the feature's page and point at the button it starts with (the in-app guide); the line is spoken.
  void _showMe(AskodoxInterviewFeature f) {
    if (f.route.isEmpty) return;
    final te = _te;
    _openFeature(f.route);
    final key = askodoxInterviewShowKeys[f.id];
    if (key == null) {
      _speak(askodoxInterviewHowToSay(f));
      return;
    }
    final line = askodoxInterviewShowLine(f, te);
    ref.read(askodoxGuideProvider.notifier).start(AskodoxGuideFlow('interview_${f.id}', f.name, f.name, const [], [
      AskodoxGuideStep(key, line, line, info: true),
    ], listed: false));
  }

  Future<void> _notNow() async {
    askodoxHushGuide();
    try {
      await _repo.interviewSkip();
    } catch (_) {}
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final lastLine = _it.turns.where((t) => t.fromAskodox).lastOrNull;
    return Theme(
      data: askodoxOpeningTheme(Theme.of(context)).copyWith(appBarTheme: Theme.of(context).appBarTheme.copyWith(backgroundColor: AskodoxLook.bgTop)),
      child: Scaffold(
        backgroundColor: AskodoxLook.bgTop,
        appBar: AskodoxAppBar(
          title: Text(askodoxWords(te, 'మీ గురించి', 'About you')),
          actions: [
            if (!_it.done)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: TextButton(
                  key: const Key('askodoxInterviewLater'),
                  onPressed: _busy ? null : _notNow,
                  child: Text(askodoxWords(te, 'తర్వాత', 'Later')),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: _loading
              ? const AskodoxPageLoading()
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(children: [
                      if (_it.talking && (_it.filledMe.isNotEmpty || _it.filledBusiness.isNotEmpty)) _fillStrip(te),
                      Expanded(
                        child: ListView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                          children: [
                            if (!_it.reviewing && !_it.done)
                              for (final t in _it.turns) _bubble(t),
                            if (_it.talking) ..._ways(te),
                            if (_it.reviewing) ..._review(te, lastLine),
                            if (_it.done) ..._done(te),
                            if (_error != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(_error!, style: askodoxOpeningText(AskodoxLook.warnStrong)),
                              ),
                            if (_busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
                          ],
                        ),
                      ),
                      if (_it.reviewing) _reviewAnswers(te),
                      if (_it.done) _doneButtons(te) else _composer(te),
                    ]),
                  ),
                ),
        ),
      ),
    );
  }

  /// What was understood so far, in one line over the talk (nothing yet = no line).
  Widget _fillStrip(bool te) => Padding(
        key: const Key('askodoxInterviewFill'),
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true, // the newest one is always in view
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Text(askodoxWords(te, 'మీ కోసం నిండుతోంది', 'Filling for you'), style: askodoxOpeningText(AskodoxLook.muted, 15)),
            for (final i in [..._it.filledMe, ..._it.filledBusiness])
              Container(
                margin: const EdgeInsetsDirectional.only(start: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: AskodoxLook.saidTint, borderRadius: BorderRadius.circular(16)),
                child: Text('✓ $i', style: askodoxOpeningText(AskodoxLook.text, 15).copyWith(fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
      );

  /// ASKODOX's words stand on the page itself, the person's own in a soft box.
  Widget _bubble(AskodoxInterviewTurn t) => t.fromAskodox
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Padding(padding: const EdgeInsets.only(top: 8), child: Text(t.text, style: askodoxOpeningText(AskodoxLook.text, 18)))),
            IconButton(
              key: const Key('askodoxInterviewHear'),
              tooltip: askodoxWords(_te, 'వినండి', 'Listen'),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText),
              onPressed: () => _speak(t.text),
            ),
          ]),
        )
      : Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Container(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: AskodoxLook.saidTint,
              borderRadius: const BorderRadiusDirectional.only(
                  topStart: Radius.circular(22), topEnd: Radius.circular(22), bottomStart: Radius.circular(22), bottomEnd: Radius.circular(6)),
            ),
            child: Text(t.text, style: askodoxOpeningText(AskodoxLook.text, 18)),
          ),
        );

  /// What can be tapped for the last question, right under it: a small phone has no room for it over the box.
  List<Widget> _ways(bool te) {
    final chips = _it.chips;
    // Somebody who types says the place in words: with the keyboard up the two place buttons only stand in the way.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return [
      if (chips.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, c) in chips.indexed)
              ActionChip(
                key: Key('askodoxInterviewChip-$i'),
                label: Text(c),
                onPressed: _busy ? null : () => unawaited(_say(c)),
              ),
          ]),
        ),
      if (_it.wantsPin && !typing) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('askodoxInterviewPin'),
              style: FilledButton.styleFrom(
                  backgroundColor: AskodoxLook.dock,
                  foregroundColor: AskodoxLook.dockInk,
                  minimumSize: const Size.fromHeight(54),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(27)),
                  textStyle: askodoxOpeningText(AskodoxLook.text, 16).copyWith(height: 1.25, fontWeight: FontWeight.w600)),
              onPressed: _busy ? null : () => unawaited(_pin()),
              icon: const Icon(Icons.place_rounded),
              label: Text(askodoxWords(te, 'నేను ఇప్పుడు షాప్ దగ్గరే ఉన్నాను — ఈ లొకేషన్ తీసుకో', 'I am at the shop now — take this location')),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: OutlinedButton.icon(
            key: const Key('askodoxInterviewPinMap'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                foregroundColor: AskodoxLook.text,
                backgroundColor: AskodoxLook.sheet,
                side: BorderSide(color: AskodoxLook.line, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
                textStyle: askodoxOpeningText(AskodoxLook.text, 16).copyWith(height: 1.3, fontWeight: FontWeight.w600)),
            onPressed: _busy ? null : () => unawaited(_pinOnMap()),
            icon: const Icon(Icons.map_outlined),
            label: Text(askodoxWords(te, 'మ్యాప్‌లో చూపిస్తాను', 'I will show it on the map')),
          ),
        ),
      ],
      if (_it.talking && _it.turns.length > 3)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('askodoxInterviewShow'),
            onPressed: _busy ? null : () => unawaited(_run(_repo.interviewShow)),
            child: Text(askodoxWords(te, 'చాలు, తయారైనది చూపించు', 'Enough, show what you built')),
          ),
        ),
    ];
  }

  Widget _composer(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        // Owner 2026-12-12: the same Claude-style bar as every chat box. This talk is the sign-up interview itself,
        // so the round button is always Send (no Talk that would leave the interview).
        child: AskodoxPageChatBar(
          keyPrefix: 'askodoxInterview',
          fieldKey: const Key('askodoxInterviewInput'),
          micKey: const Key('askodoxInterviewMic'),
          sendKey: const Key('askodoxInterviewSend'),
          controller: _input,
          lang: _lang,
          enabled: !_busy,
          talk: false,
          multiline: true,
          maxLines: 3,
          clearOnSend: false,
          hint: _it.reviewing
              ? (askodoxWords(te, 'ఏమి మార్చాలో చెప్పండి…', 'Say what to change…'))
              : (askodoxWords(te, 'మాటతో లేదా టైప్ చేసి చెప్పండి…', 'Speak or type…')),
          onSend: (t) => unawaited(_say(t)),
        ),
      );

  Widget _card(List<Widget> children) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(24), border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(t, style: askodoxOpeningTitle(AskodoxLook.accentText, 19)),
      );

  /// The picture over what was built: a street of shops for a shop, a family buying for everybody else.
  Widget _band({required bool shop}) => MediaQuery.sizeOf(context).height < askodoxOpeningPictureFrom
      ? const SizedBox.shrink()
      : ExcludeSemantics(
          child: Container(
            height: 168,
            margin: const EdgeInsets.only(bottom: 14),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), color: AskodoxLook.dock),
            child: AskodoxAppPicture(shop ? askodoxOpeningPictures.join : askodoxOpeningPictures.buy, fallback: ColoredBox(color: AskodoxLook.dock)),
          ),
        );

  Widget _removable(String ref, String text) => Row(children: [
        Expanded(child: Text(text, style: askodoxOpeningText(AskodoxLook.text))),
        IconButton(
          key: Key('askodoxInterviewRemove-$ref'),
          tooltip: askodoxWords(_te, 'తీసేయి', 'Remove'),
          onPressed: _busy ? null : () => unawaited(_run(() => _repo.interviewRemove(ref))),
          icon: Icon(Icons.close_rounded, color: AskodoxLook.muted),
        ),
      ]);

  List<Widget> _review(bool te, AskodoxInterviewTurn? lastLine) => [
        _band(shop: _it.shops.isNotEmpty),
        AskodoxOpeningTitle(_it.shops.isEmpty
            ? askodoxWords(te, 'మీ గురించి ఇలా రాసుకున్నాను', 'This is what I wrote about you')
            : askodoxWords(te, 'మీ షాపు ఇలా పెట్టాను', 'I set up your shop like this')),
        const SizedBox(height: 4),
        Text(askodoxWords(te, 'మీరు చెప్పిన దాన్ని బట్టి ఇవి రెడీ చేశాను. వద్దనిదాన్ని ✕ నొక్కండి. మీరు "అవును" అంటేనే సేవ్ అవుతాయి.', 'I set these up from what you said. Tap ✕ on anything you do not want. Nothing is saved until you say yes.'),
            style: askodoxOpeningText(AskodoxLook.muted, 16)),
        if (lastLine != null) _bubble(lastLine),
        if (_it.meLines.isNotEmpty)
          _card([
            _title(askodoxWords(te, 'నేను పేజీ', 'Me page')),
            for (final l in _it.meLines) _removable(l.ref, l.text),
          ]),
        for (final s in _it.shops)
          _card([
            Row(children: [
              Expanded(child: _title('${askodoxWords(te, 'నా బిజినెస్', 'My Business')} · ${s.name}')),
              IconButton(
                key: Key('askodoxInterviewRemove-${s.ref}'),
                tooltip: askodoxWords(te, 'తీసేయి', 'Remove'),
                onPressed: _busy ? null : () => unawaited(_run(() => _repo.interviewRemove(s.ref))),
                icon: Icon(Icons.close_rounded, color: AskodoxLook.muted),
              ),
            ]),
            if (s.kind.isNotEmpty || s.town.isNotEmpty)
              Text([s.kind, s.town].where((e) => e.isNotEmpty).join(' · '),
                  style: askodoxOpeningText(AskodoxLook.muted, 16)),
            const SizedBox(height: 6),
            for (final p in s.pages)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('✓ $p', style: askodoxOpeningText(AskodoxLook.text)),
              ),
            if (s.needsState) ...[
              const SizedBox(height: 8),
              Text(askodoxWords(te, 'ఈ షాప్ ఏ రాష్ట్రంలో ఉంది?', 'Which State is this shop in?'),
                  style: askodoxOpeningText(AskodoxLook.warnStrong).copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final (code, teName, enName) in askodoxInterviewStates)
                  ActionChip(
                    key: Key('askodoxInterviewState-${s.ref}-$code'),
                    label: Text(te ? teName : askodoxInWords(enName)),
                    onPressed: _busy ? null : () => unawaited(_run(() => _repo.interviewSetState(s.ref, code))),
                  ),
              ]),
            ],
          ]),
        if (_it.suggestions.isNotEmpty)
          _card([
            _title(askodoxWords(te, 'మీకు పనికొచ్చేవి (సెటప్ తర్వాత చూపిస్తాను)', 'Useful for you (shown after the setup)')),
            for (final f in _it.suggestions.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('• ${f.name}: ${f.why}', style: askodoxOpeningText(AskodoxLook.text, 16)),
              ),
          ]),
      ];

  /// The three answers, always in view under what was built.
  Widget _reviewAnswers(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_it.needsState)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(askodoxWords(te, 'పైన షాప్ రాష్ట్రం ఎంచుకున్నాక "అవును" పనిచేస్తుంది.', 'Pick the shop\'s State above, then "Yes" works.'),
                  style: askodoxOpeningText(AskodoxLook.warnStrong, 15)),
            ),
          AskodoxOpeningAnswers(
            yesKey: const Key('askodoxInterviewYes'),
            changeKey: const Key('askodoxInterviewChange'),
            noKey: const Key('askodoxInterviewStop'),
            yes: askodoxWords(te, 'అవును', 'Yes'),
            change: askodoxWords(te, 'సరిచెయ్యి', 'Change'),
            no: askodoxWords(te, 'కాదు', 'No'),
            onYes: _busy || _it.needsState ? null : () => unawaited(_run(_confirm)),
            onChange: _busy ? null : () => unawaited(_run(() => _repo.interviewChange('', place: _place))),
            onNo: _busy ? null : _notNow,
          ),
        ]),
      );

  ButtonStyle get _small => OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        foregroundColor: AskodoxLook.text,
        backgroundColor: AskodoxLook.sheet,
        side: BorderSide(color: AskodoxLook.line, width: 1.5),
        shape: const StadiumBorder(),
        textStyle: askodoxOpeningText(AskodoxLook.text, 16).copyWith(height: 1.25, fontWeight: FontWeight.w600),
      );

  /// One feature: what it is for you, then the three ways to learn it (owner 2026-12-07: "ఒకళ్ళు చెబితేనో, చూపిస్తేనో
  /// మాత్రమే అర్థమవుతుంది" -- చెప్పు / చూపించు / చేయి).
  Widget _featureRow(AskodoxInterviewFeature f, bool te) {
    final open = _howOpen.contains(f.id);
    return Container(
      key: Key('askodoxInterviewFeatureRow-${f.id}'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: f.said ? AskodoxLook.saidTint : AskodoxLook.sheet,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AskodoxLook.line, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(f.name, style: askodoxOpeningTitle(AskodoxLook.text, 19)),
        const SizedBox(height: 2),
        Text(f.why, style: askodoxOpeningText(AskodoxLook.text, 16)),
        if (open && f.how.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(f.how, key: Key('askodoxInterviewHowText-${f.id}'),
              style: askodoxOpeningText(AskodoxLook.muted, 16)),
        ],
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            key: Key('askodoxInterviewHow-${f.id}'),
            style: _small,
            onPressed: () {
              setState(() => _howOpen.add(f.id));
              _speak(askodoxInterviewHowToSay(f));
            },
            icon: const Icon(Icons.volume_up_rounded, size: 18),
            label: Text(askodoxWords(te, 'చెప్పు', 'Tell')),
          ),
          if (f.route.isNotEmpty)
            OutlinedButton.icon(
              key: Key('askodoxInterviewShowMe-${f.id}'),
              style: _small,
              onPressed: () => _showMe(f),
              icon: const Icon(Icons.touch_app_rounded, size: 18),
              label: Text(askodoxWords(te, 'చూపించు', 'Show')),
            ),
          FilledButton(
            key: Key('askodoxInterviewFeature-${f.id}'),
            style: FilledButton.styleFrom(
                minimumSize: const Size(64, 48), textStyle: askodoxOpeningText(AskodoxLook.text, 16).copyWith(height: 1.25, fontWeight: FontWeight.w700)),
            onPressed: () {
              if (f.act == 'later' || f.route.isEmpty) {
                setState(() => _later.add(f.id));
              } else {
                _openFeature(f.route);
              }
            },
            child: Text(askodoxInterviewActLabel(f.act, te)),
          ),
        ]),
      ]),
    );
  }

  List<Widget> _done(bool te) {
    final shown = [for (final f in _it.features) if (!_later.contains(f.id)) f];
    return [
      _band(shop: _it.madeShops.isNotEmpty),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: AskodoxOpeningTitle(_doneLine(te), key: const Key('askodoxInterviewDone'), size: 24)),
        const SizedBox(width: 10),
        AskodoxOpeningHear(label: askodoxWords(te, 'వినండి', 'Listen'), onTap: () => _speak(_doneSaid(te))),
      ]),
      for (final s in _it.madeShops)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('✓ $s', style: askodoxOpeningText(AskodoxLook.good, 18).copyWith(fontWeight: FontWeight.w700)),
        ),
      if (_it.skippedShops.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            te ? '${_it.skippedShops.join(', ')}: తర్వాత "షాప్ పెట్టు" అని చెప్పండి.' : askodoxFill('{0}: say "add my shop" later.', [_it.skippedShops.join(', ')]),
            style: askodoxOpeningText(AskodoxLook.muted, 16),
          ),
        ),
      if (shown.isNotEmpty) ...[
        const SizedBox(height: 18),
        _title(askodoxWords(te, 'మీకు ఇంకా ఉపయోగపడేవి', 'More that helps you')),
        Text(askodoxInterviewFeaturesIntro(te), style: askodoxOpeningText(AskodoxLook.muted, 16)),
        for (final f in shown) _featureRow(f, te),
      ],
    ];
  }

  /// Home, and the talk again (owner 2026-12-07: a finished interview can be done again -- a new shop, wrong answers; what was
  /// saved stays, a shop with the same name is never made twice).
  Widget _doneButtons(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(
            key: const Key('askodoxInterviewHome'),
            onPressed: () => context.go('/'),
            child: AskodoxButtonWord(askodoxWords(te, 'హోమ్‌కి వెళ్దాం', 'Go to Home')),
          ),
          TextButton(
            key: const Key('askodoxInterviewRedo'),
            onPressed: _busy
                ? null
                : () {
                    _lastSaid = '';
                    final name = (ref.read(askodoxUserProfileProvider).valueOrNull?.name ?? '').trim();
                    unawaited(_run(() => _repo.interviewStart(name, _lang, restart: true)));
                  },
            child: AskodoxButtonWord(askodoxWords(te, 'మళ్ళీ మాట్లాడదాం (కొత్త షాప్ / మార్పులు)', 'Talk again (a new shop / changes)')),
          ),
        ]),
      );
}
