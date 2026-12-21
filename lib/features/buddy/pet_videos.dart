import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'buddy_store.dart';

// Brownie's clips (owner 2026-12-17: his own dog). They come once from `/api/app-files` (backend app_files.py) and stay in
// the app's own folder. There is no video list and no button for them: she does them when asked (backend buddy_acts.py).

final _notThere = <String>{};

/// A clip that was made again: a short wait for it, and a miss is remembered for this run of the app (the older one plays at
/// once; the new one goes on coming in the background and is there the next time).
Future<File?> askodoxPetVideoFileSoon(String name, {Duration wait = const Duration(milliseconds: 2500)}) async {
  if (_notThere.contains(name)) return null;
  final coming = askodoxPetVideoFile(name).then((file) {
    if (file == null) _notThere.add(name);
    return file;
  });
  return coming.timeout(wait, onTimeout: () => null);
}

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
