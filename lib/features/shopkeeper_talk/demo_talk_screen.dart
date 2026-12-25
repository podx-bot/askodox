import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../guide/in_app_guide.dart' show askodoxHushGuide;
import 'care_talk_screen.dart';
import 'join_talk_screen.dart';
import 'shopkeeper_talk_screen.dart';

/// `/shopkeeper-talk` (owner 2026-12-25): one page, two demos. Buy: Claude sells, the tester buys. Join: a business comes to join and ASKODOX
/// receives it; after its yes the owner can walk into his own place as a customer. Hospital: one patient from the first word until well, in the
/// hospital that joined or a practice one. The joining talk stays while he is inside.
class AskodoxDemoTalkScreen extends StatefulWidget {
  const AskodoxDemoTalkScreen({super.key, this.join = false, this.care = false});
  final bool join;
  final bool care;

  @override
  State<AskodoxDemoTalkScreen> createState() => _AskodoxDemoTalkScreenState();
}

class _AskodoxDemoTalkScreenState extends State<AskodoxDemoTalkScreen> {
  late bool _join = widget.join && !widget.care;
  late bool _joinSeen = widget.join && !widget.care;
  late bool _care = widget.care;
  String _inside = ''; // the joining talk whose place he stands in

  void _to({bool join = false, bool care = false}) {
    if (join == _join && care == _care && (_inside.isEmpty || care)) return;
    askodoxHushGuide();
    setState(() {
      _join = join;
      _joinSeen = _joinSeen || join;
      _care = care;
      if (!join) _inside = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    Widget side(Key key, String words, bool on, VoidCallback tap) => Expanded(
          child: InkWell(
            key: key,
            onTap: tap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                  color: on ? AskodoxLook.raised : null, border: Border(bottom: BorderSide(color: on ? AskodoxLook.accentText : AskodoxLook.line, width: on ? 3 : 1))),
              child: Text(words,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: on ? AskodoxLook.text : AskodoxLook.muted, fontSize: 14, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
            ),
          ),
        );
    final top = Row(children: [
      side(const Key('askodoxDemoBuy'), askodoxWords(te, 'కొనడానికి వచ్చాను', 'I came to buy'), !_join && !_care, () => _to()),
      side(const Key('askodoxDemoJoin'), askodoxWords(te, 'బిజినెస్ చేర్చాలి', 'Join with my business'), _join, () => _to(join: true)),
      side(const Key('askodoxDemoCare'), askodoxWords(te, 'హాస్పిటల్ చూడాలి', 'See the hospital'), _care, () => _to(care: true)),
    ]);
    return Stack(children: [
      if (_joinSeen)
        Offstage(
          offstage: !_join,
          child: AskodoxJoinTalkScreen(
            top: top,
            onGoIn: (talk, {required bool care}) => setState(() {
              _join = false;
              _care = care;
              _inside = talk;
            }),
          ),
        ),
      if (_care) AskodoxCareTalkScreen(key: ValueKey('askodoxDemoCareTalk-$_inside'), fromJoin: _inside, top: top),
      if (!_join && !_care) AskodoxShopkeeperTalkScreen(key: ValueKey('askodoxDemoShop-$_inside'), fromJoin: _inside, top: top),
    ]);
  }
}
