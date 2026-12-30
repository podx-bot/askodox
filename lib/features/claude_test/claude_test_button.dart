import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/navigation/top_route.dart';
import '../../core/ui/ui_switches.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/guide_watch.dart';
import '../guide/in_app_guide.dart';
import '../home/presentation/question_mic.dart';
import '../page_feedback/page_feedback.dart';
import '../staff/askodox_staff_access.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/own_copies.dart';
import '../../core/i18n/talk_lines.dart';

/// "Claude కి చూపించు" (owner 2026-12-09: "we test together; I press, you see, you fix and merge").
///
/// A small floating button for the owner + staff numbers only. One press:
/// 1. takes a picture of the ASKODOX screen itself (the app's own drawing -- never other apps, never the phone),
/// 2. opens a sheet that is already listening: the person says what is wrong / what it should do,
/// 3. sends words + the last pages + the last refused actions + the build as ONE page-feedback row of kind
///    `claude_test`, with the screen picture attached. Claude reads them with the staff reader and fixes.
///
/// Never shown on sign-in / OTP / payment / staff / camera pages, and never shown for ordinary users.
class AskodoxClaudeTestLayer extends ConsumerStatefulWidget {
  const AskodoxClaudeTestLayer({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<AskodoxClaudeTestLayer> createState() => _AskodoxClaudeTestLayerState();
}

/// Whether the button may show on this path (pure, tested).
bool askodoxClaudeTestShownOn(String path) =>
    path.isNotEmpty && !askodoxGuideIsPrivate(path) && !askodoxBrandHiddenOn(path);

/// The text that goes with the screen picture (pure, tested).
String askodoxClaudeTestReport({
  required String said,
  required String path,
  required List<String> pages,
  required List<String> errors,
  required String build,
}) {
  final out = StringBuffer(said.trim().isEmpty ? '(no words)' : said.trim());
  out.write('\n---\npage: $path');
  if (pages.isNotEmpty) out.write('\nbefore: ${pages.join(' > ')}');
  if (errors.isNotEmpty) out.write('\nerrors: ${errors.join(' | ')}');
  if (build.isNotEmpty) out.write('\nbuild: $build');
  return out.toString();
}

class _AskodoxClaudeTestLayerState extends ConsumerState<AskodoxClaudeTestLayer> {
  final _shot = GlobalKey();
  final _pages = <String>[];
  double? _top;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_moved);
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    final (_, path) = askodoxTopRoute(widget.router);
    if (path.isEmpty || (_pages.isNotEmpty && _pages.last == path)) return;
    _pages.add(path);
    if (_pages.length > 6) _pages.removeAt(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  Future<Uint8List?> _picture() async {
    final boundary = _shot.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    for (final ratio in const [1.0, 0.7, 0.5]) {
      try {
        final image = await boundary.toImage(pixelRatio: ratio);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data == null) return null;
        final bytes = data.buffer.asUint8List();
        if (bytes.length <= 690 * 1024) return bytes;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<void> _press() async {
    if (_busy) return;
    final navContext = widget.router.routerDelegate.navigatorKey.currentContext;
    if (navContext == null) return;
    setState(() => _busy = true);
    final picture = await _picture();
    final (pattern, path) = askodoxTopRoute(widget.router);
    if (!mounted || !navContext.mounted) return;
    final lang = Localizations.maybeLocaleOf(navContext)?.languageCode ?? 'en';
    final next = await showModalBottomSheet<String>(
      context: navContext,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => AskodoxClaudeTestSheet(
        picture: picture,
        pattern: pattern,
        path: path,
        pages: List.of(_pages.length > 1 ? _pages.sublist(0, _pages.length - 1) : const <String>[]),
        lang: lang,
      ),
    );
    if (mounted) setState(() => _busy = false);
    if (next != null) unawaited(widget.router.push(next));
  }

  @override
  Widget build(BuildContext context) {
    final body = RepaintBoundary(key: _shot, child: widget.child);
    if (!askodoxClaudeTestButtonOn) return body;
    final staff = ref.watch(askodoxIsStaffProvider).valueOrNull ?? false;
    final (_, path) = askodoxTopRoute(widget.router);
    if (!staff || !askodoxClaudeTestShownOn(path)) return body;
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      // Owner phone 2026-12-22: the round button lay on switches, stars and words. Now a thin tab in the page's empty
      // right margin; it slides up and down.
      final top = _top ?? size.height * 0.42;
      return Stack(children: [
        body,
        Positioned(
          right: 0,
          top: askodoxClaudeTestTop(top, size.height),
          child: GestureDetector(
            onVerticalDragUpdate: (d) => setState(() => _top = (_top ?? top) + d.delta.dy),
            child: Material(
              key: const ValueKey('askodoxClaudeTestButton'),
              color: AskodoxLook.accent,
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
              elevation: 2,
              child: InkWell(
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
                onTap: _busy ? null : _press,
                child: const SizedBox(
                  width: 18,
                  height: 60,
                  child: Center(child: Text('C', style: TextStyle(color: AskodoxLook.onAccent, fontSize: 14,
                      fontWeight: FontWeight.w800))),
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

/// Where the tab stands. The very first frame of an app start has no height yet: the lower end of the range was then
/// below the upper one, the clamp threw and the whole app was drawn as "could not be shown" for that frame, then built
/// again from nothing (server log `client.build_error ... 40.0`, 2026-12-29).
double askodoxClaudeTestTop(double wanted, double height) => wanted.clamp(40.0, math.max(40.0, height - 160)).toDouble();

/// The sheet: picture of the screen, already listening, words box, send.
class AskodoxClaudeTestSheet extends ConsumerStatefulWidget {
  const AskodoxClaudeTestSheet({super.key, required this.picture, required this.pattern, required this.path,
      required this.pages, required this.lang});
  final Uint8List? picture;
  final String pattern;
  final String path;
  final List<String> pages;
  final String lang;

  @override
  ConsumerState<AskodoxClaudeTestSheet> createState() => _AskodoxClaudeTestSheetState();
}

class _AskodoxClaudeTestSheetState extends ConsumerState<AskodoxClaudeTestSheet> {
  final _box = TextEditingController();
  final _photos = <(String, Uint8List)>[];
  bool _sending = false;
  String _note = '';
  String _mic = 'idle';

  bool get _te => widget.lang == 'te';

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  /// Owner 2026-12-10: phone screenshots sit in the gallery -- add them here so they reach Claude directly.
  Future<void> _addPhoto() async {
    if (_photos.length >= 3 || _sending) return;
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1080, maxHeight: 2400, imageQuality: 70);
    } catch (_) {
      file = null;
    }
    if (file == null || !mounted) return;
    final bytes = await askodoxReadPicked(file);
    if (!mounted) return;
    if (bytes.length > 690 * 1024) {
      setState(() => _note = askodoxWords(_te, 'ఫోటో చాలా పెద్దది. వేరేది ఎంచుకోండి.', 'That photo is too big. Pick another.'));
      return;
    }
    setState(() {
      _note = '';
      _photos.add((file!.name.isEmpty ? 'photo.jpg' : file.name, bytes));
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _note = '';
    });
    String build = '';
    try {
      build = (await PackageInfo.fromPlatform()).buildNumber;
    } catch (_) {}
    final text = askodoxClaudeTestReport(
      said: _box.text,
      path: widget.path,
      pages: widget.pages,
      errors: List.of(AskodoxGuideNudges.instance.recentErrors),
      build: build,
    );
    final api = ref.read(askodoxPageFeedbackApiProvider);
    final page = widget.pattern.isEmpty ? '/' : widget.pattern;
    final id = await api.send(page, text: text, lang: widget.lang, kind: 'claude_test');
    var ok = id != null;
    final picture = widget.picture;
    if (id != null && picture != null) {
      ok = await api.media(id, picture, 'screen.png');
    }
    if (id != null) {
      for (final (name, bytes) in _photos) {
        ok = await api.media(id, bytes, name) && ok;
      }
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (id == null) {
      setState(() {
        _sending = false;
        _note = askodoxWords(_te, 'పంపలేకపోయాం. నెట్ చూసి మళ్లీ నొక్కండి.', 'Could not send. Check the internet and try again.');
      });
      return;
    }
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(
        content: Text(_te
            ? (ok ? 'Claude కి పంపాం ✓  ఇప్పుడు చాట్‌లో "చూడు" అని చెప్పండి.' : askodoxTalk('మాటలు పంపాం, ఫోటో వెళ్లలేదు.'))
            : (ok ? 'Sent to Claude ✓  Now say "check" in the chat.' : 'Words sent, the picture did not go.'))));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      // the demos grow with every round: they scroll, "Send" never leaves the screen
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: _above(context)),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('askodoxClaudeTestSend'),
          onPressed: _sending ? null : _send,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: Text(_sending ? (askodoxWords(_te, 'పంపుతున్నాం…', 'Sending…')) : (askodoxWords(_te, 'పంపు', 'Send'))),
        ),
      ]),
    );
  }

  List<Widget> _above(BuildContext context) => [
        Text(askodoxWords(_te, 'Claude కి చూపించు', 'Show Claude'),
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(askodoxWords(_te, 'ఏం తప్పుగా ఉందో, ఎలా రావాలో చెప్పండి.', 'Say what is wrong and how it should be.')),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestCamera'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/my-shop/live-camera'),
          child: Text(askodoxWords(_te, 'కెమెరా డెమో: మీ ఫోన్‌తో', 'Camera demo: with your phone')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestShop'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/shopkeeper-talk'),
          child: Text(askodoxWords(_te, 'డెమో షాప్: Claude సెల్లర్, మీరు బయ్యర్', 'Demo shop: Claude sells, you buy')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestOpen'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/shopkeeper-talk?mode=open'),
          child: Text(askodoxWords(_te, 'నిజంగా షాపు తెరవండి: మాటలతో', 'Open a real shop: by talking')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestJoin'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/shopkeeper-talk?mode=join'),
          child: Text(askodoxWords(_te, 'రిజిస్ట్రేషన్ డెమో: మీ బిజినెస్ చేర్చండి', 'Registration demo: join with your business')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestCare'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/shopkeeper-talk?mode=care'),
          child: Text(askodoxWords(_te, 'హాస్పిటల్ డెమో: పేషెంట్‌కి తగ్గేదాకా', 'Hospital demo: one patient until well')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const ValueKey('askodoxClaudeTestDemand'),
          onPressed: _sending ? null : () => Navigator.of(context).pop('/shopkeeper-talk?mode=demand'),
          child: Text(askodoxWords(_te, 'రైడ్, డెలివరీ, రిపేర్ డెమో', 'Ride, delivery and repair demo')),
        ),
        const SizedBox(height: 8),
        Container(
          key: const ValueKey('askodoxClaudeTestMicState'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _mic == 'recording' ? AskodoxLook.camRec : AskodoxLook.raised,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            switch (_mic) {
              'recording' => askodoxWords(_te, '🔴 వింటున్నాం… మాట్లాడాక పక్కన ఎరుపు ■ నొక్కండి', '🔴 Listening… tap the red ■ when done'),
              'reading' => askodoxWords(_te, 'మీ మాటలు రాస్తున్నాం…', 'Writing down your words…'),
              _ => askodoxWords(_te, '🎤 మైక్ నొక్కి మాట్లాడండి, లేదా టైప్ చేయండి', '🎤 Tap the mic and speak, or type'),
            },
            style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          if (widget.picture != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(widget.picture!, height: 120, fit: BoxFit.contain),
            )
          else
            Expanded(
              child: Text(askodoxWords(_te, 'స్క్రీన్ ఫోటో రాలేదు — గ్యాలరీ నుంచి జోడించండి.', 'No screen picture -- add one from the gallery.'),
                  style: TextStyle(color: AskodoxLook.warnText)),
            ),
          for (final (_, bytes) in _photos) ...[
            const SizedBox(width: 6),
            ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(bytes, height: 120, width: 54, fit: BoxFit.cover)),
          ],
        ]),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('askodoxClaudeTestGallery'),
          onPressed: _photos.length >= 3 || _sending ? null : _addPhoto,
          icon: const Icon(Icons.photo_library_rounded),
          label: Text(_te ? 'గ్యాలరీ స్క్రీన్‌షాట్ జోడించు (${_photos.length}/3)' : askodoxFill('Add a gallery screenshot ({0}/3)', [_photos.length])),
        ),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              key: const ValueKey('askodoxClaudeTestWords'),
              controller: _box,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                  hintText: askodoxWords(_te, 'ఉదా: బటన్ నొక్కితే ఏమీ రాలేదు', 'e.g. I pressed the button, nothing came')),
            ),
          ),
          const SizedBox(width: 8),
          AskodoxQuestionMic(
            lang: widget.lang,
            always: true,
            autoStart: true,
            followCentre: false,
            onPhase: (phase) {
              if (mounted) setState(() => _mic = phase);
            },
            onText: (words) {
              final now = _box.text.trim();
              _box.text = now.isEmpty ? words : '$now $words';
            },
          ),
        ]),
        if (_note.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(_note, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ];
}
