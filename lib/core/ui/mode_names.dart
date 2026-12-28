/// Owner 2026-12-03: the two sides of the app are "నేను / Me" (the person: buying, own money, own tools) and
/// "నా బిజినెస్ / My Business" (the shop / work the person runs) -- never "కొను / అమ్ము" (Buy / Sell): a shop owner
/// also buys for himself, and the business side is about running the business, not only selling. ONE place: the
/// menu pills, the bottom-bar switch, the chat's switch chip and the screen-reader label all read these; change a word
/// here and the whole app follows.
library;

import '../../core/i18n/app_words.dart';

/// Short name of a side, in Telugu when [te], else English.
String askodoxSideLabel({required bool seller, required bool te}) =>
    seller ? (askodoxWords(te, 'నా బిజినెస్', 'My Business')) : (askodoxWords(te, 'నేను', 'Me'));

/// Kept for older callers: the English short names.
const askodoxMyName = 'Me';
const askodoxMyBizName = 'My Business';

/// The small line under the switch: what the side is, in the person's language.
String askodoxSideStateName({required bool seller, required bool te}) =>
    seller ? (askodoxWords(te, 'నా బిజినెస్', 'My Business')) : (askodoxWords(te, 'నా పనులు', 'Personal'));

String askodoxSideName({required bool seller}) => seller ? askodoxMyBizName : askodoxMyName;

/// The chat chip that moves the app to a side.
String askodoxSwitchToLabel({required bool seller, required bool te}) => seller
    ? (askodoxWords(te, 'నా బిజినెస్‌కి మారండి', 'Switch to My Business'))
    : (askodoxWords(te, 'నేను వైపు మారండి', 'Switch to Me'));

/// Read aloud by screen readers on the switch.
String askodoxSwitchSemantics({required bool seller, required bool te}) => te
    ? '${seller ? 'నా బిజినెస్ వైపు' : 'నేను వైపు'}. నేను నొక్కితే మీ సొంత పేజీ, నా బిజినెస్ నొక్కితే మీ షాప్ పేజీ'
    : askodoxFill('{0}. Me opens your own page, My Business opens your shop page', [seller ? askodoxWordsFor('My Business side') : askodoxWordsFor('Me side')]);
