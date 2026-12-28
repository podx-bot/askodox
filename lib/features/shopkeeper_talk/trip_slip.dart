import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/askodox_map.dart';

/// Google's encoded road line -> its points. Nothing readable = no points (the card then draws the straight line).
List<LatLng> askodoxRoadLine(String line) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lng = 0;
  int? next() {
    var shift = 0, value = 0;
    while (i < line.length && shift < 35) {
      final b = line.codeUnitAt(i++) - 63;
      if (b < 0) return null;
      value |= (b & 0x1f) << shift;
      shift += 5;
      if (b < 0x20) return (value & 1) == 1 ? -(value >> 1) - 1 : value >> 1;
    }
    return null;
  }

  while (i < line.length) {
    final a = next(), b = a == null ? null : next();
    if (a == null || b == null) return const [];
    lat += a;
    lng += b;
    if (lat.abs() > 9000000 || lng.abs() > 18000000) return const [];
    out.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return out;
}

/// A ride or a parcel before it is booked (owner 2026-12-27, docs/designs/ride-map): From and To, each opening the map; the road, how long the ride takes,
/// every vehicle with its amount, how they pay. All of it comes from the server's `trip`; a tap changes it there.
class AskodoxTripSlip extends StatelessWidget {
  const AskodoxTripSlip({super.key, required this.trip, required this.onPlace, required this.onSet, required this.onWhat, this.busy = false, this.tiles = true});
  final Map<String, Object?> trip;

  /// 'from' or 'to': the map opens for it.
  final ValueChanged<String> onPlace;

  /// One thing set with a finger: `{'swap': true}`, `{'vehicle': 'bike'}`, `{'pay': 'cash'}`, `{'way': 'parcel'}`.
  final ValueChanged<Map<String, Object?>> onSet;
  final VoidCallback onWhat;
  final bool busy;

  /// Tests draw no picture from the net.
  final bool tiles;

  static LatLng? pointOf(Object? end) => end is Map && end['lat'] is num && end['lng'] is num ? LatLng((end['lat'] as num).toDouble(), (end['lng'] as num).toDouble()) : null;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final parcel = trip['way'] == 'parcel';
    final a = pointOf(trip['from']), b = pointOf(trip['to']);
    final km = (trip['km'] as num?) ?? 0, minutes = trip['minutes'] as num?;
    final vehicles = (trip['vehicles'] as List?)?.whereType<Map>().toList() ?? const [];
    final chosen = '${trip['vehicle'] ?? ''}', problem = '${trip['problem'] ?? ''}';
    final soft = TextStyle(color: AskodoxLook.muted, fontSize: 14, height: 1.35);
    final road = askodoxRoadLine('${trip['line'] ?? ''}');

    Widget chip(String key, String words, bool on, Map<String, Object?> set) => Expanded(
          child: Semantics(
            button: true,
            selected: on,
            child: InkWell(
              key: Key(key),
              borderRadius: BorderRadius.circular(14),
              onTap: busy || on ? null : () => onSet(set),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                    color: on ? AskodoxLook.raised : null, borderRadius: BorderRadius.circular(14), border: Border.all(color: on ? AskodoxLook.accentText : AskodoxLook.line, width: on ? 2 : 1)),
                child: Text(words, textAlign: TextAlign.center, style: TextStyle(color: on ? AskodoxLook.text : AskodoxLook.muted, fontSize: 15, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
              ),
            ),
          ),
        );

