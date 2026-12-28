import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// THE SCREEN OF A CAMERA PAGE (owner 2026-12-28: "the moment the camera is on the screen goes dark; I must have 2 to 5 minutes of
/// light to set it up, after that it may go dark"): full light until nobody touched the phone for five minutes, then dim (or left
/// to the phone's own switch-off); one touch anywhere = light again. The phone has one window, so there is one of these; several
/// may want it at once (camera eyes watching behind the live camera): each says so for itself and only takes back its own.
class AskodoxScreenRest {
  AskodoxScreenRest();
  static final AskodoxScreenRest instance = AskodoxScreenRest();
  static const after = Duration(minutes: 5);
  static const _device = MethodChannel('com.askodox.app/device');

  final Map<Object, (bool, bool?)> _plans = Map.identity();
  Timer? _timer;

  /// It rests now: dim, or gone dark.
  final ValueNotifier<bool> rests = ValueNotifier(false);
  bool get resting => rests.value;

  /// ... and the picture is really dark: a touch now only brings the light back.
  final ValueNotifier<bool> dark = ValueNotifier(false);

  /// The screen may never go off by itself: somebody here needs it on.
  bool get _keepOn => _plans.values.any((p) => p.$1);
  bool get _dim {
    final said = [for (final p in _plans.values) if (p.$2 case final d?) d];
    return said.isNotEmpty && said.every((d) => d);
  }

  /// [who] has a camera at work. [keepOn] = the screen may never go off by itself (no background service), [dim] = darkened
  /// while it rests (null = its page is not the one that is seen: the others decide); both count only after the five minutes.
  /// Called again while it runs = only the plan changes.
  Future<void> watch(Object who, {bool keepOn = true, bool? dim = true}) async {
    final first = _plans.isEmpty;
    _plans[who] = (keepOn, dim);
    if (first) {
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
    rests.value = false;
    _timer?.cancel();
    _timer = Timer(after, _rest);
    if (was) await _send(true, false);
  }

  void _rest() {
    rests.value = true;
    unawaited(_send(_keepOn, _dim));
  }

  /// [who] needs it no more; the others keep what they asked for.
  Future<void> stop(Object who) async {
    if (_plans.remove(who) == null) return;
    if (_plans.isNotEmpty) {
      if (resting) await _send(_keepOn, _dim);
      return;
    }
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touch);
    rests.value = false;
    _timer?.cancel();
    _timer = null;
    await _send(false, false);
  }

  Future<void> _send(bool keepOn, bool dim) async {
    dark.value = dim;
    try {
      await _device.invokeMethod<Object?>('keepScreenOn', {'on': keepOn});
      await _device.invokeMethod<Object?>('screenDim', {'on': dim});
    } catch (_) {}
  }
}
