import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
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
  Offset? _pos;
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
    await showModalBottomSheet<void>(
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
      final pos = _pos ?? Offset(size.width - 64, size.height * 0.42);
      return Stack(children: [
        body,
        Positioned(
          left: pos.dx.clamp(0, size.width - 52),
          top: pos.dy.clamp(40, size.height - 120),
          child: GestureDetector(
            onPanUpdate: (d) => setState(() => _pos = (_pos ?? pos) + d.delta),
            child: Material(
              key: const ValueKey('askodoxClaudeTestButton'),
              color: AskodoxLook.accent,
              shape: const CircleBorder(),
              elevation: 6,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _busy ? null : _press,
                child: const SizedBox(
                  width: 52,
                  height: 52,
                  child: Center(child: Text('C', style: TextStyle(color: AskodoxLook.onAccent, fontSize: 22,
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
  bool _sending = false;
  String _note = '';

  bool get _te => widget.lang == 'te';

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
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
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (id == null) {
      setState(() {
        _sending = false;
        _note = _te ? 'పంపలేకపోయాం. నెట్ చూసి మళ్లీ నొక్కండి.' : 'Could not send. Check the net and try again.';
      });
      return;
    }
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(
        content: Text(_te
            ? (ok ? 'Claude కి పంపాం ✓  ఇప్పుడు chat లో "చూడు" అని చెప్పండి.' : 'మాటలు పంపాం, ఫోటో వెళ్లలేదు.')
            : (ok ? 'Sent to Claude ✓  Now say "check" in the chat.' : 'Words sent, the picture did not go.'))));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_te ? 'Claude కి చూపించు' : 'Show Claude',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(_te ? 'ఏం తప్పుగా ఉందో, ఎలా రావాలో చెప్పండి.' : 'Say what is wrong and how it should be.'),
        const SizedBox(height: 12),
        if (widget.picture != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(widget.picture!, height: 160, fit: BoxFit.contain),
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
                  hintText: _te ? 'ఉదా: బటన్ నొక్కితే ఏమీ రాలేదు' : 'e.g. I pressed the button, nothing came'),
            ),
          ),
          const SizedBox(width: 8),
          AskodoxQuestionMic(
            lang: widget.lang,
            always: true,
            autoStart: true,
            followCentre: false,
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
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('askodoxClaudeTestSend'),
          onPressed: _sending ? null : _send,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: Text(_sending ? (_te ? 'పంపుతున్నాం…' : 'Sending…') : (_te ? 'పంపు' : 'Send')),
        ),
      ]),
    );
  }
}
