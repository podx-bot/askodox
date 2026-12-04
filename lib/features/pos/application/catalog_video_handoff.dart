import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Owner 2026-12-04: a seller drops ONE shop video in the Home chat and says "ఇవన్నీ అమ్మాలి, మొత్తం పెట్టేయ్". The chat
/// keeps that video here (memory only, never saved to the phone) so the menu page the chat opens
/// (`/my-shop/catalog-video` -> `/desk/<id>/menu?video=1`) reads the SAME video without asking the person to pick it
/// again. Old clips (over 15 minutes) are not used.
class AskodoxCatalogVideo {
  const AskodoxCatalogVideo({required this.bytes, required this.mimeType, required this.at});
  final Uint8List bytes;
  final String mimeType;
  final DateTime at;

  bool get fresh => DateTime.now().difference(at) < const Duration(minutes: 15);
}

final askodoxCatalogVideoProvider = StateProvider<AskodoxCatalogVideo?>((ref) => null);
