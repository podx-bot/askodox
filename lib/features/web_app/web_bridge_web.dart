import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

// Browser pieces through dart:js_interop only (no new package, so the Android app and its Shorebird patches are
// untouched; the package's language version has no extension types, so plain property / method calls). Everything
// fails soft: an old Safari without the Wake Lock API just reports false.

JSObject? _obj(JSObject from, String name) {
  final v = from.getProperty<JSAny?>(name.toJS);
  return v.isDefinedAndNotNull ? v as JSObject : null;
}

JSObject get _navigator => _obj(globalContext, 'navigator')!;

bool askodoxWebIsIos() {
  try {
    final ua = (_navigator.getProperty<JSString>('userAgent'.toJS)).toDart;
    if (RegExp('iPhone|iPad|iPod').hasMatch(ua)) return true;
    // iPadOS asks for desktop pages and says "Macintosh"; only touch screens give it away.
    final touch = (_navigator.getProperty<JSNumber?>('maxTouchPoints'.toJS))?.toDartDouble ?? 0;
    return ua.contains('Macintosh') && touch > 1;
  } catch (_) {
    return false;
  }
}

bool askodoxWebIsStandalone() {
  try {
    // iOS Safari only: true when opened from the Home Screen icon.
    final standalone = _navigator.getProperty<JSAny?>('standalone'.toJS);
    if (standalone.isDefinedAndNotNull && (standalone as JSBoolean).toDart) return true;
    final query = globalContext.callMethod<JSObject?>('matchMedia'.toJS, '(display-mode: standalone)'.toJS);
    return query != null && (query.getProperty<JSBoolean>('matches'.toJS)).toDart;
  } catch (_) {
    return false;
  }
}

JSObject? _lock;

bool askodoxWebCanKeepScreenOn() {
  try {
    return _obj(_navigator, 'wakeLock') != null;
  } catch (_) {
    return false;
  }
}

/// Asks the browser to keep the screen on. The browser lets go by itself when the page is hidden, so the page asks
/// again each time it comes back (the payment voice page does that on resume).
Future<bool> askodoxWebKeepScreenOn() async {
  try {
    final current = _lock;
    if (current != null && !(current.getProperty<JSBoolean>('released'.toJS)).toDart) return true;
    final wakeLock = _obj(_navigator, 'wakeLock');
    if (wakeLock == null) return false;
    _lock = await wakeLock.callMethod<JSPromise<JSObject>>('request'.toJS, 'screen'.toJS).toDart;
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> askodoxWebLetScreenSleep() async {
  final current = _lock;
  _lock = null;
  if (current == null) return;
  try {
    await current.callMethod<JSPromise<JSAny?>>('release'.toJS).toDart;
  } catch (_) {}
}

// One audio element for every sound: iOS lets a page play sound only after a tap, and remembers that per element.
JSObject? _player;

JSObject _audio() => _player ??= (globalContext.getProperty<JSFunction>('Audio'.toJS)).callAsConstructor<JSObject>();

// 0.001 s of silence (WAV), played inside the person's "Voice on" tap.
const _silence = 'data:audio/wav;base64,UklGRiwAAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQgAAACAgICAgICAgA==';

Future<void> _play(JSObject player) => player.callMethod<JSPromise<JSAny?>>('play'.toJS).toDart;

/// Must run inside a tap. True when the browser now lets ASKODOX play sound.
Future<bool> askodoxWebUnlockSound() async {
  try {
    final player = _audio();
    player.setProperty('src'.toJS, _silence.toJS);
    await _play(player);
    return true;
  } catch (_) {
    return false;
  }
}

/// Plays one clip on the unlocked element and waits until it ends (or 30 s). False when the browser refused.
Future<bool> askodoxWebPlay(Uint8List audio, {String mime = 'audio/mpeg'}) async {
  String? url;
  JSObject? player;
  try {
    player = _audio();
    final options = JSObject()..setProperty('type'.toJS, mime.toJS);
    final blob = (globalContext.getProperty<JSFunction>('Blob'.toJS))
        .callAsConstructor<JSObject>(<JSAny>[audio.toJS].toJS, options);
    final urlClass = _obj(globalContext, 'URL')!;
    url = (urlClass.callMethod<JSString>('createObjectURL'.toJS, blob)).toDart;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    player.setProperty('onended'.toJS, finish.toJS);
    player.setProperty('onerror'.toJS, finish.toJS);
    player.setProperty('src'.toJS, url.toJS);
    await _play(player);
    await done.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    return true;
  } catch (_) {
    return false;
  } finally {
    try {
      player?.setProperty('onended'.toJS, null);
      player?.setProperty('onerror'.toJS, null);
      if (url != null) _obj(globalContext, 'URL')?.callMethod<JSAny?>('revokeObjectURL'.toJS, url.toJS);
    } catch (_) {}
  }
}

String askodoxWebNotificationPermission() {
  try {
    final n = _obj(globalContext, 'Notification');
    return n == null ? 'unsupported' : (n.getProperty<JSString>('permission'.toJS)).toDart;
  } catch (_) {
    return 'unsupported';
  }
}
