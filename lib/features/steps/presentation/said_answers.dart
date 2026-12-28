import 'package:flutter/widgets.dart';

import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-24: "అవును / సరిచెయ్యి / కాదు must also work when they are SAID". One place for every chat card: a row of
/// the three answers ([AskodoxSaidLink], inside `AskodoxYesNoStop`) tells the card's [AskodoxSaidAnswers] what each answer
/// does, so a said or typed word does exactly what the tap does. A new card needs nothing of its own.
class AskodoxSaidAnswers {
  Object? _owner;
  VoidCallback? _yes, _edit, _no;
  bool _busy = false, _editing = false;
  String _line = '';
  ({String yes, String edit, String no})? _words;

  /// The three answers are on the screen now.
  bool get open => _owner != null;

  void attach(Object owner, {VoidCallback? yes, VoidCallback? edit, VoidCallback? no, bool busy = false, bool editing = false, ({String yes, String edit, String no})? words}) {
    _owner = owner;
    _words = words;
    _yes = yes;
    _edit = edit;
    _no = no;
    _busy = busy;
    _editing = editing;
  }

  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _yes = _edit = _no = null;
    _words = null;
    _busy = false;
  }

  /// Buttons with their own words ("వచ్చింది" / "ఇంకా రాలేదు", owner 2026-12-28): saying what a button says is pressing it.
  String? hears(String typed) {
    final w = _words;
    final said = _bare(typed);
    if (w == null || !open || said.isEmpty) return null;
    if (said == _bare(w.yes) && _yes != null) return 'yes';
    if (said == _bare(w.edit) && _edit != null) return 'edit';
    return said == _bare(w.no) && _no != null ? 'no' : null;
  }

  static String _bare(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[.,!?।]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// The card's own result line ("3 items added").
  void done(String line) => _line = line.trim();

  /// Does what the tap does and gives the line for the chat. The work is called done ONLY when the card says so; when it
  /// asks for something first or refuses, the person is sent to the card.
  Future<String> answer(String which, {required bool te}) async {
    if (_busy) return askodoxWords(te, 'ఒక్క క్షణం, పని జరుగుతోంది.', 'One moment, still working.');
    final act = switch (which) { 'yes' => _yes, 'edit' => _edit, _ => _no };
    final look = askodoxWords(te, 'పైన కార్డ్ ఒకసారి చూడండి.', 'Please look at the card above.');
    if (act == null) return look;
    _line = '';
    final own = _words != null;
    if (which != 'edit' || !_editing) act();
    // A middle button with its own words did its own work at once: nothing is left to change.
    if (which == 'edit' && !own) {
      return askodoxWords(te, 'సరే, పైన కార్డ్‌లో మార్చి అవును అనండి.', 'Okay, change it in the card above and say yes.');
    }
    if (which == 'no') return askodoxWords(te, 'సరే.', 'Okay.');
    // Saving shows as busy; 0.4 s without it = the card has finished, asked for something, or refused.
    for (var i = 0, quiet = 0; i < 400 && quiet < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_line.isNotEmpty) return _line;
      quiet = _busy ? 0 : quiet + 1;
    }
    return look;
  }
}

/// Gives a chat card's [answers] to the answer row inside it.
class AskodoxSaidScope extends InheritedWidget {
  const AskodoxSaidScope({super.key, required this.answers, required super.child});
  final AskodoxSaidAnswers answers;

  @override
  bool updateShouldNotify(AskodoxSaidScope oldWidget) => !identical(answers, oldWidget.answers);
}

/// Around an answer row: outside a chat card it does nothing.
class AskodoxSaidLink extends StatefulWidget {
  const AskodoxSaidLink({super.key, this.yes, this.edit, this.no, this.busy = false, this.editing = false, this.words, required this.child});
  final VoidCallback? yes, edit, no;
  final bool busy, editing;

  /// The buttons' own words, when they are not అవును / సరిచెయ్యి / కాదు.
  final ({String yes, String edit, String no})? words;
  final Widget child;

  @override
  State<AskodoxSaidLink> createState() => _AskodoxSaidLinkState();
}

class _AskodoxSaidLinkState extends State<AskodoxSaidLink> {
  AskodoxSaidAnswers? _answers;

  void _attach() =>
      _answers?.attach(this,
          yes: widget.yes, edit: widget.edit, no: widget.no, busy: widget.busy, editing: widget.editing, words: widget.words);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.dependOnInheritedWidgetOfExactType<AskodoxSaidScope>()?.answers;
    if (!identical(next, _answers)) _answers?.detach(this);
    _answers = next;
    _attach();
  }

  @override
  void didUpdateWidget(AskodoxSaidLink oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attach();
  }

  @override
  void dispose() {
    _answers?.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