    Widget end(String which) {
      final at = trip[which] is Map ? trip[which] as Map : const {};
      final from = which == 'from', stands = from ? a != null : b != null;
      final words = '${at['words'] ?? ''}'.trim(), label = '${at['label'] ?? ''}'.trim();
      final ask = from
          ? (parcel ? askodoxWords(te, 'ఎక్కడ తీసుకోవాలి?', 'Where to pick it up?') : askodoxWords(te, 'ఎక్కడి నుంచి?', 'From where?'))
          : (parcel ? askodoxWords(te, 'ఎక్కడ ఇవ్వాలి?', 'Where to hand it over?') : askodoxWords(te, 'ఎక్కడికి?', 'To where?'));
      return InkWell(
        key: Key('askodoxTrip-$which'),
        onTap: busy ? null : () => onPlace(which),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(from ? Icons.trip_origin : Icons.location_on, color: from ? AskodoxLook.good : AskodoxLook.bad, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ask, style: soft.copyWith(fontSize: 13)),
                if (words.isNotEmpty) Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AskodoxLook.text, fontSize: 17, fontWeight: FontWeight.w800)),
                if (stands && label.isNotEmpty && label != words) Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft.copyWith(fontSize: 13)),
                if (!stands)
                  Text(askodoxWords(te, 'మ్యాప్‌లో చూపించండి', 'Show it on the map'), style: TextStyle(color: words.isEmpty ? AskodoxLook.accentText : AskodoxLook.bad, fontSize: 15, fontWeight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(width: 6),
            Text(stands ? askodoxWords(te, 'మార్చు', 'Change') : askodoxWords(te, 'మ్యాప్', 'Map'), style: TextStyle(color: AskodoxLook.accentText, fontSize: 14, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
    }

    return Container(
      key: const Key('askodoxTripSlip'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.accentText, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          chip('askodoxTripWay-ride', askodoxWords(te, 'నేను వెళ్ళాలి', 'I travel'), !parcel, const {'way': 'ride'}),
          const SizedBox(width: 8),
          chip('askodoxTripWay-parcel', askodoxWords(te, 'పార్సిల్ పంపాలి', 'Send a parcel'), parcel, const {'way': 'parcel'}),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: Column(children: [end('from'), Divider(height: 1, color: AskodoxLook.line), end('to')])),
          IconButton(
            key: const Key('askodoxTripSwap'),
            tooltip: askodoxWords(te, 'అటూ ఇటూ మార్చు', 'Swap the two'),
            onPressed: busy || (a == null && b == null) ? null : () => onSet(const {'swap': true}),
            icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.swap_horiz_rounded)),
          ),
        ]),
        if (parcel)
          InkWell(
            key: const Key('askodoxTripWhat'),
            onTap: busy ? null : onWhat,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text('${trip['what'] ?? ''}'.isEmpty ? askodoxWords(te, 'ఏం పంపుతున్నారు? ఇక్కడ నొక్కి చెప్పండి', 'What are you sending? Tap here and say it') : '${trip['what']}',
                  style: TextStyle(color: '${trip['what'] ?? ''}'.isEmpty ? AskodoxLook.bad : AskodoxLook.text, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
        if (problem.isNotEmpty) Text(problem, key: const Key('askodoxTripProblem'), style: TextStyle(color: AskodoxLook.bad, fontSize: 15, fontWeight: FontWeight.w700)),
        if (a != null && b != null && problem.isEmpty) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height < 700 ? 100 : 160,
              child: AskodoxMap(
                key: ValueKey('$a$b${road.length}'),
                tiles: tiles,
                padding: 30,
                line: road.length > 1 ? road : [a, b],
                lineColour: AskodoxLook.brandInk,
                marks: [AskodoxMapMark(a, AskodoxLook.good, icon: Icons.trip_origin, size: 20), AskodoxMapMark(b, AskodoxLook.bad, icon: Icons.location_on, size: 32, tip: true)],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            AskodoxVehiclePicture(chosen.isEmpty ? (parcel ? 'parcel_bike' : 'auto') : chosen, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  [
                    if (minutes != null && minutes > 0) askodoxWords(te, 'ప్రయాణం సుమారు $minutes నిమిషాలు', 'The way takes about $minutes minutes'),
                    if (km > 0) askodoxWords(te, '$km కి.మీ.', '$km km'),
                  ].join(' · '),
                  key: const Key('askodoxTripRoad'),
                  style: TextStyle(color: AskodoxLook.text, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ]),
        ],
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final v in vehicles)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  button: true,
                  selected: v['id'] == chosen,
                  child: InkWell(
                    key: Key('askodoxTripVehicle-${v['id']}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: busy || v['id'] == chosen ? null : () => onSet({'vehicle': '${v['id']}'}),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 76, minHeight: 72, maxWidth: 124),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                          color: v['id'] == chosen ? AskodoxLook.raised : null,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: v['id'] == chosen ? AskodoxLook.accentText : AskodoxLook.line, width: v['id'] == chosen ? 2 : 1)),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        AskodoxVehiclePicture('${v['id']}', size: 28),
                        Text('${v['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: soft.copyWith(fontSize: 13)),
                        if (((v['rupees'] as num?) ?? 0) > 0) Text('₹${v['rupees']}', style: TextStyle(color: AskodoxLook.text, fontSize: 16, fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        if (a != null && b != null && problem.isEmpty) ...[
          const SizedBox(height: 8),
          Row(children: [
            chip('askodoxTripPay-cash', askodoxWords(te, 'క్యాష్ ఇస్తాను', 'Pay cash'), trip['pay'] == 'cash', const {'pay': 'cash'}),
            const SizedBox(width: 8),
            chip('askodoxTripPay-online', askodoxWords(te, 'ఆన్‌లైన్‌లో ఇస్తాను', 'Pay online'), trip['pay'] == 'online', const {'pay': 'online'}),
          ]),
        ],
      ]),
    );
  }
}

/// Bike, auto, car or goods vehicle. The auto is painted: the released app has no picture of one, and a patch cannot bring a new icon.
class AskodoxVehiclePicture extends StatelessWidget {
  const AskodoxVehiclePicture(this.vehicle, {super.key, this.size = 28});
  final String vehicle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colour = AskodoxLook.text;
    return switch (vehicle) {
      'bike' || 'parcel_bike' => Icon(Icons.two_wheeler, size: size, color: colour),
      'cab' || 'cab_xl' => Icon(Icons.directions_car, size: size, color: colour),
      'goods_3w' || 'tata_ace' => Icon(Icons.local_shipping_rounded, size: size, color: colour),
      _ => CustomPaint(size: Size(size * 1.25, size), painter: _Auto(colour)),
    };
  }
}

class _Auto extends CustomPainter {
  const _Auto(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 50, size.height / 40);
    final line = Paint()..color = ink..style = PaintingStyle.stroke..strokeWidth = 2.4..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round;
    final hood = Path()..moveTo(5, 17)..lineTo(8, 7)..quadraticBezierTo(9, 4, 13, 4)..lineTo(30, 4)..quadraticBezierTo(35, 4, 37, 9)..lineTo(41, 17)..close();
    final body = Path()..moveTo(5, 17)..lineTo(41, 17)..quadraticBezierTo(47, 20, 47, 29)..lineTo(4, 29)..close();
    canvas.drawPath(hood, Paint()..color = AskodoxLook.planGold);
    canvas.drawPath(body, Paint()..color = AskodoxLook.tileGreen);
    canvas.drawRect(const Rect.fromLTWH(15, 9, 13, 16), Paint()..color = AskodoxLook.paperWhite);
    canvas.drawPath(hood, line);
    canvas.drawPath(body, line);
    canvas.drawRect(const Rect.fromLTWH(15, 9, 13, 16), line);
    for (final x in const [12.0, 39.0]) {
      canvas.drawCircle(Offset(x, 31), 6, Paint()..color = AskodoxLook.paperWhite);
      canvas.drawCircle(Offset(x, 31), 6, line);
    }
  }

  @override
  bool shouldRepaint(_Auto old) => old.ink != ink;
}
