import 'dart:async';

import 'package:flutter/services.dart';

import 'eyes_dual.dart' show askodoxEyesDualChannel;

// Camera eyes: the camera phone keeps watching with the screen dark or locked, can hide its picture, and lights the
// back camera's flash at night (owner 2026-12-11: "even when it goes dark or the phone locks, recording must go on
// ... the front picture need not show, it saves battery ... at night the flash light comes on and it records").
// Design: docs/designs/camera-phone-keep/design_draft.md (section 6 is binding).

/// The camera phone's own choices on THIS phone (kept with the lens shapes in askodoxEyesDualPrefs, never in the
/// synced AskodoxEyesPhone: the runner's copy would overwrite them).
class AskodoxEyesLocal {
  const AskodoxEyesLocal({this.preview = true, this.light = 'auto'});

  /// Show the small camera picture on the run card (off = less work for the phone, the screen may stay dark).
  final bool preview;

  /// The back camera's flash at night: 'auto' (ASKODOX lights it when it is really dark) or 'off'.
  final String light;

  static AskodoxEyesLocal from(Map<String, Object?> raw) => AskodoxEyesLocal(
        preview: raw['preview'] != false,
        light: raw['light'] == 'off' ? 'off' : 'auto',
      );

  Map<String, Object?> toJson() => {'preview': preview, 'light': light};

  AskodoxEyesLocal copyWith({bool? preview, String? light}) =>
      AskodoxEyesLocal(preview: preview ?? this.preview, light: light ?? this.light);
}

/// Which of this phone's two cameras the person chose: 'back', 'front' or 'both' (null: neither is set up).
String? askodoxEyesSideOf({required bool back, required bool front}) =>
    back && front ? 'both' : (back ? 'back' : (front ? 'front' : null));

/// What the run card does with the screen: with the keep service running the screen may go dark (still dimmed while
/// it shows); without it (old phone, Android refused) the screen must stay on, as before. Pure, so it is tested.
({bool keepScreenOn, bool dim, bool screenOffOk}) askodoxEyesKeepPlan(bool keepOn) =>
    (keepScreenOn: !keepOn, dim: true, screenOffOk: keepOn);

/// The keep service (AskodoxEyesKeepService.kt): start after the camera gives its first picture, renew while
/// watching, stop when watching stops. Old apps (no native part) read as "not running": the screen stays on.
class AskodoxEyesKeep {
  AskodoxEyesKeep({this.channel = askodoxEyesDualChannel, this.wait = const Duration(milliseconds: 1500)});
  final MethodChannel channel;
  final Duration wait;

  /// The service runs in front (Android shows its notification): the screen may go off.
  bool on = false;

