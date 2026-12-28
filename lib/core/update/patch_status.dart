import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-10: "a patch came or not, I could not tell" -- a small strip on top of every page says it:
/// downloading -> ready (open the app again) -> the new patch number once after the restart.
/// Shorebird downloads patches by itself on launch (shorebird.yaml auto_update); this only READS and SHOWS.
enum AskodoxPatchStage { none, downloading, ready, installed }

@immutable
class AskodoxPatchView {
  const AskodoxPatchView(this.stage, {this.patch});
  final AskodoxPatchStage stage;
  final int? patch;
}

/// The Shorebird updater behind a small seam, so tests can drive every stage.
abstract class AskodoxPatchSource {
  bool get available;
  Future<int?> current();
  Future<int?> next();

  /// 'up_to_date' | 'outdated' | 'restart' | 'unavailable'
  Future<String> check();
  Future<void> download();
}

class AskodoxShorebirdPatchSource implements AskodoxPatchSource {
  AskodoxShorebirdPatchSource() : _u = ShorebirdUpdater();
  final ShorebirdUpdater _u;

  @override
  bool get available => _u.isAvailable;
  @override
  Future<int?> current() async => (await _u.readCurrentPatch())?.number;
  @override
  Future<int?> next() async => (await _u.readNextPatch())?.number;
  @override
  Future<String> check() async {
    switch (await _u.checkForUpdate()) {
      case UpdateStatus.upToDate:
        return 'up_to_date';
      case UpdateStatus.outdated:
        return 'outdated';
      case UpdateStatus.restartRequired:
        return 'restart';
      case UpdateStatus.unavailable:
        return 'unavailable';
    }
  }

  @override
  Future<void> download() => _u.update();
}

/// Where the watcher reads (tests replace it).
AskodoxPatchSource Function() askodoxPatchSource = AskodoxShorebirdPatchSource.new;

const askodoxPatchSeenKey = 'askodox.patch.seen.v1';

/// One watcher for the whole app; [start] is called only from main() (tests and builds without Shorebird stay silent).
class AskodoxPatchWatcher {
  AskodoxPatchWatcher._();
  static final instance = AskodoxPatchWatcher._();

  final view = ValueNotifier<AskodoxPatchView>(const AskodoxPatchView(AskodoxPatchStage.none));
  AskodoxPatchSource? _source;
  bool _busy = false;
  DateTime? _lastCheck;

  /// The patch this app runs now (null = no patch / not a Shorebird build).
  int? runningPatch;

  /// [runningPatch] has been read (null then means: the app as it came from the store).
  bool known = false;

  Future<void> start([AskodoxPatchSource? source]) async {
    try {
      _source = source ?? askodoxPatchSource();
      if (!_source!.available) return;
      runningPatch = await _source!.current();
      known = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        final seen = prefs.getInt(askodoxPatchSeenKey);
        final now = runningPatch ?? 0;
        if (now > 0 && (seen ?? 0) < now) {
          await prefs.setInt(askodoxPatchSeenKey, now);
          view.value = AskodoxPatchView(AskodoxPatchStage.installed, patch: now);
        }
      } catch (_) {} // settings that cannot be read never stop the search for a newer patch
      await checkNow();
    } catch (_) {
      // Never let the patch strip break the app.
    }
  }

  /// Ask the server again (app start, and when the app comes back to the front at most every 30 min).
  Future<void> checkNow({bool force = true}) async {
    final s = _source;
    if (s == null || !s.available || _busy) return;
    final at = DateTime.now();
    if (!force && _lastCheck != null && at.difference(_lastCheck!) < const Duration(minutes: 30)) return;
    _lastCheck = at;
    _busy = true;
    try {
      final status = await s.check();
      if (status == 'outdated') {
        view.value = const AskodoxPatchView(AskodoxPatchStage.downloading);
        try {
          await s.download();
        } catch (_) {
          // auto_update may already be downloading it; read what is on the phone below.
        }
        await _askRestart(await s.next());
      } else if (status == 'restart') {
        final next = await s.next();
        // The patch that runs was taken back (rolled back) on the server: the one before it, or the app as it came from the
        // store (no number), is ready. Until 2026-12-28 nobody was told, and a phone whose process stays alive kept the bad one.
        final back = runningPatch != null && (next ?? 0) < runningPatch!;
        await _askRestart(next, back: back);
      }
    } catch (_) {
      if (view.value.stage == AskodoxPatchStage.downloading) {
        view.value = const AskodoxPatchView(AskodoxPatchStage.none);
      }
    } finally {
      _busy = false;
    }
  }

  /// Owner 2026-12-10: "however many times I close and open, it shows the same" -- the updater kept saying
  /// restart for patch 2. Ask only for a patch NEWER than the one running, and at most [maxAsks] app starts for one
  /// patch number; after that the strip stays quiet (the menu still shows the running patch).
  static const maxAsks = 2;
  static const askedKey = 'askodox.patch.asked.v1';

  Future<void> _askRestart(int? next, {bool back = false}) async {
    if (!back && (next == null || next <= (runningPatch ?? 0))) {
      if (view.value.stage == AskodoxPatchStage.downloading) view.value = const AskodoxPatchView(AskodoxPatchStage.none);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final mark = prefs.getString(askedKey) ?? '';
    final parts = mark.split(':');
    final which = back ? 'back$runningPatch' : '$next';
    final times = parts.length == 2 && parts[0] == which ? (int.tryParse(parts[1]) ?? 0) : 0;
    if (times >= maxAsks) {
      if (view.value.stage == AskodoxPatchStage.downloading) view.value = const AskodoxPatchView(AskodoxPatchStage.none);
      return;
    }
    if (view.value.stage == AskodoxPatchStage.ready && view.value.patch == (back ? null : next)) return;
    await prefs.setString(askedKey, '$which:${times + 1}');
    view.value = AskodoxPatchView(AskodoxPatchStage.ready, patch: back ? null : next);
  }

  void hide() => view.value = const AskodoxPatchView(AskodoxPatchStage.none);

  @visibleForTesting
  void resetForTest() {
    _source = null;
    _busy = false;
    _lastCheck = null;
    runningPatch = null;
    known = false;
    view.value = const AskodoxPatchView(AskodoxPatchStage.none);
  }
}

