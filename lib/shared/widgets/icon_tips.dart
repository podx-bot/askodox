import 'package:flutter/material.dart';

import '../../core/api/api_client.dart' show askodoxErrorLanguage;
import 'release_icons.dart';

/// A name for every icon-only button (owner 2026-12-05, Screen Auditor: "a button with no name"). TalkBack reads it,
/// a long press shows it. The words follow the screen's language (`askodoxErrorLanguage` is set from the locale in
/// app.dart). An icon not in the list gets "" and the button keeps working without a name.
String askodoxIconTip(IconData icon) {
  final words = _tips[icon];
  if (words == null) return '';
  return askodoxErrorLanguage == 'te' ? words.$2 : words.$1;
}

final Map<IconData, (String, String)> _tips = {
  // Kept for the Shorebird patch (no tip; a real tip below wins): see release_icons.dart.
  for (final i in askodoxReleaseIcons) i: ('', ''),
  for (final i in [Icons.send, Icons.send_rounded]) i: ('Send', 'పంపు'),
  for (final i in [Icons.close, Icons.close_rounded, Icons.cancel_outlined]) i: ('Close', 'మూసివేయి'),
  for (final i in [Icons.remove_circle_outline, Icons.remove_circle_outline_rounded, Icons.remove, Icons.remove_rounded])
    i: ('Less', 'తగ్గించు'),
  for (final i in [Icons.add, Icons.add_rounded, Icons.add_circle_outline, Icons.add_circle_outline_rounded, Icons.add_circle])
    i: ('More', 'పెంచు'),
  for (final i in [Icons.chevron_left, Icons.arrow_back]) i: ('Back', 'వెనక్కి'),
  for (final i in [Icons.chevron_right, Icons.arrow_forward, Icons.arrow_forward_rounded]) i: ('Next', 'తర్వాత'),
  for (final i in [Icons.delete_outline, Icons.delete_outline_rounded]) i: ('Delete', 'తీసివేయి'),
  for (final i in [Icons.photo_library_outlined]) i: ('From gallery', 'గ్యాలరీ నుంచి'),
  for (final i in [Icons.photo_camera_outlined]) i: ('Take a photo', 'ఫోటో తీయి'),
  for (final i in [Icons.auto_fix_high_rounded]) i: ('Fill by itself', 'తనే నింపు'),
  for (final i in [Icons.pause_circle_rounded, Icons.pause_rounded]) i: ('Pause', 'పాజ్'),
  for (final i in [Icons.stop_circle_rounded]) i: ('Stop', 'ముగించు'),
  for (final i in [Icons.play_circle_fill_rounded]) i: ('Play', 'ప్లే'),
  for (final i in [Icons.copy, Icons.copy_rounded]) i: ('Copy', 'కాపీ'),
  for (final i in [Icons.share, Icons.share_outlined, Icons.ios_share]) i: ('Share', 'షేర్'),
  for (final i in [Icons.call]) i: ('Call', 'కాల్'),
  for (final i in [Icons.message]) i: ('Message', 'మెసేజ్'),
  for (final i in [Icons.star_border, Icons.star_rounded]) i: ('Star', 'స్టార్'),
  for (final i in [Icons.settings]) i: ('Settings', 'సెట్టింగ్స్'),
  for (final i in [Icons.more_vert]) i: ('More options', 'ఇంకా'),
  for (final i in [Icons.thumb_down_alt_rounded]) i: ('Not good', 'బాగాలేదు'),
  for (final i in [Icons.arrow_upward_rounded]) i: ('Up', 'పైకి'),
  for (final i in [Icons.check_circle_outline]) i: ('Done', 'అయింది'),
  for (final i in [Icons.soup_kitchen_outlined]) i: ('Kitchen', 'కిచెన్'),
  for (final i in [Icons.table_restaurant_outlined]) i: ('Tables', 'టేబుల్స్'),
  for (final i in [Icons.swap_horiz]) i: ('Swap', 'మార్చు'),
  for (final i in [Icons.block]) i: ('Block', 'బ్లాక్ చేయి'),
  for (final i in [Icons.person_add_alt]) i: ('Add a person', 'వ్యక్తిని చేర్చు'),
  for (final i in [Icons.volume_up_outlined]) i: ('Listen', 'వినండి'),
  for (final i in [Icons.edit_rounded, Icons.edit_outlined]) i: ('Edit', 'మార్చు'),
  for (final i in [Icons.inventory_outlined]) i: ('Stock', 'స్టాక్'),
};
