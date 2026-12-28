import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../features/page_feedback/page_feedback.dart';

/// Words that only EXPLAIN (how a page works, a tip, what one can do here) are never forced on a person who knows them
/// (owner 2026-12-29: "understood? yes, and take this card away: everywhere such a card is used, not in the camera alone").
///
/// One wrapper for every page. Under the words: "అర్థమైందా?" with
/// - అవును = folded into one small line, a tap opens it again;
/// - అర్థం కాలేదు = the whole page is explained step by step (the bar's own page explanation);
/// - ఈ కార్డ్ తీసేయి = gone for good on this phone.
///
/// Several explaining lines of ONE page share one [id]; only one of them has [ask] true and draws the answers.
/// NEVER wrap: money, consent, privacy, law, safety, an error, a live state, or the only words of an empty page.
class AskodoxTeach extends StatefulWidget {
  const AskodoxTeach({super.key, required this.id, required this.te, required this.child, this.ask = true, this.title});

  /// The page and the card, e.g. `camera-jobs`. Kept in the phone: never change one that is out.
  final String id;
  final bool te;
  final Widget child;
  final bool ask;

  /// The small line after అవును; default "ఇది ఎలా పని చేస్తుంది?".
  final String? title;

  @override
  State<AskodoxTeach> createState() => _AskodoxTeachState();
}

enum AskodoxTeachState { open, folded, gone }

/// What this person said to each explaining card, kept on the phone.
class AskodoxTeachBook extends ChangeNotifier {
  AskodoxTeachBook._();
  static final AskodoxTeachBook instance = AskodoxTeachBook._();
  static const prefsKey = 'askodox.teach.v1';

  final Set<String> _gone = {}, _folded = {};
  /// Folded cards opened again from their small line: every line of that page, for this visit only.
  final Set<String> peeked = {};
  void peek(String id) {
    peeked.add(id);
    notifyListeners();
  }

  bool _ready = false;
  Future<void>? _loading;
  bool get ready => _ready;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getStringList(prefsKey) ?? const <String>[];
      for (final k in kept) {
        k.startsWith('~') ? _folded.add(k.substring(1)) : _gone.add(k);
      }
    } catch (_) {
      // no store = every card shows
    }
    _ready = true;
    notifyListeners();
  }

  AskodoxTeachState of(String id) => _gone.contains(id)
      ? AskodoxTeachState.gone
      : _folded.contains(id)
          ? AskodoxTeachState.folded
          : AskodoxTeachState.open;

  void set(String id, AskodoxTeachState state) {
    peeked.remove(id);
    _gone.remove(id);
    _folded.remove(id);
    if (state == AskodoxTeachState.gone) _gone.add(id);
    if (state == AskodoxTeachState.folded) _folded.add(id);
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await (await SharedPreferences.getInstance()).setStringList(prefsKey, [..._gone, for (final f in _folded) '~$f']);
    } catch (_) {}
  }

  @visibleForTesting
  void reset() {
    _gone.clear();
    _folded.clear();
    peeked.clear();
    _ready = false;
    _loading = null;
  }
}

class _AskodoxTeachState extends State<AskodoxTeach> {
  final _book = AskodoxTeachBook.instance;

  @override
  void initState() {
    super.initState();
    if (!_book.ready) unawaited(_book.load());
  }

  @override
  void dispose() {
    if (widget.ask) _book.peeked.remove(widget.id); // folded again at the next visit
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _book,
        builder: (context, _) {
          if (!_book.ready) return const SizedBox.shrink();
          final state = _book.of(widget.id);
          if (state == AskodoxTeachState.gone) return const SizedBox.shrink();
          if (state == AskodoxTeachState.folded && !_book.peeked.contains(widget.id)) return widget.ask ? _line() : const SizedBox.shrink();
          if (!widget.ask) return widget.child;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [widget.child, _answers()],
          );
        },
      );

  Widget _line() => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: Key('askodoxTeachOpen-${widget.id}'),
          onPressed: () => _book.peek(widget.id),
          icon: Icon(Icons.help_outline_rounded, size: 18, color: AskodoxLook.muted),
          label: Text(widget.title ?? askodoxWords(widget.te, 'ఇది ఎలా పని చేస్తుంది?', 'How does this work?'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
        ),
      );

  Widget _answers() {
    final te = widget.te;
    Widget button(String key, String label, VoidCallback onTap) => TextButton(
          key: Key('$key-${widget.id}'),
          onPressed: onTap,
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 7), minimumSize: const Size(44, 44), foregroundColor: AskodoxLook.accentText),
          child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        );
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(askodoxWords(te, 'అర్థమైందా?', 'Understood?'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      button('askodoxTeachYes', askodoxWords(te, 'అవును', 'Yes'), () {
        _book.set(widget.id, AskodoxTeachState.folded);
      }),
      button('askodoxTeachNo', askodoxWords(te, 'అర్థం కాలేదు', 'Not clear'), AskodoxPageFeedback.instance.explain),
      button('askodoxTeachAway', askodoxWords(te, 'ఈ కార్డ్ తీసేయి', 'Take this card away'),
          () => _book.set(widget.id, AskodoxTeachState.gone)),
    ]);
  }
}
