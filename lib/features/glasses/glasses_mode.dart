import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Glasses Mode (owner 2026-12-03, after testing ₹2,500 xk one Pro camera glasses): the play / pause key of ANY
/// Bluetooth glasses, earbuds or neckband becomes the ASKODOX listen button -- no glasses SDK needed. The phone side
/// is `AskodoxGlassesButton.kt` (a media session held only while the mode is ON and ASKODOX is on screen).
///
/// One press: listen. Press while listening: "I'm done", answer now. Press while ASKODOX speaks: stop and listen.
/// Press while it is thinking: nothing. The answer is spoken in the glasses (the phone's normal audio).
const askodoxGlassesPrefsKey = 'askodox.glasses.on.v1';
const askodoxGlassesChannel = MethodChannel('com.askodox.app/glasses');

/// What one press does, from what the chat is doing right now.
enum AskodoxGlassesPress { listen, finish, interrupt, wait }

AskodoxGlassesPress askodoxGlassesPressAction({
  required bool recording,
  required bool speaking,
  required bool busy,
}) {
  if (recording) return AskodoxGlassesPress.finish;
  if (speaking) return AskodoxGlassesPress.interrupt;
  if (busy) return AskodoxGlassesPress.wait;
  return AskodoxGlassesPress.listen;
}

class AskodoxGlassesState {
  const AskodoxGlassesState({
    this.on = false,
    this.presses = 0,
    this.testing = false,
    this.testPresses = 0,
    this.onPhone = true,
  });

  /// The person's own switch (default OFF: while ON, the play key no longer plays music in other apps when
  /// ASKODOX is on screen).
  final bool on;

  /// Presses meant for the chat (a counter, so two presses in a row both fire).
  final int presses;

  /// The Glasses Mode page is open: presses only show a tick there, the chat does nothing.
  final bool testing;
  final int testPresses;

  /// False = no Android phone side (web / tests / an older native build).
  final bool onPhone;

  AskodoxGlassesState copyWith({bool? on, int? presses, bool? testing, int? testPresses, bool? onPhone}) =>
      AskodoxGlassesState(
        on: on ?? this.on,
        presses: presses ?? this.presses,
        testing: testing ?? this.testing,
        testPresses: testPresses ?? this.testPresses,
        onPhone: onPhone ?? this.onPhone,
      );
}

class AskodoxGlassesMode extends StateNotifier<AskodoxGlassesState> {
  AskodoxGlassesMode({MethodChannel channel = askodoxGlassesChannel, bool listen = true})
      : _channel = channel,
        super(const AskodoxGlassesState()) {
    if (listen) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'press') pressed();
        return null;
      });
    }
    unawaited(_load());
  }

  final MethodChannel _channel;

  Future<void> _load() async {
    var on = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      on = prefs.getBool(askodoxGlassesPrefsKey) ?? false;
    } catch (_) {}
    if (!mounted) return;
    state = state.copyWith(on: on);
    if (on) await _tellPhone(true);
  }

  Future<void> set(bool on) async {
    state = state.copyWith(on: on);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(askodoxGlassesPrefsKey, on);
    } catch (_) {}
    await _tellPhone(on);
  }

  Future<void> _tellPhone(bool on) async {
    try {
      await _channel.invokeMethod<Object?>('setEnabled', {'on': on});
      if (mounted) state = state.copyWith(onPhone: true);
    } on MissingPluginException {
      if (mounted) state = state.copyWith(onPhone: false);
    } catch (_) {}
  }

  /// A press arrived from the glasses / earbuds.
  void pressed() {
    if (!mounted || !state.on) return;
    state = state.testing
        ? state.copyWith(testPresses: state.testPresses + 1)
        : state.copyWith(presses: state.presses + 1);
  }

  void testing(bool open) {
    if (!mounted) return;
    state = state.copyWith(testing: open, testPresses: open ? 0 : state.testPresses);
  }
}

final askodoxGlassesProvider =
    StateNotifierProvider<AskodoxGlassesMode, AskodoxGlassesState>((ref) => AskodoxGlassesMode());
