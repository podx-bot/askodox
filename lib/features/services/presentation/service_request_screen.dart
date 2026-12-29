import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../location/application/location_controller.dart';
import '../../pos/data/pos_repository.dart';
import 'service_card.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// `/services/request/:id` -- where a push about one recharge / bill request opens (the same card as in the chat).
class AskodoxServiceRequestScreen extends ConsumerStatefulWidget {
  const AskodoxServiceRequestScreen({super.key, required this.requestId});

  final String requestId;

  @override
  ConsumerState<AskodoxServiceRequestScreen> createState() => _ServiceRequestState();
}

class _ServiceRequestState extends ConsumerState<AskodoxServiceRequestScreen> {
  Map<String, Object?>? _card;
  bool _failed = false;

  bool get te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).serviceFlow('card', requestId: widget.requestId, te: te);
      if (mounted) setState(() => _card = out['card'] is Map ? Map<String, Object?>.from(out['card'] as Map) : null);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = ref.watch(locationControllerProvider);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'రీఛార్జ్ / బిల్', 'Recharge / bill'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_failed) Text(askodoxWords(te, 'దొరకలేదు', 'Not found')),
        if (_card == null && !_failed) const AskodoxPageLoading(),
        if (_card != null)
          AskodoxServiceCard(
            card: _card!,
            te: te,
            location: place.hasPlace ? (lat: place.centre.latitude, lon: place.centre.longitude) : null,
            onAction: (action, data) => ref
                .read(askodoxPosRepositoryProvider)
                .serviceFlow(action, requestId: widget.requestId, data: data, te: te),
          ),
      ]),
    );
  }
}
