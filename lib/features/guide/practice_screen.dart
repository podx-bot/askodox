import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../steps/presentation/step_kit.dart';
import 'guide_help.dart' show askodoxGuideHelpProvider;
import 'in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-16 (help modes): learn the bill page on a pretend shop. NOTHING here can be saved: this file has no
/// repository, no network call and no phone storage -- keep it so (guard: `help_modes_test.dart`).
class AskodoxPracticeItem {
  const AskodoxPracticeItem(this.id, this.en, this.te, this.unitEn, this.unitTe, this.rupees);
  final String id;
  final String en;
  final String te;
  final String unitEn;
  final String unitTe;
  final int rupees;

  String name(bool t) => t ? te : en;
  String unit(bool t) => t ? unitTe : unitEn;
}

const askodoxPracticeItems = [
  AskodoxPracticeItem('rice', 'Rice', 'బియ్యం', '1 kg', '1 kg', 60),
  AskodoxPracticeItem('oil', 'Oil', 'నూనె', '1 packet', '1 ప్యాకెట్', 150),
  AskodoxPracticeItem('soap', 'Soap', 'సబ్బు', '1', '1', 30),
  AskodoxPracticeItem('dal', 'Dal', 'పప్పు', '1 kg', '1 kg', 120),
];

/// How the pretend customer pays; the words are the real bill page's words.
enum AskodoxPracticePay { cash, online, due }

class AskodoxPracticeLesson {
  const AskodoxPracticeLesson({required this.want, required this.pay, required this.takeEn, required this.takeTe, required this.payEn, required this.payTe});
  final Map<String, int> want;
  final AskodoxPracticePay pay;
  final String takeEn;
  final String takeTe;
  final String payEn;
  final String payTe;
}

const askodoxPracticeLessons = [
  AskodoxPracticeLesson(
    want: {'rice': 2, 'oil': 1},
    pay: AskodoxPracticePay.cash,
    takeEn: 'The customer takes 2 kg rice and 1 packet of oil. Tap Rice twice and Oil once.',
    takeTe: 'కస్టమర్ 2 kg బియ్యం, 1 నూనె ప్యాకెట్ తీసుకున్నారు. బియ్యం రెండుసార్లు, నూనె ఒకసారి నొక్కండి.',
    payEn: 'The customer gives notes. Which button?',
    payTe: 'కస్టమర్ నోట్లు ఇచ్చారు. ఏ బటన్ నొక్కాలి?',
  ),
  AskodoxPracticeLesson(
    want: {'soap': 3},
    pay: AskodoxPracticePay.online,
    takeEn: 'The customer takes 3 soaps. Tap Soap three times.',
    takeTe: 'కస్టమర్ 3 సబ్బులు తీసుకున్నారు. సబ్బు మూడుసార్లు నొక్కండి.',
    payEn: 'The customer pays with PhonePe. Which button?',
    payTe: 'కస్టమర్ PhonePe తో కట్టారు. ఏ బటన్ నొక్కాలి?',
  ),
  AskodoxPracticeLesson(
    want: {'rice': 1, 'dal': 1},
    pay: AskodoxPracticePay.due,
    takeEn: 'The customer takes 1 kg rice and 1 kg dal. Tap each once.',
    takeTe: 'కస్టమర్ 1 kg బియ్యం, 1 kg పప్పు తీసుకున్నారు. ఒక్కోటి ఒకసారి నొక్కండి.',
    payEn: 'The customer says "I will pay tomorrow". Which button?',
    payTe: 'కస్టమర్ "రేపు ఇస్తా" అన్నారు. ఏ బటన్ నొక్కాలి?',
  ),
];

class AskodoxPracticeScreen extends ConsumerStatefulWidget {
  const AskodoxPracticeScreen({super.key});

  @override
  ConsumerState<AskodoxPracticeScreen> createState() => _AskodoxPracticeScreenState();
}

class _AskodoxPracticeScreenState extends ConsumerState<AskodoxPracticeScreen> {
  int _lesson = 0;

