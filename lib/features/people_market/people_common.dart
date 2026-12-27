import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../location/application/location_controller.dart' show deviceLocationGatewayProvider;
import '../location/domain/geo_models.dart';
import '../pos/data/pos_repository.dart';
import '../steps/presentation/step_kit.dart';
import '../../core/i18n/app_words.dart';

/// Marketplace wave 2B (owner 2026-12-11): shared bits of the prescription, people's posts and shops directory pages.

String askodoxPeopleErr(Object e, bool te) =>
    e is AskodoxPosException ? e.message(te) : (askodoxWords(te, 'కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work.'));

/// The phone's location, or null when it is off / not allowed (the page then asks for the area by name).
Future<GeoPoint?> askodoxPeopleLocate(WidgetRef ref) async {
  try {
    final gate = ref.read(deviceLocationGatewayProvider);
    if (await gate.ensurePermission() == LocationPermissionStatus.granted) return await gate.getCurrentPosition();
  } catch (_) {}
  return null;
}

/// A list of plain ids (photo ids) from the server.
List<String> askodoxPeopleIds(Object? v) => v is List ? [for (final e in v) '$e'] : const [];

String askodoxKm(Object? km) {
  final v = km is num ? km.toDouble() : double.tryParse('${km ?? ''}');
  if (v == null) return '';
  return v < 1 ? '${(v * 1000).round()} m' : '${v.toStringAsFixed(1)} km';
}

/// A distance to somebody's home: the server tells whole km only, so it is said as "about".
String askodoxKmAbout(Object? km, bool te) => km is num ? '${askodoxWords(te, 'సుమారు', 'about')} ${km < 1 ? 1 : km.round()} km' : '';

/// A private photo the server sends as base64 (prescriptions, post photos): loaded once, shown small.
class AskodoxPeoplePhoto extends StatefulWidget {
  const AskodoxPeoplePhoto({super.key, required this.load, this.size = 96});
  final Future<AskodoxJson> Function() load;
  final double size;

  @override
  State<AskodoxPeoplePhoto> createState() => _PhotoState();
}

class _PhotoState extends State<AskodoxPeoplePhoto> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_get());
  }

  Future<void> _get() async {
    try {
      final out = await widget.load();
      final b = base64Decode('${out['image_base64'] ?? ''}');
      if (mounted) setState(() => _bytes = b);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final bytes = _bytes;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: s,
        height: s,
        child: bytes != null
            ? GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain))),
                ),
                child: Image.memory(bytes, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const _NoPhoto()),
              )
            : _failed
                ? const _NoPhoto()
                : const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      ),
    );
  }
}

class _NoPhoto extends StatelessWidget {
  const _NoPhoto();

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: askodoxStepLine, child: Center(child: Icon(Icons.image_rounded, color: askodoxStepMuted)));
}

/// One row of round choices (kind, distance, ...): the picked one filled.
class AskodoxPeopleChips extends StatelessWidget {
  const AskodoxPeopleChips({super.key, required this.keyPrefix, required this.options, required this.value, required this.onPick});
  final String keyPrefix;
  final List<(String, String)> options; // (value, label)
  final String value;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final o in options)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: Key('$keyPrefix-${o.$1}'),
                label: Text(o.$2),
                selected: o.$1 == value,
                onSelected: (_) => onPick(o.$1),
              ),
            ),
        ]),
      );
}