/// The words of the strip, Telugu screens in Telugu, others in English.
String askodoxPatchLine(AskodoxPatchView v, {required bool te}) {
  final n = v.patch == null ? '' : (te ? ' (ప్యాచ్ ${v.patch})' : askodoxFill(' (patch {0})', [v.patch]));
  switch (v.stage) {
    case AskodoxPatchStage.downloading:
      return askodoxWords(te, 'కొత్త మార్పులు డౌన్‌లోడ్ అవుతున్నాయి…', 'New changes are downloading…');
    case AskodoxPatchStage.ready:
      return te
          ? 'కొత్త మార్పులు వచ్చాయి$n. "ఇప్పుడే మార్చు" నొక్కి, ASKODOX మళ్ళీ తెరవండి.'
          : askodoxFill('New changes are ready{0}. Tap "Update now", then open ASKODOX again.', [n]);
    case AskodoxPatchStage.installed:
      return te ? 'కొత్త మార్పులు వచ్చేశాయి$n ✓' : askodoxFill('New changes are in{0} ✓', [n]);
    case AskodoxPatchStage.none:
      return '';
  }
}

/// A thin strip above every page while something is happening with a patch.
class AskodoxPatchBanner extends StatefulWidget {
  const AskodoxPatchBanner({required this.child, super.key});
  final Widget child;

  @override
  State<AskodoxPatchBanner> createState() => _AskodoxPatchBannerState();
}

class _AskodoxPatchBannerState extends State<AskodoxPatchBanner> with WidgetsBindingObserver {
  Timer? _hideInstalled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AskodoxPatchWatcher.instance.view.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AskodoxPatchWatcher.instance.view.removeListener(_changed);
    _hideInstalled?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(AskodoxPatchWatcher.instance.checkNow(force: false));
  }

  void _changed() {
    _hideInstalled?.cancel();
    if (AskodoxPatchWatcher.instance.view.value.stage == AskodoxPatchStage.installed) {
      _hideInstalled = Timer(const Duration(seconds: 10), AskodoxPatchWatcher.instance.hide);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final v = AskodoxPatchWatcher.instance.view.value;
    // The page always stands in the same place of the tree. When the strip came or went it used to move, everything under
    // it was made again, and a page waiting for the one opened over it never heard back: buttons stayed grey
    // (2026-12-27, "whenever a patch comes").
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (v.stage != AskodoxPatchStage.none) _strip(context, v),
      Expanded(key: const ValueKey('askodoxPatchPage'), child: widget.child),
    ]);
  }

  Widget _strip(BuildContext context, AskodoxPatchView v) {
    final te = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (v.stage) {
      AskodoxPatchStage.downloading => Icons.downloading,
      AskodoxPatchStage.ready => Icons.restart_alt,
      _ => Icons.check_circle,
    };
    return Material(
      key: const ValueKey('askodoxPatchBanner'),
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              if (v.stage == AskodoxPatchStage.downloading)
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              else
                Icon(icon, size: 20, color: scheme.onSecondaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  askodoxPatchLine(v, te: te),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onSecondaryContainer, fontSize: 13),
                ),
              ),
              // Owner 2026-12-10: closing from Recents did not load patch 2 -- the payment-voice listener keeps
              // ASKODOX's process alive, and a patch boots only in a NEW process. This ends the process once;
              // Android starts the listener again by itself, the next open runs the new patch.
              if (v.stage == AskodoxPatchStage.ready)
                TextButton(
                  key: const ValueKey('askodoxPatchRestartNow'),
                  onPressed: askodoxPatchRestartNow,
                  child: Text(askodoxWords(te, 'ఇప్పుడే మార్చు', 'Update now')),
                ),
              if (v.stage != AskodoxPatchStage.downloading)
                // The strip stands above every page's overlay, where a press-and-hold tooltip has nowhere to be drawn.
                MergeSemantics(
                  child: Semantics(
                    label: askodoxWords(te, 'మూసేయి', 'Close'),
                    child: TooltipVisibility(
                      visible: false,
                      child: IconButton(
                        key: const ValueKey('askodoxPatchBannerClose'),
                        tooltip: askodoxWords(te, 'మూసేయి', 'Close'),
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: AskodoxPatchWatcher.instance.hide,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ends ASKODOX's process so the downloaded patch boots on the next open (tests replace it).
VoidCallback askodoxPatchRestartNow = () => exit(0);
