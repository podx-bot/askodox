import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'eye_bar.dart' show askodoxEyeOnPrefsKey;
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-14 (design canvas RJMwMCayFXpPgzVdhMn31W, board "గైడ్ ఆన్ / ఆఫ్"): ONE switch for all of ASKODOX's
/// help -- the page explanation, the box-by-box guide, what to write in a box, the "something did not go through"
/// line. New people keep it ON; people who got used to the app turn it OFF and back ON whenever they need it.
/// OFF = ASKODOX speaks only when asked (the bottom bar still answers every question). The eye on the bottom bar IS
/// this switch: eye open = guide ON, eye closed = guide OFF (one switch, never two that disagree). The switch itself
/// is [askodoxEyeOnProvider]; this file keeps what each kind of help does, per page, and the new-account question.
const askodoxGuideHelpPrefsKey = 'askodox.guide.help.v1';

/// After this many finished jobs on one page, ASKODOX offers to stop the guide on that page.
const askodoxGuideOfferAfterUses = 3;

/// A page where the person said కాదు to that offer is offered again at this many jobs.
const askodoxGuideOfferAgainUses = 10;

/// Guide OFF, but the person was refused this many times on one page: one line "సహాయం కావాలా?".
const askodoxGuideStuckAfter = 2;

/// The kinds of help the master switch turns on (each can be turned off by itself on the help page).
enum AskodoxGuideKind {
  /// First visit of a page: "ఈ పేజీ గురించి చెప్పనా?".
  page,

  /// One box at a time, lit up, with what to write and examples; and what to write when the person stops on an
  /// empty box.
  boxes,

  /// "That did not go through" said at once, with what to fix.
  mistakes,
}

@immutable
class AskodoxGuideHelp {
  const AskodoxGuideHelp({
    this.loaded = false,
    this.page = true,
    this.boxes = true,
    this.mistakes = true,
    this.voice = true,
    this.asked = false,
    this.askLaterUntil = 0,
    this.offPages = const {},
    this.neverAsk = const {},
    this.uses = const {},
    this.offeredAt = const {},
  });

  /// Read from the phone (until then nothing is said by itself).
  final bool loaded;

  final bool page;
  final bool boxes;
  final bool mistakes;

  /// Owner 2026-12-16 (help modes): OFF = the help is shown, never spoken by itself. The speaker button still speaks.
  final bool voice;

  /// "ASKODOX మీకు కొత్తా?" was answered (yes = ON, no = OFF).
  final bool asked;

  /// సరిచెయ్యి on that question (help modes opened) = ask again after this time (milliseconds since epoch).
  final int askLaterUntil;

  /// Pages (route patterns) where the person turned the guide off.
  final Set<String> offPages;

  /// Pages never asked "ఈ పేజీలో సహాయం ఆఫ్ చేయనా?" again (older builds' "never" answer; help modes clears it).
  final Set<String> neverAsk;

  /// Finished jobs per page (the step kit's ✓).
  final Map<String, int> uses;

  /// The use count at which the stop offer was last made, per page.
  final Map<String, int> offeredAt;

  bool kindOn(AskodoxGuideKind kind) => switch (kind) {
        AskodoxGuideKind.page => page,
        AskodoxGuideKind.boxes => boxes,
        AskodoxGuideKind.mistakes => mistakes,
      };

  /// May ASKODOX give this kind of help on this page by itself? [on] = the one switch (the eye).
  bool allows(AskodoxGuideKind kind, String pattern, {required bool on}) =>
      loaded && on && kindOn(kind) && !offPages.contains(pattern);

  /// Is the new-account question due now?
  bool questionDue(DateTime now) => loaded && !asked && now.millisecondsSinceEpoch >= askLaterUntil;

  /// Offer "ఈ పేజీలో సహాయం ఆఫ్ చేయనా?" now? (3 finished jobs; after కాదు again at 10; never on a [neverAsk] page.)
  bool offerStopDue(String pattern, {required bool on}) {
    if (!loaded || !on || pattern.isEmpty || offPages.contains(pattern) || neverAsk.contains(pattern)) return false;
    final n = uses[pattern] ?? 0;
    final last = offeredAt[pattern] ?? 0;
    if (last == 0) return n >= askodoxGuideOfferAfterUses;
    return last < askodoxGuideOfferAgainUses && n >= askodoxGuideOfferAgainUses;
  }

