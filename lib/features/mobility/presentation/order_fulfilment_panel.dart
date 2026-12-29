import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../shared/widgets/open_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../location/presentation/map_pin_picker.dart';
import '../data/mobility_repository.dart';
import '../../../core/i18n/app_words.dart';

/// Who delivers this order and where the delivery is -- shown next to the
/// order's own status, never mixed with it (a seller accepting the order is
/// not a delivery confirmation).
class AskodoxFulfilmentPanel extends ConsumerStatefulWidget {
  const AskodoxFulfilmentPanel({super.key, required this.orderId, required this.te, this.seller = false});
  final String orderId;
  final bool te;

  /// The seller chooses (the pickup is then where they stand); for the buyer the pickup is somebody else's place.
  final bool seller;

  @override
  ConsumerState<AskodoxFulfilmentPanel> createState() => _AskodoxFulfilmentPanelState();
}

class _AskodoxFulfilmentPanelState extends ConsumerState<AskodoxFulfilmentPanel> {
  OrderFulfilment? _value;
  String? _error;
  bool _busy = false;

  String t(String en, String te) => widget.te ? te : askodoxInWords(en);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ref.read(mobilityRepositoryProvider).fulfilment(widget.orderId);
    if (mounted) setState(() => _value = r.data);
  }

  Future<void> _choose(String mode) async {
    Map<String, Object?>? pickup;
    Map<String, Object?>? drop;
    if (mode == 'ASKODOX_NETWORK_DRIVER') {
      final a = await AskodoxMapPinPicker.open(context, title: t('Pickup point', 'పికప్ ఎక్కడ?'), here: widget.seller);
      if (a == null || !mounted) return;
      final b = await AskodoxMapPinPicker.open(context, title: t('Drop point', 'డ్రాప్ ఎక్కడ?'));
      if (b == null || !mounted) return;
      pickup = {'label': a.label, 'latitude': a.latitude, 'longitude': a.longitude};
      drop = {'label': b.label, 'latitude': b.latitude, 'longitude': b.longitude};
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref.read(mobilityRepositoryProvider).setFulfilment(widget.orderId, mode, pickup: pickup, drop: drop);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.ok) _value = r.data;
      _error = r.ok ? null : r.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = _value;
    if (v == null) return const SizedBox.shrink();
    final closed = const {'CANCELLED', 'REJECTED', 'CLOSED'}.contains(v.commerceStatus.toUpperCase());
    return Padding(
      key: ValueKey('askodoxFulfilment-${widget.orderId}'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.local_shipping_outlined, size: 18),
          const SizedBox(width: 6),
          Expanded(
              child: Text('${t('Delivery', 'డెలివరీ')}: ${askodoxFulfilmentLabel(v.responsibility, widget.te)}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
        ]),
        // Owner 2026-12-18: who delivers was inside a "Change" menu -- every choice is in view now, one tap.
        if (!closed)
          AskodoxOpenActions(key: ValueKey('askodoxFulfilmentChoose-${widget.orderId}'), padding: const EdgeInsets.only(top: 4, bottom: 2), [
            for (final m in askodoxFulfilmentModes)
              AskodoxOpenAction(askodoxFulfilmentLabel(m, widget.te), _busy ? null : () => _choose(m),
                  key: ValueKey('askodoxFulfilmentMode-${widget.orderId}-$m'), selected: m == v.responsibility),
          ]),
        Text(askodoxDeliveryStatusLabel(v.deliveryStatus, widget.te),
            key: ValueKey('askodoxDeliveryStatus-${widget.orderId}'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF4E3C2A)))),
        if (v.jobStage.isNotEmpty) Text(v.jobStage, style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F)))),
        if (_error != null) Text(_error!, style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFCF2F17)))),
      ]),
    );
  }
}
