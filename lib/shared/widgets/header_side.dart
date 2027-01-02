import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../features/home/application/my_place.dart';
import 'place_list.dart';

/// The one name on top of the chat (owner 2027-01-02, docs/designs/one-name-on-top/): Me, or the business the talk is on. It
/// follows the words by itself; a tap shows the places.
class AskodoxHeaderSide extends ConsumerWidget {
  const AskodoxHeaderSide({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = ref.watch(askodoxPlaceProvider);
    final name = place.label(te);
    final ink = place.seller ? AskodoxLook.dockInk : AskodoxLook.accentText;
    // Nearly half of the bar is for the name; the logo gives way (app_shell.dart).
    final most = (MediaQuery.sizeOf(context).width * .46 - 46).clamp(64.0, 240.0);
    return Semantics(
      button: true,
      label: '$name. ${askodoxWords(te, 'మార్చండి', 'Change')}',
      excludeSemantics: true,
      child: InkWell(
        key: const Key('askodoxHeaderSideSwitch'),
        borderRadius: BorderRadius.circular(24),
        onTap: () => unawaited(askodoxShowPlaces(context, te: te)),
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.fromLTRB(9, 6, 5, 6),
              decoration: BoxDecoration(
                color: place.seller ? AskodoxLook.dockRaised : AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: place.seller ? AskodoxLook.accent : AskodoxLook.line),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(place.seller ? Icons.storefront_outlined : Icons.person_rounded,
                    size: 17, color: place.seller ? AskodoxLook.accent : AskodoxLook.accentText),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: most),
                  child: Text(name,
                      key: const Key('askodoxHeaderSide'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: ink)),
                ),
                Icon(Icons.expand_more_rounded, size: 18, color: ink),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