  AskodoxGuideHelp copyWith({
    bool? loaded,
    bool? page,
    bool? boxes,
    bool? mistakes,
    bool? voice,
    bool? asked,
    int? askLaterUntil,
    Set<String>? offPages,
    Set<String>? neverAsk,
    Map<String, int>? uses,
    Map<String, int>? offeredAt,
  }) =>
      AskodoxGuideHelp(
        loaded: loaded ?? this.loaded,
        page: page ?? this.page,
        boxes: boxes ?? this.boxes,
        mistakes: mistakes ?? this.mistakes,
        voice: voice ?? this.voice,
        asked: asked ?? this.asked,
        askLaterUntil: askLaterUntil ?? this.askLaterUntil,
        offPages: offPages ?? this.offPages,
        neverAsk: neverAsk ?? this.neverAsk,
        uses: uses ?? this.uses,
        offeredAt: offeredAt ?? this.offeredAt,
      );

  Map<String, Object?> toJson() => {
        'page': page,
        'boxes': boxes,
        'mistakes': mistakes,
        'voice': voice,
        'asked': asked,
        'later': askLaterUntil,
        'off_pages': offPages.toList()..sort(),
        'never_ask': neverAsk.toList()..sort(),
        'uses': uses,
        'offered': offeredAt,
      };

  /// [eyeOn] = the eye's saved state: a person who already closed the eye was asked in effect (no question).
  factory AskodoxGuideHelp.fromJson(Map<String, Object?> json, {bool? eyeOn}) {
    Set<String> set(Object? v) => {if (v is List) for (final x in v) '$x'};
    Map<String, int> counts(Object? v) => {
          if (v is Map)
            for (final e in v.entries)
              if (e.value is num) '${e.key}': (e.value as num).toInt(),
        };
    final fresh = json.isEmpty;
    final eyeClosed = eyeOn == false;
    return AskodoxGuideHelp(
      loaded: true,
      page: json['page'] != false,
      boxes: json['boxes'] != false,
      mistakes: json['mistakes'] != false,
      voice: json['voice'] != false,
      asked: fresh ? eyeClosed : json['asked'] == true,
      askLaterUntil: json['later'] is num ? (json['later'] as num).toInt() : 0,
      offPages: set(json['off_pages']),
      neverAsk: set(json['never_ask']),
      uses: counts(json['uses']),
      offeredAt: counts(json['offered']),
    );
  }
}

/// Lets tests and the eye bar see every change at once; saved to the phone on every change.
class AskodoxGuideHelpNotifier extends StateNotifier<AskodoxGuideHelp> {
  AskodoxGuideHelpNotifier({bool autoload = true}) : super(const AskodoxGuideHelp()) {
    if (autoload) unawaited(load());
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(askodoxGuideHelpPrefsKey) ?? '';
      Map<String, Object?> json = const {};
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) json = decoded.cast<String, Object?>();
      }
      final eyeOn = prefs.getBool(askodoxEyeOnPrefsKey);
      if (mounted) state = AskodoxGuideHelp.fromJson(json, eyeOn: eyeOn);
    } catch (_) {
      if (mounted) state = state.copyWith(loaded: true);
    }
  }

  Future<void> _save(AskodoxGuideHelp next) async {
    state = next.copyWith(loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxGuideHelpPrefsKey, jsonEncode(state.toJson()));
    } catch (_) {}
  }

  Future<void> setKind(AskodoxGuideKind kind, bool on) => _save(switch (kind) {
        AskodoxGuideKind.page => state.copyWith(page: on),
        AskodoxGuideKind.boxes => state.copyWith(boxes: on),
        AskodoxGuideKind.mistakes => state.copyWith(mistakes: on),
      });

  Future<void> setVoice(bool on) => _save(state.copyWith(voice: on));

  /// The eye was closed and the person turned ONE mode on: that mode alone starts (the others read OFF on the page
  /// and must stay so). The caller opens the eye.
  Future<void> onlyKind(AskodoxGuideKind kind) => _save(state.copyWith(
      page: kind == AskodoxGuideKind.page,
      boxes: kind == AskodoxGuideKind.boxes,
      mistakes: kind == AskodoxGuideKind.mistakes,
      asked: true));

  /// "ASKODOX మీకు కొత్తా?" answered (the caller sets the eye: అవును = ON, కాదు = OFF).
  Future<void> answered() => _save(state.copyWith(asked: true));

  /// సరిచెయ్యి on the question (the person opens help modes to choose): ask again tomorrow if still unanswered.
  Future<void> askLater(DateTime now) =>
      _save(state.copyWith(askLaterUntil: now.add(const Duration(hours: 20)).millisecondsSinceEpoch));

  Future<void> setPageOff(String pattern, bool off) {
    final pages = {...state.offPages};
    off ? pages.add(pattern) : pages.remove(pattern);
    return _save(state.copyWith(offPages: pages));
  }

  Future<void> allPagesOn() => _save(state.copyWith(offPages: const {}, neverAsk: const {}));

  /// One finished job on [pattern]; returns the new count.
  Future<int> countUse(String pattern) async {
    if (pattern.isEmpty) return 0;
    final n = (state.uses[pattern] ?? 0) + 1;
    final uses = {...state.uses, pattern: n};
    // Keep the phone's list small: the 300 pages used most.
    if (uses.length > 300) {
      final keep = (uses.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(300);
      uses
        ..clear()
        ..addEntries(keep);
    }
    await _save(state.copyWith(uses: uses));
    return n;
  }

  /// The stop offer was made on [pattern] (at its current count).
  Future<void> offered(String pattern) =>
      _save(state.copyWith(offeredAt: {...state.offeredAt, pattern: state.uses[pattern] ?? 0}));

  /// Never ask the help-off offer on this page again (the guide stays on there). The three answers are
  /// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు); this stays for pages older builds marked.
  Future<void> neverAskOn(String pattern) => _save(state.copyWith(neverAsk: {...state.neverAsk, pattern}));
}

