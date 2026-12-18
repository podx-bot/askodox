import 'package:flutter/material.dart';

/// Icons the newest Play release draws that no page draws any more (old pages removed, tester advice 25,
/// owner 2026-12-11). A Shorebird patch cannot change the icon font, so these stay reachable (through
/// `icon_tips.dart`) until the next Play release; then delete this list.
const askodoxReleaseIcons = <IconData>[
  Icons.keyboard,
  Icons.shopping_cart_outlined,
  Icons.table_restaurant,
  Icons.chat_rounded,
  Icons.auto_fix_high,
  Icons.public_off_outlined,
  Icons.mic_none_rounded, // the video page mic before the Claude-style chat bar (owner 2026-12-12)
  // The old shop dashboard and business hub pages (removed 2026-12-18, old pages out).
  Icons.point_of_sale,
  Icons.volume_up,
  Icons.volume_off_outlined,
  Icons.event_busy_outlined,
  Icons.groups_2_outlined,
];
