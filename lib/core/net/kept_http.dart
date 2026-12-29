import 'dart:async';
import 'dart:io' show File, HttpClient;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// ONE kept connection to the server for the whole app (audit 2026-12-28, DT-14): every chat message and every voice turn
/// used to make its own `http.Client()`, so each question first paid name lookup + connection + TLS again (about half a
/// second or more on a phone line). Use [askodoxKeptHttp] wherever a service talks to the ASKODOX server:
/// `final client = _client ?? askodoxKeptHttp;`. Its `close()` does nothing, so nobody can close it for the others.
final http.Client askodoxKeptHttp = _KeptClient();

/// The connections behind [askodoxKeptHttp].
class AskodoxKeptHttp {
  AskodoxKeptHttp._();

  /// A connection nobody used for this long is not picked up again (another net, the phone slept, the server let it go).
  static const idle = Duration(seconds: 15);

  /// Makes the pool (tests pass a fake).
  static http.Client Function() newPool = _newPool;
  static http.Client _newPool() => kIsWeb
      ? http.Client()
      : IOClient(HttpClient()
        ..idleTimeout = idle
        ..connectionTimeout = const Duration(seconds: 10));

  static http.Client? _pool;
  static DateTime? _used;

  static http.Client get pool {
    final used = _used;
    // Timers stand still while the phone sleeps: a pool left from before that is judged by the clock.
    if (used != null && DateTime.now().difference(used) > idle) _pool = null;
    _used = DateTime.now();
    return _pool ??= newPool();
  }

  /// This pool's connection broke or hung: the next question gets a new one. It is not closed: another answer may still be
  /// coming on it, and its idle connections end by themselves.
  static void drop([http.Client? broken]) {
    if (broken == null || identical(_pool, broken)) _pool = null;
  }

  static void touched() => _used = DateTime.now();

  static DateTime? _warmed;

  /// On in the real app only (main.dart).
  static bool warms = false;

  /// The person is about to ask (the mic opened, a letter was typed): the connection is made now, while they speak or
  /// write. Nothing happens when one was used a moment ago. Never throws, never waited for.
  static void warm(Uri base) {
    if (!warms || !base.hasScheme) return;
    final now = DateTime.now();
    bool fresh(DateTime? at) => at != null && now.difference(at) < const Duration(seconds: 10);
    if (fresh(_warmed) || (_pool != null && fresh(_used))) return;
    _warmed = now;
    unawaited(askodoxKeptHttp
        .get(base.resolve('/health'))
        .timeout(const Duration(seconds: 8))
        .then((_) {}, onError: (Object _) {}));
  }

  /// Nothing kept (tests).
  static void reset() {
    _pool = null;
    _used = null;
    _warmed = null;
  }
}

class _KeptClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pool = AskodoxKeptHttp.pool;
    try {
      final answer = await pool.send(request);
      AskodoxKeptHttp.touched();
      return answer;
    } catch (_) {
      AskodoxKeptHttp.drop(pool);
      rethrow;
    }
  }

  /// Shared by everybody: nobody closes it.
  @override
  void close() {}
}

/// How long a request with [bytes] of body may take: [own] for an ordinary one; one that carries a photo, a sound or a
/// file gets at least a minute, plus a second for every 50 KB (audit 2026-12-28: a photo on a slow line was given up
/// after 15-20 s, after its data was spent, and the server often had it all the same).
Duration askodoxSendTime(Duration own, int bytes) {
  if (bytes < 50 * 1024) return own;
  final least = own < const Duration(minutes: 1) ? const Duration(minutes: 1) : own;
  return least + Duration(seconds: bytes ~/ (50 * 1024));
}

/// The whole answer, with a limit on SILENCE: [quiet] without one new byte = [TimeoutException] and the connection is let
/// go; a slow answer that keeps coming is never cut (audit 2026-12-28: a net that stopped in the middle of an answer left
/// the page loading for ever).
Future<http.Response> askodoxWholeAnswer(http.StreamedResponse answer, Duration quiet) {
  final done = Completer<http.Response>();
  final bytes = BytesBuilder(copy: false);
  late final StreamSubscription<List<int>> coming;
  Timer? silence;
  void wait() {
    silence?.cancel();
    silence = Timer(quiet, () {
      done.completeError(TimeoutException('The answer stopped in the middle', quiet));
      unawaited(coming.cancel());
    });
  }

  wait();
  coming = answer.stream.listen(
    (part) {
      bytes.add(part);
      wait();
    },
    onError: (Object error, StackTrace at) {
      silence?.cancel();
      done.completeError(error, at);
    },
    onDone: () {
      silence?.cancel();
      done.complete(http.Response.bytes(bytes.takeBytes(), answer.statusCode,
          request: answer.request, headers: answer.headers, reasonPhrase: answer.reasonPhrase));
    },
    cancelOnError: true,
  );
  return done.future;
}

/// [client] sends [request]; no first byte within [limit] = [TimeoutException]. An answer that comes later than that is let
/// go at once, so it does not hold a connection nobody reads.
Future<http.StreamedResponse> askodoxSend(http.Client client, http.BaseRequest request, Duration limit) {
  final sent = client.send(request);
  return sent.timeout(limit, onTimeout: () {
    AskodoxKeptHttp.drop(); // it may be the connection that hangs
    unawaited(sent.then((a) => a.stream.listen(null, onError: (Object _) {}).cancel(), onError: (Object _) {}));
    throw TimeoutException('No answer in time', limit);
  });
}

/// A file of the server (a reel, a shop video) straight onto the phone's disk [to], never the whole of it in memory: [quiet]
/// without one new byte = [TimeoutException]; anything but the file itself (gone, refused) = [http.ClientException], so an
/// error page is never handed on as a video.
Future<void> askodoxFetchTo(File to, Uri from, {Duration quiet = const Duration(seconds: 30)}) async {
  final answer = await askodoxSend(askodoxKeptHttp, http.Request('GET', from), quiet);
  if (answer.statusCode != 200) {
    unawaited(answer.stream.listen(null, onError: (Object _) {}).cancel());
    throw http.ClientException('No file (${answer.statusCode})', from);
  }
  await answer.stream.timeout(quiet).pipe(to.openWrite()); // the file is closed also when it breaks off
}