final askodoxGuideHelpProvider =
    StateNotifierProvider<AskodoxGuideHelpNotifier, AskodoxGuideHelp>((ref) => AskodoxGuideHelpNotifier());

// ------------------------------------------------------------------------------------------------- words -------

String askodoxGuideNewQuestion(bool te) => askodoxWords(te, 'ASKODOX మీకు కొత్తా?', 'Are you new to ASKODOX?');

String askodoxGuideNewWhy(bool te) => askodoxWords(te, 'కొత్తైతే ప్రతి పేజీలో ఏం చేయాలో, ఏ బాక్స్‌లో ఏం రాయాలో చూపించి చెప్తా. అలవాటైతే సహాయం ఆఫ్ చేస్తా, అడిగితేనే చెప్తా.', 'If you are new, I will show and say what to do on every page and what to write in each box. If you are used '
        'to it, I turn the help off and speak only when asked.');

String askodoxGuideNewAnswered(bool isNew, bool te) => isNew
    ? (askodoxWords(te, 'సరే, సహాయం ఆన్. ప్రతి పేజీలో చూపిస్తా. వద్దనుకుంటే కింద కన్ను నొక్కితే ఆఫ్ అవుతుంది.', 'Help is on. I will show you on every page. Tap the eye below to turn it off.'))
    : (askodoxWords(te, 'సరే, సహాయం ఆఫ్. అడిగితేనే చెప్తా. కావాలంటే కింద కన్ను నొక్కితే మళ్లీ ఆన్ అవుతుంది.', 'Help is off. I will speak only when asked. Tap the eye below to turn it on again.'));

String askodoxGuideOfferStopLine(bool te) => askodoxWords(te, 'ఈ పేజీ మీకు బాగా అలవాటైంది. ఈ పేజీలో సహాయం ఆఫ్ చేయనా?', 'You know this page well now. Shall I turn the help off on this page?');

String askodoxGuideStoppedHereLine(bool te) => askodoxWords(te, 'సరే, ఈ పేజీలో సహాయం ఆఫ్ చేశాను. కన్నును కొంచెం సేపు నొక్కి పట్టుకుంటే మళ్లీ ఆన్ చేయొచ్చు.', 'Done, the help is off on this page. Press and hold the eye to turn it back on.');

String askodoxGuideStuckLine(String why, bool te) {
  final reason = why.trim();
  if (te) {
    return reason.isEmpty ? 'సహాయం కావాలా? ఈ పేజీ ఒక్కసారి చూపిస్తా.' : 'సహాయం కావాలా? $reason ఈ పేజీ ఒక్కసారి చూపిస్తా.';
  }
  return reason.isEmpty ? 'Need help? I can show this page once.' : 'Need help? $reason I can show this page once.';
}

/// What the switch says when it flips (said once, written above the bar).
String askodoxGuideSwitchLine(bool on, bool te) => on
    ? (askodoxWords(te, 'సహాయం ఆన్. ప్రతి పేజీలో చూపించి చెప్తా.', 'Help is on. I will show and tell you on every page.'))
    : (askodoxWords(te, 'సహాయం ఆఫ్. మీరు అడిగితేనే చెప్తా.', 'Help is off. I will speak only when you ask.'));
