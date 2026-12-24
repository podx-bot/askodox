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

  /// The three answers are on the screen now.
  bool get open => _owner != null;

  void attach(Object owner, {VoidCallback? yes, VoidCallback? edit, VoidCallback? no, bool busy = false, bool editing = false}) {
    _owner = owner;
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
    _busy = false;
  }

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
    if (which != 'edit' || !_editing) act();
    if (which == 'edit') {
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
  const AskodoxSaidLink({super.key, this.yes, this.edit, this.no, this.busy = false, this.editing = false, required this.child});
  final VoidCallback? yes, edit, no;
  final bool busy, editing;
  final Widget child;

  @override
  State<AskodoxSaidLink> createState() => _AskodoxSaidLinkState();
}

class _AskodoxSaidLinkState extends State<AskodoxSaidLink> {
  AskodoxSaidAnswers? _answers;

  void _attach() =>
      _answers?.attach(this, yes: widget.yes, edit: widget.edit, no: widget.no, busy: widget.busy, editing: widget.editing);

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
