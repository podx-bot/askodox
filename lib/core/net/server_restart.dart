import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// Speed fix 2 of 9 (owner 2026-12-10 "మొత్తం 9 వరుసగా", design `docs/designs/server-restart-wait/`): while Railway
/// swaps to a new server version (~15-30 s, the volume makes it unavoidable) its EDGE answers 502 itself. The app then
/// waits for the server to come back and sends a repeat-safe request again, instead of showing "failed".

/// True when [status] + [body] is Railway's edge saying the app is not answering (never our own FastAPI error, which
/// always carries `detail`). Positive match only: Railway's "Application failed to respond" words, or its own JSON
/// `{"status": "error", "code": <status>, "message": ...}`. A proxy / captive portal page is NOT a restart.
bool askodoxEdgeDown(int status, String body) {
  if (status != 502 && status != 503 && status != 504) return false;
  final text = body.trim();
  if (text.isEmpty) return false;
  if (text.toLowerCase().contains('application failed to respond')) return true;
  try {
    final decoded = jsonDecode(text);
    return decoded is Map &&
        !decoded.containsKey('detail') &&
        decoded['status'] == 'error' &&
        '${decoded['code']}' == '$status' &&
        decoded['message'] is String;
  } catch (_) {
    return false;
  }
}

/// The one restart watcher: [waiting] drives the strip, [untilBack] is ONE shared `/health` poll that every waiting
/// request (and the chat) awaits, so 16 app-open GETs do not each hammer the server as it boots.
class AskodoxServerRestart {
  AskodoxServerRestart._();
  static final AskodoxServerRestart instance = AskodoxServerRestart._();

  /// How often the shared poll asks `/health` (tests make it short).
  static Duration pollEvery = const Duration(milliseconds: 2500);

  /// The strip never stays longer than this after the last edge-down answer (backstop; the poll clears it first).
  static Duration backstop = const Duration(seconds: 90);

  final ValueNotifier<bool> waiting = ValueNotifier(false);
  Timer? _clear;
  Completer<bool>? _poll;
  DateTime _pollEnds = DateTime.fromMillisecondsSinceEpoch(0);

  /// An edge-down answer was seen.
  void markDown() {
    waiting.value = true;
    _clear?.cancel();
    _clear = Timer(backstop, markUp);
  }

  /// The server answered again (any answer that is not edge-down).
  void markUp() {
    _clear?.cancel();
    _clear = null;
    if (waiting.value) waiting.value = false;
  }

  /// Waits until [healthy] says yes (true) or [max] passes (false). One poll at a time is shared by every caller; a
  /// caller that needs longer than the running poll extends it.
  Future<bool> untilBack(Future<bool> Function() healthy, {Duration max = const Duration(seconds: 45)}) {
    final until = DateTime.now().add(max);
    final running = _poll;
    if (running != null && !running.isCompleted) {
      if (until.isAfter(_pollEnds)) _pollEnds = until;
      return running.future;
    }
    final done = Completer<bool>();
    _poll = done;
    _pollEnds = until;
    unawaited(_run(done, healthy));
    return done.future;
  }

  Future<void> _run(Completer<bool> done, Future<bool> Function() healthy) async {
    while (!done.isCompleted) {
      await Future<void>.delayed(pollEvery);
      if (done.isCompleted) return;
      var ok = false;
      try {
        ok = await healthy();
      } catch (_) {
        ok = false;
      }
      if (done.isCompleted) return;
      if (ok) {
        markUp();
        done.complete(true);
        return;
      }
      if (!DateTime.now().isBefore(_pollEnds)) {
        done.complete(false);
        return;
      }
    }
  }

  /// Nothing waiting, no timers (tests).
  void reset() {
    _clear?.cancel();
    _clear = null;
    final poll = _poll;
    if (poll != null && !poll.isCompleted) poll.complete(false);
    _poll = null;
    waiting.value = false;
  }
}

/// Plain words for a request that could not be sent again during a restart (`askodoxErrorLanguage` picks).
String askodoxRestartWords(String language) => language == 'te'
    ? 'ASKODOX కొత్త వెర్షన్‌కి మారుతోంది. ఒక నిమిషంలో మళ్లీ ప్రయత్నించండి.'
    : 'ASKODOX is updating. Please try again in a minute.';

/// A small strip at the top of EVERY screen while the server restarts (taps go through it). The child stays the same
/// element, so no screen loses its state when the strip comes and goes.
class AskodoxRestartStrip extends StatelessWidget {
  const AskodoxRestartStrip({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          ValueListenableBuilder<bool>(
            valueListenable: AskodoxServerRestart.instance.waiting,
            builder: (context, on, _) {
              if (!on) return const SizedBox.shrink();
              final te = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
              return Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: SafeArea(
                    bottom: false,
                    child: Center(
                      child: Semantics(
                        liveRegion: true,
                        child: Material(
                          key: const Key('askodoxRestartStrip'),
                          color: AskodoxLook.warnBg,
                          elevation: 2,
                          borderRadius: BorderRadius.circular(18),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: AskodoxLook.warnText)),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  te
                                      ? 'ASKODOX కొత్త వెర్షన్‌కి మారుతోంది · ఒక్క క్షణం'
                                      : 'ASKODOX is switching to a new version · one moment',
                                  style: const TextStyle(
                                      fontSize: 12.5, fontWeight: FontWeight.w700, color: AskodoxLook.warnText),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      );
}
