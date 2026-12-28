import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/diagnostics/test_mode.dart';
import '../guide/in_app_guide.dart';
import '../home/presentation/question_mic.dart';
import 'test_guide_logic.dart';
import '../../core/i18n/app_words.dart';

/// The floating voice test card above every screen (owner 2026-12-05), mounted in the app builder.
///
/// It reads each step aloud, lights up the step's button, and takes "Done" / "Not like this" (a spoken or typed
/// note) / Pass / Fail. It sits in its OWN [Overlay] so its mic button and note box work above the router, and it
/// moves to the top when the button to press is in the lower half of the screen. It never blocks the screen
/// underneath: only the card itself takes touches.
class AskodoxTestGuideBar extends ConsumerStatefulWidget {
  const AskodoxTestGuideBar({super.key, required this.child, this.router});
  final Widget child;
  final GoRouter? router;

  @override
  ConsumerState<AskodoxTestGuideBar> createState() => _AskodoxTestGuideBarState();
}

class _AskodoxTestGuideBarState extends ConsumerState<AskodoxTestGuideBar> {
  final _stackKey = GlobalKey();
  final _appKey = GlobalKey();
  final _cardKey = GlobalKey();
  late final OverlayEntry _entry = OverlayEntry(builder: (context) => _layer(context));
  Timer? _scan;
  Rect? _rect;
  String? _spoken;
  bool _noting = false;
  bool _typing = false;
  String? _saved;
  final _typed = TextEditingController();

  bool get _te => Localizations.maybeLocaleOf(context)?.languageCode == 'te';

  @override
  void initState() {
    super.initState();
    ref.listenManual<AskodoxTestRun?>(askodoxTestGuideProvider, (previous, next) {
      if (next == null) {
        _scan?.cancel();
        _scan = null;
        _rect = null;
      } else {
        _scan ??= Timer.periodic(const Duration(milliseconds: 400), (_) => _locate());
        _speak(next);
      }
      _entry.markNeedsBuild();
    });
    // A run kept from before (the app was closed in the middle): carry on after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final run = ref.read(askodoxTestGuideProvider);
      if (!mounted || run == null) return;
      _scan ??= Timer.periodic(const Duration(milliseconds: 400), (_) => _locate());
      _speak(run);
      _entry.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    _scan?.cancel();
    _typed.dispose();
    super.dispose();
  }

  String _screen() =>
      widget.router?.routeInformationProvider.value.uri.path ?? AskodoxTestLog.instance.currentScreen;

  // ----------------------------------------------------------------- voice --
  String _line(AskodoxTestRun run) {
    final te = _te;
    final t = run.test;
    if (t == null) {
      return te
          ? 'అన్ని టెస్టులు అయిపోయాయి. ${run.passed} పాస్, ${run.failed} ఫెయిల్. ధన్యవాదాలు.'
          : askodoxFill('All tests are done. {0} passed, {1} failed. Thank you.', [run.passed, run.failed]);
    }
    return switch (run.phase) {
      AskodoxTestPhase.intro => te
          ? 'టెస్ట్ ${t.no}. ${t.titleTe}. ${t.whyTe} సిద్ధమైతే మొదలు నొక్కండి.'
          : askodoxFill('Test {0}. {1}. {2} Tap Start when ready.', [t.no, t.titleEn, t.whyEn]),
      AskodoxTestPhase.steps => run.currentStep?.say(te) ?? '',
      AskodoxTestPhase.verdict => te
          ? 'ఇలా రావాలి: ${t.expectTe.join(' ')} వచ్చిందా? పాస్ లేదా ఫెయిల్ నొక్కండి.'
          : askodoxFill('This should happen: {0} Did it? Tap Pass or Fail.', [t.expectEn.join(' ')]),
    };
  }

