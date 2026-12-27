import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n/app_words.dart';
import 'askodox_font_loader.dart';
import 'askodox_look.dart';
import 'askodox_theme_choice.dart' show askodoxRedrawEveryPage;

/// Who sees the NEW LOOK (owner 2026-12-27, docs/designs/new-look): the server says who MAY have it (`new_look` in
/// `GET /api/me/tester`: the owner's number first), the person may go back to the old one in Theme. Both are kept on the
/// phone for the account (sign_out.dart), so the next start opens in the right look at once and with no net.
const askodoxNewLookMayKey = 'askodox.newlook.may.v1';
const askodoxNewLookOldKey = 'askodox.newlook.old.v1';

/// This account may have the new look (the Theme page shows the choice only then).
final askodoxNewLookMay = ValueNotifier<bool>(false);
bool _wantsOld = false;

String askodoxNewLookName(bool fresh, {required bool te}) =>
    fresh ? askodoxWords(te, 'కొత్త రూపం', 'New look') : askodoxWords(te, 'పాత రూపం', 'Old look');

void _apply() {
  final on = askodoxNewLookMay.value && !_wantsOld;
  if (on) unawaited(AskodoxFontLoader.instance.ensure(AskodoxLook.freshFont));
  if (AskodoxLook.setFresh(on)) askodoxRedrawEveryPage();
}

/// Reads the kept answer once at start (never blocks the first screen).
Future<void> askodoxLoadNewLook() async {
  try {
    final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 4));
    askodoxNewLookMay.value = prefs.getBool(askodoxNewLookMayKey) ?? false;
    _wantsOld = prefs.getBool(askodoxNewLookOldKey) ?? false;
  } catch (_) {
    // Storage failed: the old look stays.
  }
  _apply();
}

/// The server's answer for this account.
Future<void> askodoxSetNewLookMay(bool may) async {
  if (askodoxNewLookMay.value != may) {
    askodoxNewLookMay.value = may;
    _apply();
  }
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxNewLookMayKey, may);
  } catch (_) {}
}

/// The person's own choice in Theme.
Future<void> askodoxChooseNewLook(bool fresh) async {
  _wantsOld = !fresh;
  _apply();
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxNewLookOldKey, !fresh);
  } catch (_) {}
}

/// Sign-out: the next account starts in the old look until the server says otherwise.
void askodoxResetNewLook() {
  askodoxNewLookMay.value = false;
  _wantsOld = false;
  _apply();
}
