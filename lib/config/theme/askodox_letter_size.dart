import 'package:flutter/widgets.dart';

import 'askodox_look.dart';

/// THE NEW LOOK'S SMALLEST LETTERS (part 4, docs/designs/new-look): some 800 lines of the app are written in 11 to 13.5,
/// which an older person cannot read. While [AskodoxLook.fresh] is on every such line is drawn at 14 or a little more,
/// whatever page it stands on; 16 and bigger stay as written, and the phone's own letter size still multiplies all.
/// Tiny marks under 9 (a dot's number, a picture's own words) stay.
@immutable
class AskodoxLetterScaler extends TextScaler {
  const AskodoxLetterScaler(this.phone);

  /// What the phone's own setting says.
  final TextScaler phone;

  static double lift(double size) {
    if (size < 9 || size >= 15.5) return size;
    if (size < 11.5) return 11.5 + (size - 9); // 9 -> 11.5, 11.5 -> 14
    return 14 + (size - 11.5) * .375; // 11.5 -> 14, 15.5 -> 15.5
  }

  @override
  double scale(double fontSize) => phone.scale(lift(fontSize));

  @override
  // The framework still asks for it; one number cannot say it, so the phone's own is given.
  // ignore: deprecated_member_use
  double get textScaleFactor => phone.textScaleFactor;

  @override
  bool operator ==(Object other) => other is AskodoxLetterScaler && other.phone == phone;
  @override
  int get hashCode => phone.hashCode ^ 31;
}

/// Over the whole app ([on] false = the phone's own letters, nothing changed). A bill picture or a poster ([AskodoxPaper])
/// takes it off again: paper keeps its own sizes.
class AskodoxLetterSize extends StatelessWidget {
  const AskodoxLetterSize({super.key, required this.child, this.on});
  final Widget child;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final now = MediaQuery.textScalerOf(context);
    final phone = now is AskodoxLetterScaler ? now.phone : now;
    final want = (on ?? AskodoxLook.fresh) ? AskodoxLetterScaler(phone) : phone;
    return MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: want), child: child);
  }
}