  void _speak(AskodoxTestRun run, {bool again = false}) {
    if (run.collapsed && !again) return;
    final key = '${run.runId}:${run.index}:${run.phase.name}:${run.step}';
    if (_spoken == key && !again) return;
    _spoken = key;
    final line = _line(run);
    if (line.isEmpty) return;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _te ? 'te' : 'en'));
  }

  // ------------------------------------------------------------- highlight --
  void _locate() {
    final run = ref.read(askodoxTestGuideProvider);
    final target = run?.currentStep?.target ?? '';
    Rect? rect;
    final root = _appKey.currentContext as Element?;
    if (target.isNotEmpty && root != null && !(run?.collapsed ?? true)) {
      final element = askodoxFindKeyed(root, target);
      if (element != null && _reachable(element)) rect = _rectOf(element);
    }
    if (rect != _rect && mounted) {
      _rect = rect;
      _entry.markNeedsBuild();
    }
  }

  Rect? _rectOf(Element e) {
    final box = e.renderObject as RenderBox?;
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || stack == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: stack) & box.size;
  }

  /// The button is on the page in front (not a page underneath); our own card may cover it.
  bool _reachable(Element e) {
    final box = e.renderObject as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, centre, View.of(context).viewId);
    final card = _cardKey.currentContext?.findRenderObject();
    for (final entry in result.path) {
      RenderObject? node = entry.target is RenderObject ? entry.target as RenderObject : null;
      while (node != null) {
        if (identical(node, box) || (card != null && identical(node, card))) return true;
        node = node.parent;
      }
    }
    return false;
  }

  // ---------------------------------------------------------------- notes --
  void _saveNote(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final run = ref.read(askodoxTestGuideProvider);
    ref.read(askodoxTestGuideProvider.notifier).note(clean, _screen());
    askodoxTestLog('note', detail: {
      'test_guide': true,
      'test': run?.test?.no,
      'step': (run?.step ?? 0) + 1,
      'text': clean,
    });
    _typed.clear();
    setState(() {
      _noting = false;
      _typing = false;
      _saved = clean;
    });
    _entry.markNeedsBuild();
    unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxWords(_te, 'నోట్ అయింది.', 'Noted.'), _te ? 'te' : 'en'));
  }

  // ------------------------------------------------------------------- UI --
  @override
  Widget build(BuildContext context) {
    // The overlay stays in the tree (an entry cannot move between overlays); with no run it draws nothing and
    // every touch goes to the app underneath.
    return Stack(key: _stackKey, children: [
      KeyedSubtree(key: _appKey, child: widget.child),
      Positioned.fill(child: Overlay(initialEntries: [_entry])),
    ]);
  }

  Widget _layer(BuildContext context) {
    final run = ref.read(askodoxTestGuideProvider);
    if (run == null) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    final padding = MediaQuery.paddingOf(context);
    final rect = _rect;
    // The button to press is low on the screen: the card goes up so it never covers it.
    final atTop = rect != null && rect.center.dy > size.height * .5;
    return Stack(children: [
      if (rect != null && !run.collapsed)
        Positioned.fill(
            child: IgnorePointer(child: CustomPaint(key: const Key('askodoxTestGuideRing'), painter: _RingPainter(rect)))),
      if (run.collapsed)
        Positioned(right: 8, top: size.height * .42, child: _pill(run))
      else
        Positioned(
          left: 8,
          right: 8,
          top: atTop ? padding.top + 6 : null,
          bottom: atTop ? null : 8 + (insets > 0 ? insets : padding.bottom),
          child: _card(run),
        ),
    ]);
  }

  Widget _pill(AskodoxTestRun run) => Material(
        key: const Key('askodoxTestGuidePill'),
        color: AskodoxLook.accentText,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => ref.read(askodoxTestGuideProvider.notifier).collapse(false),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Text(
                run.finished ? (askodoxWords(_te, 'టెస్ట్ ✓', 'Test ✓')) : (_te ? 'టెస్ట్ ${run.test?.no}' : askodoxFill('Test {0}', [run.test?.no])),
                style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800)),
          ),
        ),
      );

  Widget _card(AskodoxTestRun run) {
    final te = _te;
    final t = run.test;
    final controller = ref.read(askodoxTestGuideProvider.notifier);
    final stepPart = t != null && run.phase == AskodoxTestPhase.steps
        ? (te ? ' · స్టెప్ ${run.step + 1} / ${t.steps.length}' : askodoxFill(' · step {0} / {1}', [run.step + 1, t.steps.length]))
        : '';
    final header = t == null
        ? (askodoxWords(te, 'టెస్టులు అయిపోయాయి', 'Tests done'))
        : (te ? 'టెస్ట్ ${t.no} / ${run.batch.tests.length}$stepPart' : askodoxFill('Test {0} / {1}{2}', [t.no, run.batch.tests.length, stepPart]));
    return Material(
      key: _cardKey,
      color: AskodoxLook.sheet,
      elevation: 6,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.accentText, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(header,
                    key: const Key('askodoxTestGuideHeader'),
                    style: TextStyle(fontWeight: FontWeight.w900, color: AskodoxLook.accentText))),
            _small(askodoxWords(te, 'మళ్ళీ చెప్పు', 'Again'), const Key('askodoxTestGuideAgain'), () => _speak(run, again: true)),
            _small(askodoxWords(te, 'దాచు', 'Hide'), const Key('askodoxTestGuideHide'), () => controller.collapse(true)),
          ]),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: SingleChildScrollView(child: _body(run)),
          ),
          if (_saved != null && !_noting)
            Text(te ? '✓ నోట్ అయింది: $_saved' : askodoxFill('✓ Noted: {0}', [_saved]),
                key: const Key('askodoxTestGuideSaved'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.good)),
          const SizedBox(height: 6),
          if (_noting) _notePanel(run) else _buttons(run),
        ]),
      ),
    );
  }

  Widget _body(AskodoxTestRun run) {
    final te = _te;
    final t = run.test;
    final big = TextStyle(fontSize: 16, height: 1.35, color: AskodoxLook.text, fontWeight: FontWeight.w600);
    if (t == null) {
      return Text(
          te
              ? '${run.passed} పాస్ · ${run.failed} ఫెయిల్. ఫలితాలు ${run.unsent.isEmpty ? 'పంపాం ✓' : 'ఇంటర్నెట్ / సైన్ ఇన్ రాగానే పంపుతాం'}.'
              : askodoxFill('{0} passed · {1} failed. Results {2}.', [run.passed, run.failed, run.unsent.isEmpty ? askodoxWordsFor('sent ✓') : askodoxWordsFor('will be sent when online and signed in')]),
          style: big);
    }
    return switch (run.phase) {
      AskodoxTestPhase.intro => Text('${t.title(te)}\n${t.why(te)}', style: big),
      AskodoxTestPhase.steps => Text(run.currentStep?.say(te) ?? '', key: const Key('askodoxTestGuideStep'), style: big),
      AskodoxTestPhase.verdict => Text('${askodoxWords(te, 'ఇలా రావాలి:', 'Should happen:')}\n• ${t.expect(te).join('\n• ')}',
          key: const Key('askodoxTestGuideExpect'), style: big),
    };
  }

  Widget _buttons(AskodoxTestRun run) {
    final te = _te;
    final controller = ref.read(askodoxTestGuideProvider.notifier);
    if (run.finished) {
      return Row(children: [
        Expanded(
            child: _big(askodoxWords(te, 'ముగించు', 'Finish'), const Key('askodoxTestGuideFinish'), AskodoxLook.accentText, () {
          unawaited(controller.stop());
        })),
      ]);
    }
    final notBtn = _big(askodoxWords(te, 'ఇలా కాదు', 'Not like this'), const Key('askodoxTestGuideNot'), AskodoxLook.warnStrong,
        () => setState(() {
              _noting = true;
              _saved = null;
              _entry.markNeedsBuild();
            }));
    return switch (run.phase) {
      AskodoxTestPhase.intro => Row(children: [
          Expanded(
              child: _big(askodoxWords(te, 'మొదలు', 'Start'), const Key('askodoxTestGuideStart'), AskodoxLook.accentText, () {
            setState(() => _saved = null);
            controller.begin();
          })),
          const SizedBox(width: 8),
          _small(askodoxWords(te, 'వదిలేయ్', 'Skip'), const Key('askodoxTestGuideSkip'), () => controller.verdict('skip')),
        ]),
      AskodoxTestPhase.steps => Row(children: [
          Expanded(
              child: _big(askodoxWords(te, 'అయింది ✓', 'Done ✓'), const Key('askodoxTestGuideDone'), AskodoxLook.good, () {
            setState(() => _saved = null);
            controller.next();
          })),
          const SizedBox(width: 8),
          Expanded(child: notBtn),
          _small(askodoxWords(te, 'వెనక్కి', 'Back'), const Key('askodoxTestGuideBack'), controller.back),
        ]),
      AskodoxTestPhase.verdict => Row(children: [
          Expanded(
              child: _big(askodoxWords(te, 'పాస్ ✓', 'Pass ✓'), const Key('askodoxTestGuidePass'), AskodoxLook.good, () {
            askodoxTestLog('tap', detail: {'test_guide': 'pass', 'test': run.test?.no});
            setState(() => _saved = null);
            controller.verdict('pass');
          })),
          const SizedBox(width: 8),
          Expanded(
              child: _big(askodoxWords(te, 'ఫెయిల్ ✗', 'Fail ✗'), const Key('askodoxTestGuideFail'), AskodoxLook.warnStrong, () {
            askodoxTestLog('tap', detail: {'test_guide': 'fail', 'test': run.test?.no});
            if (run.notes.isEmpty) {
              // A Fail without a word about it helps nobody: ask what went wrong first, then Fail again.
              setState(() {
                _noting = true;
                _saved = null;
              });
              _entry.markNeedsBuild();
              unawaited(ref.read(askodoxGuideSpeakerProvider)(
                  askodoxWords(te, 'ఏం తప్పు జరిగిందో మైక్ నొక్కి చెప్పండి.', 'Tap the mic and say what went wrong.'), te ? 'te' : 'en'));
              return;
            }
            setState(() => _saved = null);
            controller.verdict('fail');
          })),
          _small(askodoxWords(te, 'వెనక్కి', 'Back'), const Key('askodoxTestGuideBack'), controller.back),
        ]),
    };
  }

  Widget _notePanel(AskodoxTestRun run) {
    final te = _te;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(askodoxWords(te, 'ఏం జరిగిందో మైక్ నొక్కి చెప్పండి (లేదా టైప్ చేయండి).', 'Tap the mic and say what happened (or type it).'),
          style: TextStyle(fontSize: 13.5, color: AskodoxLook.muted)),
      Row(children: [
        AskodoxQuestionMic(
            key: const Key('askodoxTestGuideMic'),
            onText: _saveNote,
            lang: te ? 'te' : 'en',
            followCentre: false,
            always: true),
        Expanded(
          child: _typing
              ? TextField(
                  key: const Key('askodoxTestGuideTyped'),
                  controller: _typed,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 3,
                  onSubmitted: _saveNote,
                  decoration: InputDecoration(isDense: true, hintText: askodoxWords(te, 'ఏం జరిగింది?', 'What happened?')),
                )
              : _small(askodoxWords(te, 'టైప్ చేస్తా', 'Type it'), const Key('askodoxTestGuideTypeIt'), () {
                  setState(() => _typing = true);
                  _entry.markNeedsBuild();
                }),
        ),
        if (_typing) _small(askodoxWords(te, 'సేవ్', 'Save'), const Key('askodoxTestGuideNoteSave'), () => _saveNote(_typed.text)),
        _small(askodoxWords(te, 'రద్దు', 'Cancel'), const Key('askodoxTestGuideNoteCancel'), () {
          setState(() {
            _noting = false;
            _typing = false;
          });
          _entry.markNeedsBuild();
        }),
      ]),
    ]);
  }

  Widget _big(String label, Key key, Color colour, VoidCallback onTap) => SizedBox(
        height: 52,
        child: FilledButton(
          key: key,
          style: FilledButton.styleFrom(
              backgroundColor: colour,
              foregroundColor: AskodoxLook.sheet,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
          onPressed: () {
            onTap();
            _entry.markNeedsBuild();
          },
          child: FittedBox(child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        ),
      );

  Widget _small(String label, Key key, VoidCallback onTap) => TextButton(
        key: key,
        style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: AskodoxLook.accentText),
        onPressed: () {
          onTap();
          _entry.markNeedsBuild();
        },
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.target);
  final Rect target;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(target.inflate(6), const Radius.circular(14)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = AskodoxLook.accent);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.target != target;
}
