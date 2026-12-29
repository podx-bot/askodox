import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_repository.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

/// Bills made without the net (owner 2026-12-18 audit: this card lived only on the old shop dashboard): how many wait
/// to be sent, how many the server refused, and "Send now". Nothing shows while the queue is empty.
class AskodoxPosQueueCard extends ConsumerStatefulWidget {
  const AskodoxPosQueueCard({super.key, required this.businessId, this.padding = EdgeInsets.zero});
  final String businessId;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<AskodoxPosQueueCard> createState() => _AskodoxPosQueueCardState();
}

class _AskodoxPosQueueCardState extends ConsumerState<AskodoxPosQueueCard> {
  int _pending = 0;
  int _rejected = 0;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final items = await ref.read(askodoxPosQueueProvider).pending();
    if (!mounted) return;
    setState(() {
      _pending = items.where((i) => i['status'] == 'pending').length;
      _rejected = items.where((i) => i['status'] == 'rejected').length;
    });
  }

  Future<void> _sync() async {
    final te = askodoxPosTe(context);
    setState(() => _syncing = true);
    final queue = ref.read(askodoxPosQueueProvider);
    final result = await queue.sync();
    try {
      await queue.ensureSeries(widget.businessId);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _pending = result.pending;
      _rejected = result.rejected;
    });
    askodoxPosSnack(context, te ? '${askodoxHowMany(result.sent, 'బిల్లు', 'బిల్లులు')} పంపాం.' : askodoxFill('{0} bills sent.', [result.sent]));
  }

  @override
  Widget build(BuildContext context) {
    if (_pending == 0 && _rejected == 0) return const SizedBox.shrink();
    final te = askodoxPosTe(context);
    return Padding(
      padding: widget.padding,
      child: Card(
        key: const Key('askodoxPosQueue'),
        color: AskodoxLook.raised,
        child: ListTile(
          leading: const Icon(Icons.cloud_off_outlined),
          title: Text(te ? '${askodoxHowMany(_pending, 'బిల్లు', 'బిల్లులు')} పంపాలి' : askodoxFill('{0} bills waiting to send', [_pending])),
          subtitle: _rejected > 0
              ? Text(te ? '$_rejected సర్వర్ తీసుకోలేదు, చూడండి' : askodoxFill('{0} rejected by the server — please check', [_rejected]))
              : null,
          trailing: TextButton(
              key: const Key('askodoxPosQueueSend'),
              onPressed: _syncing ? null : _sync,
              child: Text(askodoxWords(te, 'ఇప్పుడు పంపు', 'Send now'))),
        ),
      ),
    );
  }
}
