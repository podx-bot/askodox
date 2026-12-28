import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../growth/data/growth_repository.dart';
import '../../location/presentation/map_pin_picker.dart';
import '../../steps/presentation/marketplace_widgets.dart';

/// Owner 2026-12-22 ("చాలాసార్లు లొకేషన్ మీరు సరిగ్గా చేయట్లేదు"): before ANYONE is asked, the chat shows where the ride
/// starts and ends on a small map. Pickup = the place the person named, else where the phone is now; drop = the place
/// named. Each end has మార్చు (the map pin picker). The search starts only on అవును; సరిచెయ్యి = move the drop pin;
/// కాదు = nothing is asked.
class AskodoxRideWhereCard extends StatefulWidget {
  const AskodoxRideWhereCard({
    super.key,
    required this.te,
    required this.pickup,
    required this.drop,
    required this.onYes,
    this.showTiles = true,
  });

  final bool te;
  final AskodoxPlace? pickup;
  final AskodoxPlace? drop;
  final void Function(AskodoxPlace pickup, AskodoxPlace drop) onYes;
  final bool showTiles;

  @override
  State<AskodoxRideWhereCard> createState() => _RideWhereState();
}

class _RideWhereState extends State<AskodoxRideWhereCard> {
  late AskodoxPlace? _pickup = widget.pickup;
  late AskodoxPlace? _drop = widget.drop;
  bool _done = false;

  bool get te => widget.te;

  Future<void> _change(bool pickup) async {
    final now = pickup ? _pickup : _drop;
    final other = pickup ? _drop : _pickup;
    final got = await AskodoxMapPinPicker.open(context,
        title: pickup ? askodoxWords(te, 'ఎక్కడి నుంచి?', 'From where?') : askodoxWords(te, 'ఎక్కడికి?', 'To where?'),
        initial: now,
        here: pickup,
        center: now == null && other != null ? (other.latitude, other.longitude) : null);
    if (got == null || !mounted) return;
    setState(() => pickup ? _pickup = got : _drop = got);
  }

  Widget _row(bool pickup) {
    final place = pickup ? _pickup : _drop;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Icon(pickup ? Icons.trip_origin : Icons.location_on, color: pickup ? AskodoxLook.accentText : AskodoxLook.bad),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                pickup
                    ? (widget.pickup == null || place != widget.pickup
                        ? askodoxWords(te, 'పికప్', 'Pickup')
                        : askodoxWords(te, 'పికప్ · మీరు చెప్పిన / ఉన్న చోటు', 'Pickup · the place you said / where you are'))
                    : askodoxWords(te, 'డ్రాప్', 'Drop'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            Text(place?.label ?? askodoxWords(te, 'మ్యాప్‌లో చూపండి', 'Show it on the map'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
        TextButton(
          key: ValueKey(pickup ? 'askodoxRideWherePickup' : 'askodoxRideWhereDrop'),
          onPressed: _done ? null : () => _change(pickup),
          child: Text(askodoxWords(te, 'మార్చు', 'Change')),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _pickup, b = _drop;
    final points = [if (a != null) LatLng(a.latitude, a.longitude), if (b != null) LatLng(b.latitude, b.longitude)];
    return Card(
      key: const Key('askodoxRideWhere'),
      color: AskodoxLook.sheet,
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'ఇక్కడి నుంచి ఇక్కడికేనా?', 'From here to here?'),
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          _row(true),
          _row(false),
          if (points.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 130,
                child: AskodoxMap(
                  key: ValueKey('${a?.latitude},${a?.longitude},${b?.latitude},${b?.longitude}'),
                  tiles: widget.showTiles,
                  center: points.length == 1 ? points.first : null,
                  padding: 24,
                  line: points,
                  lineColour: AskodoxLook.accentText,
                  marks: [
                    if (a != null) AskodoxMapMark(LatLng(a.latitude, a.longitude), AskodoxLook.accentText, size: 16),
                    if (b != null) AskodoxMapMark(LatLng(b.latitude, b.longitude), AskodoxLook.bad, size: 16),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          if (_done)
            Text(askodoxWords(te, 'సరే.', 'Okay.'), style: TextStyle(color: AskodoxLook.muted))
          else
            AskodoxYesNoStop(
              keyPrefix: 'askodoxRideWhere',
              onYes: a == null || b == null
                  ? () => _change(a == null)
                  : () {
                      setState(() => _done = true);
                      widget.onYes(a, b);
                    },
              onEdit: () => _change(false),
              onNo: () => setState(() => _done = true),
            ),
        ]),
      ),
    );
  }
}
