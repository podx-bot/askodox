import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import '../../../core/share/own_copies.dart';

/// Picks ONE proof picture (the recharge app's success screen / the "not received" screenshot) from the gallery,
/// shrunk to a JPEG the server takes (<= 700 KB). Returns base64, or null when cancelled.
typedef AskodoxProofPicker = Future<String?> Function();

Future<String?> askodoxPickProof() async {
  final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1080, maxHeight: 2400, imageQuality: 70);
  if (file == null) return null;
  return base64Encode(await askodoxReadPicked(file));
}

/// How many proof pictures one side already sent (the card's `proofs`).
int askodoxProofCount(Object? proofs, String side) =>
    (proofs is List ? proofs : const []).whereType<Map>().where((p) => p['side'] == side).length;
