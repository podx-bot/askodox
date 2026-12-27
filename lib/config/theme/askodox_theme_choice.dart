import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// Light / dark / same as the phone (owner 2026-12-19: "dark theme for whoever wants dark, white theme for whoever
/// wants white"). Kept on the phone. Default = light, the look everyone already knows: a page that still writes its
/// own light colours would look wrong in the dark look, so nobody is moved into it without choosing it.
enum AskodoxThemeChoice { light, dark, phone }

const askodoxThemeChoiceKey = 'askodox.theme.choice.v1';

/// The choice now; pages that show it listen to this.
final askodoxThemeChoice = ValueNotifier<AskodoxThemeChoice>(AskodoxThemeChoice.light);

/// Words for each choice (menu, profile, chat).
String askodoxThemeChoiceName(AskodoxThemeChoice c, {required bool te}) => switch (c) {
      AskodoxThemeChoice.light => askodoxWords(te, 'వైట్', 'Light'),
      AskodoxThemeChoice.dark => askodoxWords(te, 'డార్క్', 'Dark'),
      AskodoxThemeChoice.phone => askodoxWords(te, 'ఫోన్ లాగా', 'Same as phone'),
    };

/// A choice from its saved / spoken name ('light', 'dark', 'phone' / 'system'); null when it is none of them.
AskodoxThemeChoice? askodoxThemeChoiceFrom(String? value) => switch (value?.trim().toLowerCase()) {
      'light' || 'white' || 'day' => AskodoxThemeChoice.light,
      'dark' || 'black' || 'night' => AskodoxThemeChoice.dark,
      'phone' || 'system' || 'auto' || 'same_as_phone' => AskodoxThemeChoice.phone,
      _ => null,
    };

/// Whether the dark look shows for [choice] while the phone itself is [phone].
bool askodoxDarkFor(AskodoxThemeChoice choice, Brightness phone) =>
    choice == AskodoxThemeChoice.dark || (choice == AskodoxThemeChoice.phone && phone == Brightness.dark);

Brightness _phoneBrightness() {
  try {
    return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  } catch (_) {
    return Brightness.light;
  }
}

/// Turns the look to [dark] and redraws every page already on screen (pages read their colours when they draw, so
/// each one is drawn again once). Call only outside a build (a tap, a phone setting change, a load).
void askodoxApplyDark(bool dark) {
  if (AskodoxLook.setDark(dark)) askodoxRedrawEveryPage();
}

/// Draws every page on screen again (after a look change; never inside a build).
void askodoxRedrawEveryPage() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void mark(Element element) {
    element.markNeedsBuild();
    element.visitChildren(mark);
  }

  root.markNeedsBuild();
  root.visitChildren(mark);
}

void _applyNow() => askodoxApplyDark(askodoxDarkFor(askodoxThemeChoice.value, _phoneBrightness()));

class _PhoneBrightnessWatch with WidgetsBindingObserver {
  @override
  void didChangePlatformBrightness() {
    if (askodoxThemeChoice.value == AskodoxThemeChoice.phone) _applyNow();
  }
}

_PhoneBrightnessWatch? _watch;

/// Reads the saved choice once at start (never blocks the first screen) and follows the phone's own setting.
Future<void> askodoxLoadThemeChoice() async {
  if (_watch == null) {
    _watch = _PhoneBrightnessWatch();
    WidgetsBinding.instance.addObserver(_watch!);
  }
  try {
    final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 4));
    final saved = askodoxThemeChoiceFrom(prefs.getString(askodoxThemeChoiceKey));
    if (saved != null) askodoxThemeChoice.value = saved;
  } catch (_) {
    // Storage failed: the light look stays.
  }
  _applyNow();
}

/// The person picked a look (menu, profile, or the chat asked for it). Saved on the phone at once.
Future<void> askodoxSetThemeChoice(AskodoxThemeChoice choice) async {
  askodoxThemeChoice.value = choice;
  _applyNow();
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(askodoxThemeChoiceKey, choice.name);
  } catch (_) {
    // Not saved: the look still changed for now.
  }
}
