import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'buddy_store.dart';

// Brownie's clips (owner 2026-12-17: his own dog). They come once from `/api/app-files` (backend app_files.py) and stay in
// the app's own folder. There is no video list and no button for them: she does them when asked (backend buddy_acts.py).

/// The video's file on this phone (fetched once); null = it did not come.
Future<File?> askodoxPetVideoFile(String name) async {
  final bytes = await AskodoxBuddyPictures.instance.get(name);
  if (bytes == null) return null;
  final kept = File('${(await getApplicationSupportDirectory()).path}/askodox_buddy/$name');
  if (!await kept.exists()) {
    await kept.parent.create(recursive: true);
    await kept.writeAsBytes(bytes, flush: true);
  }
  return kept;
}
