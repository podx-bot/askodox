import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_repository.dart';

/// Front desk, shop side (owner 2026-11-15): the shared pack photo thumb. The orders desk is the 3-step `/desk/:id`
/// (its old page here was removed 2026-12-11, stage 2 of tester advice 25: availability per item, part / card bill,
/// table requests, maps, assign by name and the reject reason moved there).

/// A shared pack photo (`p:<id>` / `m:<barcode>`) fetched once and kept for the screen's life.
class AskodoxMasterThumb extends ConsumerStatefulWidget {
  const AskodoxMasterThumb({super.key, required this.photoRef});
  final String photoRef;

  @override
  ConsumerState<AskodoxMasterThumb> createState() => _AskodoxMasterThumbState();
}

final Map<String, Future<Uint8List?>> _askodoxMasterPhotos = {};

class _AskodoxMasterThumbState extends ConsumerState<AskodoxMasterThumb> {
  late final Future<Uint8List?> _bytes = _askodoxMasterPhotos.putIfAbsent(widget.photoRef, () async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).masterPhoto(widget.photoRef);
      final data = '${out['image_base64'] ?? ''}';
      return data.isEmpty ? null : base64Decode(data);
    } catch (_) {
      return null;
    }
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 44,
        height: 44,
        child: FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snap) => snap.data == null
              ? Icon(Icons.inventory_2_outlined, color: AskodoxLook.adapt(const Color(0xFFFBEAD2)))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(snap.data!, width: 44, height: 44, fit: BoxFit.cover)),
        ),
      );
}
