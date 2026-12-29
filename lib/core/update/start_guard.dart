import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../api/api_client.dart' show askodoxErrorLanguage;
import '../i18n/app_words.dart';
import '../net/kept_http.dart';
import '../net/while_in_front.dart';
import 'patch_status.dart';

/// Did the app start well? (full audit 2026-12-28, STAY-07: a patch goes to every phone at once; one that throws or stands
/// still before its first page left people with a blank app, and nobody was told.)
///
/// Every start is counted in one small file BEFORE anything else runs, and the count goes back to zero once a page
/// stands and the app still moves some seconds later. After [tooMany] starts in a row that never got there, the next one
/// opens a plain page instead: it tells the server, looks for a newer patch and lets the person try again.
class AskodoxStartGuard {
  AskodoxStartGuard({Directory? folder, this.report, AskodoxPatchWatcher? patches, DateTime Function()? clock})
      : _folder = folder,
        _patches = patches ?? AskodoxPatchWatcher.instance,
        _clock = clock ?? DateTime.now;

  static const tooMany = 3;

  /// A page must stand and the app must move this long after the start.
  static const good = Duration(seconds: 8);

  /// A slow phone gets this long for its first page; after that the start is told to the server as failed.
  static const slowest = Duration(seconds: 40);

  /// Left again sooner than this: nobody can say how it would have gone.
  static const leftAtOnce = Duration(seconds: 4);

  final Directory? _folder;
  final AskodoxPatchWatcher _patches;
  final DateTime Function() _clock;

  /// Tells the server one line (no person, no data of a page).
  final Future<void> Function(String line)? report;

  int failed = 0;
  String _patch = '', _error = '', _lang = '';
  late DateTime _began;

  /// In front since: behind another app nothing is drawn, so that time says nothing about the start.
  late DateTime _since;
  Timer? _look;
  AppLifecycleListener? _life;
  bool _decided = false;

  /// Runs the app, or the plain page after [tooMany] failed starts.
  void run(VoidCallback app) {
    _began = _clock();
    _read();
    if (failed >= tooMany) {
      runApp(AskodoxStartAgainPage(guard: this, app: () => _go(app)));
      return;
    }
    _go(app);
  }

  void _go(VoidCallback app) {
    _began = _since = _clock();
    failed++;
    _error = '';
    _write();
    _listenForErrors();
    _look = Timer.periodic(const Duration(seconds: 2), (_) => look());
    _life = AppLifecycleListener(onPause: left, onResume: () => _since = _clock());
    try {
      app();
    } catch (error) {
      _note(error);
      rethrow;
    }
  }

  /// The first thing that broke says why, also when the app stands still or is killed right after.
  void _note(Object error) {
    if (_decided || _error.isNotEmpty) return;
    final line = '$error'.split('\n').first;
    _error = line.length > 200 ? line.substring(0, 200) : line;
    _write();
  }

