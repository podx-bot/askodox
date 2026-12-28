import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../i18n/app_words.dart';

/// A video or a file larger than the server takes is told BEFORE it is read and sent (full audit 2026-12-28: a one-minute
/// phone video was read into memory, sent for minutes and only then refused).
class AskodoxTooBig {
  const AskodoxTooBig(this.size, this.most, {this.video = true});
  final int size, most;
  final bool video;

  String words(bool te) => '${video ? askodoxWords(te, 'ఈ వీడియో చాలా పెద్దది. ఇంకా చిన్న వీడియో పంపండి.', 'This video is too big. Send a shorter one.') : askodoxWords(te, 'ఈ ఫైల్ చాలా పెద్దది. ఇంకా చిన్నది పంపండి.', 'This file is too big. Send a smaller one.')}'
      ' (${(size / (1 << 20)).ceil()} / ${most >> 20} MB)';
}

/// The app's one line at the bottom of whatever page is open (set in app.dart). A new key for every start of the app
/// ([askodoxMessengerProvider]): Flutter carries everything under a key it already knows into the new tree, so one key for ever
/// brought the last account's words on the bar, and its half-open pages, over a sign-out.
GlobalKey<ScaffoldMessengerState> askodoxMessengerKey = GlobalKey<ScaffoldMessengerState>(debugLabel: 'askodox messenger');

final askodoxMessengerProvider = Provider<GlobalKey<ScaffoldMessengerState>>(
    (ref) => askodoxMessengerKey = GlobalKey<ScaffoldMessengerState>(debugLabel: 'askodox messenger'));

/// Said by the app itself when the page has no place of its own for it.
void askodoxSayTooBig(AskodoxTooBig big) {
  final messenger = askodoxMessengerKey.currentState;
  if (messenger == null) return;
  final te = Localizations.maybeLocaleOf(messenger.context)?.languageCode == 'te';
  messenger.showSnackBar(SnackBar(key: const Key('askodoxTooBig'), content: Text(big.words(te))));
}
