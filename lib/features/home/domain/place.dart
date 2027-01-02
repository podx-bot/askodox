import 'package:flutter/foundation.dart' show immutable;

import '../../../core/ui/mode_names.dart';
import '../../pos/data/pos_repository.dart' show AskodoxJson;

/// ONE NAME ON TOP (owner 2027-01-02, docs/designs/one-name-on-top/). He chose Amaravathi Grand on the three lines and the
/// top still said "Me": the shop was chosen in one place, the side in two others. Now a person stands in ONE PLACE: Me, or
/// one of their businesses. The name on top, the three lines and the words of the talk all move this one thing.
@immutable
class AskodoxMyPlace {
  const AskodoxMyPlace.me()
      : seller = false,
        shop = '',
        name = '';

  /// A business; [shop] '' = none yet ("My Business" before the first shop is made).
  const AskodoxMyPlace.business(this.shop, {this.name = ''}) : seller = true;

  final bool seller;
  final String shop, name;

  /// What stands on top: "నేను", the business's own name, or "నా బిజినెస్" while its name is not known.
  String label(bool te) => name.isNotEmpty ? name : askodoxSideLabel(seller: seller, te: te);

  bool isAt(AskodoxMyPlace other) => seller == other.seller && (!seller || shop == other.shop);

  @override
  bool operator ==(Object other) => other is AskodoxMyPlace && isAt(other) && name == other.name;
  @override
  int get hashCode => Object.hash(seller, shop, name);
}

/// The businesses one can stand in: a shop closed for good is not there any more, one still being set up is.
List<AskodoxJson> askodoxLivingShops(List<AskodoxJson> shops) =>
    [for (final s in shops) if ('${s['status'] ?? 'open'}' != 'closed' || '${s['status_note'] ?? ''}' == 'setup') s];
