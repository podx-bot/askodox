import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

// Camera eyes (owner 2026-12-10): counts travel shop phone -> owner phone SEALED. The key is made on the camera phone
// and reaches the owner's phone only through the pairing QR; ASKODOX's server keeps the sealed box and cannot open it.
// Box text = "v1.<kid>.<seq>.<base64url(nonce 12 | cipher | mac 16)>"; the AAD binds shop, version, kid and seq, so a
// box cannot be moved to another shop or replayed with another number.

final _gcm = AesGcm.with256bits();

/// A new random 32-byte key as base64url (43 chars + '=').
String askodoxEyesNewKey() {
  final r = Random.secure();
  return base64Url.encode(List<int>.generate(32, (_) => r.nextInt(256)));
}

/// Key id: the first 8 bytes of SHA-256 of the key, hex (16 chars). Shown in the QR and in every box.
String askodoxEyesKid(String keyB64) => hash.sha256.convert(base64Url.decode(keyB64)).toString().substring(0, 16);

List<int> _aad(String businessId, String kid, int seq) => utf8.encode('$businessId|1|$kid|$seq');

/// Seals [payload] (JSON) for [businessId] with the shop's key.
Future<String> askodoxEyesSeal(Map<String, Object?> payload,
    {required String keyB64, required String businessId, required int seq}) async {
  final kid = askodoxEyesKid(keyB64);
  final key = SecretKey(base64Url.decode(keyB64));
  final nonce = _gcm.newNonce();
  final box = await _gcm.encrypt(utf8.encode(jsonEncode(payload)),
      secretKey: key, nonce: nonce, aad: _aad(businessId, kid, seq));
  final raw = Uint8List.fromList([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  return 'v1.$kid.$seq.${base64Url.encode(raw)}';
}

/// Why a box could not be opened.
enum AskodoxEyesOpenFail { format, otherKey, broken }

/// The opened box: its number and payload, or why it failed.
class AskodoxEyesOpened {
  const AskodoxEyesOpened(this.seq, this.payload, this.fail);
  final int seq;
  final Map<String, Object?>? payload;
  final AskodoxEyesOpenFail? fail;
}

Future<AskodoxEyesOpened> askodoxEyesOpen(String text, {required String keyB64, required String businessId}) async {
  final parts = text.split('.');
  if (parts.length != 4 || parts[0] != 'v1') return const AskodoxEyesOpened(0, null, AskodoxEyesOpenFail.format);
  final seq = int.tryParse(parts[2]) ?? -1;
  if (seq < 0) return const AskodoxEyesOpened(0, null, AskodoxEyesOpenFail.format);
  final kid = askodoxEyesKid(keyB64);
  if (parts[1] != kid) return AskodoxEyesOpened(seq, null, AskodoxEyesOpenFail.otherKey);
  try {
    final raw = base64Url.decode(parts[3]);
    if (raw.length < 12 + 16) return AskodoxEyesOpened(seq, null, AskodoxEyesOpenFail.format);
    final box = SecretBox(raw.sublist(12, raw.length - 16),
        nonce: raw.sublist(0, 12), mac: Mac(raw.sublist(raw.length - 16)));
    final clear = await _gcm.decrypt(box, secretKey: SecretKey(base64Url.decode(keyB64)), aad: _aad(businessId, kid, seq));
    final payload = jsonDecode(utf8.decode(clear));
    if (payload is! Map) return AskodoxEyesOpened(seq, null, AskodoxEyesOpenFail.format);
    return AskodoxEyesOpened(seq, payload.cast<String, Object?>(), null);
  } catch (_) {
    return AskodoxEyesOpened(seq, null, AskodoxEyesOpenFail.broken);
  }
}