  Future<String?> _call(bool start, bool te) async {
    try {
      return await channel.invokeMethod<String>('keep', {'on': start, 'te': te});
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> start(bool te) async {
    var r = await _call(true, te);
    if (r == 'started') {
      // Android starts the service a moment later; ask again: 'on' = it runs in front, 'started' again = it
      // stopped itself (Android refused the camera service), so the screen stays on
      await Future<void>.delayed(wait);
      r = await _call(true, te);
    }
    on = r == 'on';
    if (!on && r != null) await _call(false, te);
    return on;
  }

  /// Every few minutes while watching (the service stops itself after 30 quiet minutes).
  Future<void> renew(bool te) async {
    if (!on) return;
    final r = await _call(true, te);
    if (r != 'on') {
      on = false;
      if (r != null) await _call(false, te);
    }
  }

  Future<void> stop() async {
    on = false;
    await _call(false, false);
  }
}

/// The back camera's flash light at night. Fed every 10 s while the back camera is open (and its flash is known),
/// it says when to turn the light on or off. Pure (time comes in), so every rule is tested.
///
/// ON when all hold: light set to auto; heat 0; the picture's mean < [darkMean] for [darkFor]; the light sensor (if
/// any) under [darkLux]; the runner is not in the middle of an unloading / weighing; not in a "covered" hold; under
/// [maxPerDay] of light today; [gap] since the last change (a check or a camera closing does not count as one).
/// OFF: set to off; very hot (at once); 20 s after ON the picture is still black (covered: hold 30 min); the room
/// got brighter by [brighterLux] for 2 min; no sensor and the night window ended or 30 min passed outside it (a
/// check: the dark rule lights it again after 60 s); [maxPerDay] reached.
class AskodoxEyesTorch {
  AskodoxEyesTorch({
    this.darkMean = 30,
    this.darkFor = const Duration(seconds: 60),
    this.darkLux = 10,
    this.brighterLux = 20,
    this.gap = const Duration(minutes: 5),
    this.maxPerDay = const Duration(hours: 10),
  });

  final double darkMean, darkLux, brighterLux;
  final Duration darkFor, gap, maxPerDay;

  bool on = false;

  /// Why the light went off by itself, for the run card: '' / 'hot' / 'covered' / 'max'.
  String why = '';

  DateTime? _darkSince, _onAt, _lastChange, _brightSince, _coveredUntil, _lastFeed;
  double? _luxAtOn;
  bool _onInNight = false, _freeNext = false;
  String _day = '';
  Duration _today = Duration.zero;

  /// Light-on time today (for tests and the 10-hour cap).
  Duration get today => _today;

  static String _dayOf(DateTime t) => '${t.year}-${t.month}-${t.day}';

  bool _gapOk(DateTime now) {
    final last = _lastChange;
    return _freeNext || last == null || now.difference(last) >= gap;
  }

  bool _set(DateTime now, bool v, {bool free = false}) {
    on = v;
    _lastChange = now;
    _freeNext = free; // the next change may come at once (after a check / a covered stop it is the dark rule's turn)
    if (v) {
      _onAt = now;
      _brightSince = null;
      why = '';
    }
    return v;
  }

  /// The camera closed (turns, mode change, stop): the light went off with it. Not a "change" for the gap.
  void closed() {
    on = false;
    _darkSince = null;
    _freeNext = true;
  }

  /// One step. [mean] = the back picture's mean brightness (0..255; null = no picture now), [lux] = the light
  /// sensor (null = none / no reading), [heat] = askodoxEyesHeat, [busy] = the back camera is counting something,
  /// [inNight] = inside the shop's night window. Returns true / false to turn the light on / off, null for no change.
  bool? step({
    required DateTime now,
    required bool auto,
    required double? mean,
    required double? lux,
    required int heat,
    required bool busy,
    required bool inNight,
  }) {
    final day = _dayOf(now);
    if (day != _day) {
      _day = day;
      _today = Duration.zero;
    }
    final last = _lastFeed;
    _lastFeed = now;
    if (on && last != null) {
      final d = now.difference(last);
      if (d > Duration.zero && d < const Duration(minutes: 2)) _today += d;
    }

    if (on) {
      if (!auto) return _set(now, false);
      if (heat >= 2) {
        _set(now, false);
        why = 'hot';
        return false;
      }
      if (_today >= maxPerDay) {
        _set(now, false);
        why = 'max';
        return false;
      }
      final onAt = _onAt ?? now;
      if (mean != null && mean < 12 && now.difference(onAt) >= const Duration(seconds: 20)) {
        // even with the light on the picture is black: something covers the camera
        _set(now, false, free: true);
        why = 'covered';
        _coveredUntil = now.add(const Duration(minutes: 30));
        return false;
      }
      if (busy) return null;
      final at = _luxAtOn;
      if (lux != null && at != null) {
        if (lux >= at + brighterLux) {
          final since = _brightSince ??= now;
          if (now.difference(since) >= const Duration(minutes: 2) && _gapOk(now)) return _set(now, false);
        } else {
          _brightSince = null;
        }
        return null;
      }
      if (lux == null && !inNight) {
        // no light sensor: outside the night window look again every 30 min with the light off (and at once when
        // the night window just ended)
        if (_onInNight || now.difference(onAt) >= const Duration(minutes: 30)) {
          _darkSince = null;
          return _set(now, false, free: true);
        }
      }
      return null;
    }

    // off
    if (mean == null) return null;
    if (mean >= darkMean) {
      _darkSince = null;
      return null;
    }
    final since = _darkSince ??= now;
    if (!auto || heat > 0 || busy) return null;
    final covered = _coveredUntil;
    if (covered != null && now.isBefore(covered)) return null;
    if (_today >= maxPerDay) return null;
    if (lux != null && lux >= darkLux) return null;
    if (now.difference(since) < darkFor || !_gapOk(now)) return null;
    _luxAtOn = lux;
    _onInNight = inNight;
    return _set(now, true);
  }
}

/// Mean brightness of a small grey picture (0..255), null for none.
double? askodoxEyesMean(List<int>? grey) {
  if (grey == null || grey.isEmpty) return null;
  var sum = 0;
  for (final v in grey) {
    sum += v;
  }
  return sum / grey.length;
}

/// The battery-limit card's answer on this phone: 'yes' was tapped (asked Android), 'no' until [until], 'stop' =
/// never ask again on this phone.
class AskodoxEyesBatteryAsk {
  const AskodoxEyesBatteryAsk({this.answer = '', this.at});
  final String answer;
  final DateTime? at;

  static const prefs = 'askodox.eyes.batteryAsk.v1';

  static AskodoxEyesBatteryAsk from(Map<String, Object?> raw) =>
      AskodoxEyesBatteryAsk(answer: '${raw['answer'] ?? ''}', at: DateTime.tryParse('${raw['at'] ?? ''}'));

  Map<String, Object?> toJson() => {'answer': answer, if (at != null) 'at': at!.toIso8601String()};

  /// Show the card now? Only when Android still limits ASKODOX's battery ([unrestricted] false).
  bool show({required bool? unrestricted, required DateTime now}) {
    if (unrestricted != false) return false;
    if (answer == 'stop') return false;
    final t = at;
    if (answer == 'no' && t != null && now.difference(t) < const Duration(days: 7)) return false;
    return true;
  }
}