  void _listenForErrors() {
    final drawing = FlutterError.onError;
    FlutterError.onError = (details) {
      _note(details.exception);
      (drawing ?? FlutterError.presentError)(details);
    };
    final other = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, at) {
      _note(error);
      return other?.call(error, at) ?? false;
    };
  }

  @visibleForTesting
  void look() {
    final time = _clock().difference(_since);
    if (_patch != _running) {
      _patch = _running;
      _write();
    }
    if (time < good || !AskodoxWhileInFront.appInFront) return;
    if (_pageStands()) {
      _end(startedWell: true);
    } else if (time >= slowest) {
      _end(startedWell: false);
      tell('no page after ${slowest.inSeconds} s');
    }
  }

  /// The person left the app: it heard that, so it does not stand still.
  @visibleForTesting
  void left() {
    if (_decided) return;
    if (_pageStands()) {
      _end(startedWell: true);
    } else if (_clock().difference(_began) < leftAtOnce) {
      failed--;
      _write();
      _end(startedWell: false);
    }
  }

  void _end({required bool startedWell}) {
    _decided = true;
    _look?.cancel();
    _life?.dispose();
    _life = null;
    if (!startedWell) return;
    failed = 0;
    _error = '';
    _lang = askodoxErrorLanguage;
    _write();
  }

  /// One line to the server: what, how often, which build and patch.
  void tell(String what) {
    final line = '$what, $failed in a row, patch ${_running.isEmpty ? '?' : _running}'
        '${_error.isEmpty ? '' : ': $_error'}';
    unawaited(Future.sync(() => report?.call(line)).then((_) {}, onError: (Object _) {}));
  }

  /// '' = not known (yet), '0' = the app as it came from the store.
  String get _running => _patches.known ? '${_patches.runningPatch ?? 0}' : '';

  /// The plain page speaks the language the app last had.
  bool get telugu => (_lang.isEmpty ? PlatformDispatcher.instance.locale.languageCode : _lang) == 'te';

  /// Another patch than the one that failed is in now: it gets its own chance.
  bool get anotherPatch => _patches.known && _patch.isNotEmpty && _patch != _running;

  /// The plain page knows which patch failed.
  void keepPatch() {
    if (_running.isEmpty) return;
    _patch = _running;
    _write();
  }

  /// The new patch starts from zero.
  void forget() {
    failed = 0;
    _patch = _error = '';
    _write();
  }

  /// Is there any page at all? (A page that could not be drawn leaves only the "could not be shown" box, or nothing.)
  static bool _pageStands() {
    var found = false;
    void walk(Element e) {
      if (found) return;
      if (e.widget is Scaffold) {
        found = true;
        return;
      }
      e.visitChildElements(walk);
    }

    WidgetsBinding.instance.rootElement?.visitChildElements(walk);
    return found;
  }

  // Written at once and without waiting: a start that stands still never gets to a second step. Android empties this
  // folder when the app is updated, which is right: a new build starts from zero.
  File get _file => File('${(_folder ?? Directory.systemTemp).path}/askodox_start.v1');

  void _read() {
    try {
      final kept = jsonDecode(_file.readAsStringSync()) as Map;
      failed = (kept['failed'] as num?)?.toInt() ?? 0;
      _patch = '${kept['patch'] ?? ''}';
      _error = '${kept['error'] ?? ''}';
      _lang = '${kept['lang'] ?? ''}';
    } catch (_) {
      failed = 0; // the first start, or no such folder (web)
    }
  }

  void _write() {
    try {
      _file.writeAsStringSync(jsonEncode({'failed': failed, 'patch': _patch, 'error': _error, 'lang': _lang}));
    } catch (_) {}
  }

  @visibleForTesting
  void dispose() {
    _look?.cancel();
    _life?.dispose();
    _life = null;
  }

  /// The report over the app's one connection; the server counts it and tells the owner when several phones say it.
  static Future<void> Function(String line)? reportTo(Uri? base) => base == null || !base.hasScheme
      ? null
      : (line) => askodoxKeptHttp
          .post(base.resolve('/api/diagnostics/client-error'),
              headers: const {'content-type': 'application/json'},
              body: jsonEncode({'screen': 'app-start', 'error': line}))
          .timeout(const Duration(seconds: 20));
}

/// The plain page after several failed starts. It uses nothing of the app (no session, no settings, no router), so it
/// opens whatever is broken there.
class AskodoxStartAgainPage extends StatefulWidget {
  const AskodoxStartAgainPage({super.key, required this.guard, required this.app});
  final AskodoxStartGuard guard;
  final VoidCallback app;

  @override
  State<AskodoxStartAgainPage> createState() => _AskodoxStartAgainPageState();
}

class _AskodoxStartAgainPageState extends State<AskodoxStartAgainPage> {
  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    final patches = widget.guard._patches;
    unawaited(patches.start());
    // Which patch runs is known within a moment; the search for a newer one goes on by itself.
    for (var i = 0; i < 20 && !patches.known; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted) return;
    if (widget.guard.anotherPatch) {
      widget.guard.forget();
      widget.app();
      return;
    }
    widget.guard
      ..keepPatch()
      ..tell('did not start');
  }

  void _update() {
    widget.guard.forget();
    askodoxPatchRestartNow();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.guard.telugu;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: askodoxLookTheme(),
      home: Scaffold(
        backgroundColor: AskodoxLook.page,
        body: SafeArea(
          // Scrolls: with large letters on a small phone the one button here would lie below the screen.
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ValueListenableBuilder<AskodoxPatchView>(
                valueListenable: widget.guard._patches.view,
                builder: (context, v, _) {
                  final ready = v.stage == AskodoxPatchStage.ready;
                  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(askodoxWords(te, 'ASKODOX సరిగ్గా తెరుచుకోలేదు', 'ASKODOX did not open properly'),
                        key: const Key('askodoxStartAgainTitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AskodoxLook.text, fontSize: 22, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    Text(
                        ready
                            ? askodoxWords(te, 'సరిచేసినది వచ్చింది. "ఇప్పుడే మార్చు" నొక్కి, ASKODOX మళ్ళీ తెరవండి.',
                                'The repair is here. Tap "Update now", then open ASKODOX again.')
                            : askodoxWords(te, 'మీ వివరాలు భద్రంగా ఉన్నాయి. సరిచేసినది వచ్చిందేమో చూస్తున్నాం.',
                                'Your details are safe. We are looking for the repair.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AskodoxLook.muted, fontSize: 16, height: 1.4)),
                    const SizedBox(height: 28),
                    if (ready)
                      FilledButton(
                        key: const Key('askodoxStartAgainUpdate'),
                        onPressed: _update,
                        child: Text(askodoxWords(te, 'ఇప్పుడే మార్చు', 'Update now')),
                      )
                    else
                      FilledButton(
                        key: const Key('askodoxStartAgainTry'),
                        onPressed: widget.app,
                        child: Text(askodoxWords(te, 'మళ్ళీ తెరువు', 'Open again')),
                      ),
                  ]);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
