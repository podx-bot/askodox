import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-04: a shop that sends the parcel by courier (DTDC, India Post, RTC parcel, any courier) gives the
/// courier's name + the AWB / consignment / LR number from its receipt. Quick picks = the backend's
/// `courier_track.COURIERS`; any other name may be typed.
const askodoxCourierPicks = [
  'DTDC', 'India Post', 'APSRTC Parcel', 'TGSRTC Parcel', 'Professional Couriers', 'ST Courier', 'Shree Maruti',
  'Delhivery', 'Blue Dart', 'Trackon', 'Ecom Express', 'Xpressbees', 'Ekart', 'Shadowfax', 'VRL Logistics', 'Gati',
];

/// The AWB rule of the backend (`courier_track.clean_awb`): 4-40 letters / digits / '-' / '/' / spaces.
bool askodoxAwbOk(String text) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9 /-]{3,39}$').hasMatch(text.trim());

/// The shop's "sent by courier" sheet -> (courier, awb), or null when closed.
Future<(String, String)?> askodoxAskCourier(BuildContext context, {required bool te, String courier = '', String awb = ''}) {
  return showModalBottomSheet<(String, String)>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _CourierSheet(te: te, courier: courier, awb: awb),
  );
}

class _CourierSheet extends StatefulWidget {
  const _CourierSheet({required this.te, required this.courier, required this.awb});
  final bool te;
  final String courier;
  final String awb;

  @override
  State<_CourierSheet> createState() => _CourierSheetState();
}

class _CourierSheetState extends State<_CourierSheet> {
  late final _name = TextEditingController(text: widget.courier.isEmpty ? askodoxCourierPicks.first : widget.courier);
  late final _awb = TextEditingController(text: widget.awb);

  @override
  void dispose() {
    _name.dispose();
    _awb.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final ok = _name.text.trim().isNotEmpty && askodoxAwbOk(_awb.text);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'కొరియర్‌లో పంపారా?', 'Sent by courier?'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in askodoxCourierPicks)
                ChoiceChip(
                  key: ValueKey('askodoxCourierPick-$c'),
                  label: Text(c),
                  selected: _name.text.trim() == c,
                  onSelected: (_) => setState(() => _name.text = c),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxCourierName'),
              controller: _name,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: askodoxWords(te, 'కొరియర్ పేరు (వేరేది అయితే రాయండి)', 'Courier name (type another one)')),
            ),
            TextField(
              key: const Key('askodoxCourierAwb'),
              controller: _awb,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText: askodoxWords(te, 'AWB / కన్సైన్‌మెంట్ / LR నంబర్ (రసీదు మీద)', 'AWB / consignment / LR number (on the receipt)')),
            ),
            const SizedBox(height: 14),
            FilledButton(
              key: const Key('askodoxCourierSave'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: ok ? () => Navigator.pop(context, (_name.text.trim(), _awb.text.trim())) : null,
              child: Text(askodoxWords(te, 'పంపాను — కస్టమర్‌కి చెప్పు', 'Sent — tell the customer')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The customer's view: courier + AWB (tap to copy) + one button that tracks it.
class AskodoxCourierCard extends StatelessWidget {
  const AskodoxCourierCard({super.key, required this.courier, required this.awb, required this.trackUrl, required this.te});
  final String courier;
  final String awb;
  final String trackUrl;
  final bool te;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const Key('askodoxCourierCard'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(te ? '📦 $courier కొరియర్‌లో వస్తోంది' : askodoxFill('📦 Coming by {0}', [courier]), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          InkWell(
            key: const Key('askodoxCourierAwbCopy'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: awb));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(askodoxWords(te, 'AWB నంబర్ కాపీ అయింది', 'AWB number copied'))));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('AWB: $awb  ⧉', style: const TextStyle(fontSize: 15)),
            ),
          ),
          if (trackUrl.isNotEmpty)
            OutlinedButton.icon(
              key: const Key('askodoxCourierTrack'),
              onPressed: () => launchUrl(Uri.parse(trackUrl), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.local_shipping_outlined),
              label: Text(askodoxWords(te, 'ట్రాక్ చేయండి', 'Track it')),
            ),
        ]),
      ),
    );
  }
}