  /// 1 = what did they take, 2 = how did they pay, 3 = done.
  int _step = 1;
  Map<String, int> _taken = {};
  String _note = '';
  bool _noteWrong = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPracticeLesson get _l => askodoxPracticeLessons[_lesson];
  int get _total => [for (final i in askodoxPracticeItems) i.rupees * (_taken[i.id] ?? 0)].fold(0, (a, b) => a + b);
  bool get _itemsRight => _l.want.entries.every((e) => _taken[e.key] == e.value);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _task();
    });
  }

  @override
  void dispose() {
    askodoxHushGuide();
    super.dispose();
  }

  void _speak(String line) {
    if (!ref.read(askodoxGuideHelpProvider).voice) return;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _te ? 'te' : 'en').catchError((Object _) {}));
  }

  void _tell(String en, String te, {bool wrong = false}) {
    final line = _te ? te : askodoxInWords(en);
    setState(() {
      _note = line;
      _noteWrong = wrong;
    });
    _speak(line);
  }

  /// What to do now.
  void _task() => _step == 1 ? _tell(_l.takeEn, _l.takeTe) : _tell(_l.payEn, _l.payTe);

  void _tapItem(AskodoxPracticeItem item) {
    final want = _l.want[item.id] ?? 0;
    final has = _taken[item.id] ?? 0;
    if (want == 0) {
      _tell('Not ${item.en}, the customer did not take it. ${_l.takeEn}', '${item.te} కాదు, కస్టమర్ అది తీసుకోలేదు. ${_l.takeTe}',
          wrong: true);
      return;
    }
    if (has >= want) {
      _tell('${item.en} is enough now.', '${item.te} సరిపోయింది.', wrong: true);
      return;
    }
    setState(() => _taken = {..._taken, item.id: has + 1});
    if (_itemsRight) _tell('Right. Now tap Next.', 'సరిగ్గా చేశారు. ఇప్పుడు "తర్వాత" నొక్కండి.');
  }

  void _next() {
    if (!_itemsRight) {
      _tell('Some items are still missing. ${_l.takeEn}', 'ఇంకా ఐటమ్స్ నొక్కాలి. ${_l.takeTe}', wrong: true);
      return;
    }
    setState(() => _step = 2);
    _task();
  }

  void _tapPay(AskodoxPracticePay pay) {
    if (pay == _l.pay) {
      setState(() => _step = 3);
      final last = _lesson == askodoxPracticeLessons.length - 1;
      _tell(last ? 'Very good! You can make bills now.' : 'Right! On the real page the bill is ready now.',
          last ? 'చాలా బాగా చేశారు! మీకు ఇప్పుడు బిల్లు చేయడం వచ్చు.' : 'సరిగ్గా చేశారు! నిజమైన పేజీలో అయితే బిల్లు ఇప్పుడు రెడీ.');
      return;
    }
    final (en, te) = switch (_l.pay) {
      AskodoxPracticePay.cash => ('Notes in hand = tap Cash.', 'చేతికి నోట్లు ఇస్తే "క్యాష్" నొక్కాలి.'),
      AskodoxPracticePay.online => ('PhonePe, GPay or any app = tap Online.', 'PhonePe, GPay, ఏ యాప్ అయినా "ఆన్‌లైన్" నొక్కాలి.'),
      AskodoxPracticePay.due => ('If they will pay later, tap Due.', 'తర్వాత ఇస్తే "బాకీ" నొక్కాలి.'),
    };
    _tell('Not that one. $en', 'అది కాదు. $te', wrong: true);
  }

  void _start(int lesson) {
    setState(() {
      _lesson = lesson;
      _step = 1;
      _taken = {};
    });
    _task();
  }

  void _leave() {
    askodoxHushGuide();
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  Widget _band() => Container(
        key: const Key('askodoxPracticeBand'),
        color: AskodoxLook.warnBg,
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(children: [
          Icon(Icons.play_circle_outline_rounded, color: AskodoxLook.warnText, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(askodoxWords(_te, 'ప్రాక్టీస్ · ఏదీ సేవ్ కాదు', 'Practice · nothing is saved'),
                style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
          ),
          TextButton(key: const Key('askodoxPracticeLeave'), onPressed: _leave, child: Text(askodoxWords(_te, 'బయటికి', 'Exit'))),
        ]),
      );

  Widget _noteCard() => Container(
        key: const Key('askodoxPracticeNote'),
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _noteWrong ? AskodoxLook.camRec : AskodoxLook.accentText, width: 2),
        ),
        child: Row(children: [
          Icon(_noteWrong ? Icons.warning_amber_rounded : Icons.touch_app_rounded,
              color: _noteWrong ? AskodoxLook.camRec : AskodoxLook.accentText),
          const SizedBox(width: 10),
          Expanded(child: Text(_note, style: TextStyle(fontSize: 16, height: 1.35, color: AskodoxLook.text))),
          IconButton(
            key: const Key('askodoxPracticeHear'),
            tooltip: askodoxWords(_te, 'వినిపించు', 'Hear it'),
            onPressed: () => unawaited(
                ref.read(askodoxGuideSpeakerProvider)(_note, _te ? 'te' : 'en').catchError((Object _) {})),
            icon: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText),
          ),
        ]),
      );

  Widget _itemTile(AskodoxPracticeItem item) {
    final n = _taken[item.id] ?? 0;
    return Material(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('askodoxPracticeItem-${item.id}'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _tapItem(item),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: n > 0 ? AskodoxLook.good : AskodoxLook.line, width: n > 0 ? 2 : 1),
          ),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.name(_te),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                Text('₹${item.rupees} · ${item.unit(_te)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
              ]),
            ),
            if (n > 0)
              Text('× $n', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AskodoxLook.good)),
          ]),
        ),
      ),
    );
  }

  List<Widget> _body() => switch (_step) {
        1 => [
            for (var i = 0; i < askodoxPracticeItems.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(child: _itemTile(askodoxPracticeItems[i])),
                  const SizedBox(width: 10),
                  Expanded(child: _itemTile(askodoxPracticeItems[i + 1])),
                ]),
              ),
          ],
        2 => [
            AskodoxStepChoice(
                key: const Key('askodoxPracticePay-cash'),
                icon: Icons.payments_outlined,
                color: AskodoxLook.good,
                title: askodoxWords(_te, 'క్యాష్', 'Cash'),
                sub: askodoxWords(_te, 'చేతికి డబ్బు', 'Money in hand'),
                onTap: () => _tapPay(AskodoxPracticePay.cash)),
            const SizedBox(height: 10),
            AskodoxStepChoice(
                key: const Key('askodoxPracticePay-online'),
                icon: Icons.qr_code_2_rounded,
                color: AskodoxLook.accentText,
                title: askodoxWords(_te, 'ఆన్‌లైన్', 'Online'),
                sub: askodoxWords(_te, 'UPI, ఏ యాప్ అయినా', 'UPI, any app'),
                onTap: () => _tapPay(AskodoxPracticePay.online)),
            const SizedBox(height: 10),
            AskodoxStepChoice(
                key: const Key('askodoxPracticePay-due'),
                icon: Icons.person_outline_rounded,
                color: AskodoxLook.warnStrong,
                title: askodoxWords(_te, 'బాకీ', 'Due'),
                sub: askodoxWords(_te, 'తర్వాత ఇస్తారు', 'Pays later'),
                onTap: () => _tapPay(AskodoxPracticePay.due)),
          ],
        _ => [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(color: AskodoxLook.good, shape: BoxShape.circle),
                child: Icon(Icons.check_rounded, size: 60, color: AskodoxLook.sheet),
              ),
            ),
          ],
      };

  @override
  Widget build(BuildContext context) {
    final last = _lesson == askodoxPracticeLessons.length - 1;
    return AskodoxStepScaffold(
      title: askodoxWords(_te, 'ప్రాక్టీస్: బిల్లు చేయి', 'Practice: make a bill'),
      sub: _te ? 'పాఠం ${_lesson + 1} / ${askodoxPracticeLessons.length}' : askodoxFill('Lesson {0} of {1}', [_lesson + 1, askodoxPracticeLessons.length]),
      step: _step,
      question: switch (_step) {
        1 => askodoxWords(_te, 'ఏం ఇచ్చారు?', 'What did they take?'),
        2 => askodoxWords(_te, 'ఎలా కట్టారు?', 'How did they pay?'),
        _ => askodoxWords(_te, 'అయింది', 'Done'),
      },
      onBack: _step == 2
          ? () {
              setState(() => _step = 1);
              _task();
            }
          : null,
      body: ListView(children: [
        _band(),
        const SizedBox(height: 12),
        if (_note.isNotEmpty) _noteCard(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _body()),
        ),
        if (_total > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Text('${askodoxWords(_te, 'మొత్తం', 'Total')} ₹$_total',
                key: const Key('askodoxPracticeTotal'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
          ),
      ]),
      bottom: _step == 2
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                FilledButton(
                  key: const Key('askodoxPracticeNext'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: _step == 1
                      ? _next
                      : last
                          ? () {
                              askodoxHushGuide();
                              context.go('/me/business');
                            }
                          : () => _start(_lesson + 1),
                  child: Text(
                      _step == 1
                          ? (askodoxWords(_te, 'తర్వాత', 'Next'))
                          : last
                              ? (askodoxWords(_te, 'నా షాప్‌లో నిజమైన బిల్లు చేస్తా', 'Make a real bill in my shop'))
                              : (askodoxWords(_te, 'తర్వాతి పాఠం', 'Next lesson')),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                if (_step == 3)
                  TextButton(
                    key: const Key('askodoxPracticeAgain'),
                    onPressed: () => _start(last ? 0 : _lesson),
                    child: Text(askodoxWords(_te, 'మళ్ళీ చేస్తా', 'Do it again')),
                  ),
              ]),
            ),
    );
  }
}
