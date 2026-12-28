import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// THE SCREEN OF A CAMERA PAGE (owner 2026-12-28: "the moment the camera is on the screen goes dark; I must have 2 to 5 minutes of
/// light to set it up, after that it may go dark"): full light until nobody touched the phone for five minutes, then dim (or left
/// to the phone's own switch-off); one touch anywhere = light again. The phone has one window, so there is one of these.
class AskodoxScreenRest {
  AskodoxScreenRest();
  static final AskodoxScreenRest instance = AskodoxScreenRest();
  static const after = Duration(minutes: 5);
  static const _device = MethodChannel('com.askodox.app/device');

  bool _on = false, _keepOn = true, _dim = true;
  Timer? _timer;

  /// It rests now: dim, or gone dark.
  bool resting = false;

  /// A camera works on this page. [keepOn] = the screen may never go off by itself (no background service), [dim] = darkened
  /// while it rests; both count only after the five minutes. Called again while it runs = only the plan changes.
  Future<void> watch({bool keepOn = true, bool dim = true}) async {
    _keepOn = keepOn;
    _dim = dim;
    if (!_on) {
      _on = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_touch);
      return _light();
    }
    if (resting) await _send(_keepOn, _dim);
  }

  void _touch(PointerEvent e) {
    if (e is PointerDownEvent) unawaited(_light());
  }

  Future<void> _light() async {
    final was = resting || _timer == null;
    resting = false;
    _timer?.cancel();
    _timer = Timer(after, _rest);
    if (was) await _send(true, false);
  }

  void _rest() {
    resting = true;
    unawaited(_send(_keepOn, _dim));
  }

  Future<void> stop() async {
    if (_on) GestureBinding.instance.pointerRouter.removeGlobalRoute(_touch);
    _on = resting = false;
    _timer?.cancel();
    _timer = null;
    await _send(false, false);
  }

  Future<void> _send(bool keepOn, bool dim) async {
    try {
      await _device.invokeMethod<Object?>('keepScreenOn', {'on': keepOn});
      await _device.invokeMethod<Object?>('screenDim', {'on': dim});
    } catch (_) {}
  }
}
