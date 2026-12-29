import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/pos_repository.dart';
import 'pos_common.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Held bills and quotations (drafts -- not financial records).
class AskodoxPosDraftsScreen extends ConsumerStatefulWidget {
  const AskodoxPosDraftsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPosDraftsScreen> createState() => _AskodoxPosDraftsScreenState();
}

class _AskodoxPosDraftsScreenState extends ConsumerState<AskodoxPosDraftsScreen> {
  late Future<List<AskodoxJson>> _drafts;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(askodoxPosRepositoryProvider).drafts(widget.businessId);
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'పక్కన పెట్టిన బిల్లులు / కొటేషన్లు', 'Held bills / quotations'))),
      body: FutureBuilder<List<AskodoxJson>>(
        future: _drafts,
        builder: (context, snap) {
          if (snap.hasError) return AskodoxPosError(error: snap.error!);
          if (!snap.hasData) return const AskodoxPageLoading();
          if (snap.data!.isEmpty) return Center(child: Text(askodoxWords(te, 'ఏమీ లేవు.', 'Nothing on hold.')));
          return ListView(key: const Key('askodoxPosDrafts'), children: [
            for (final d in snap.data!)
              ListTile(
                key: ValueKey('askodoxPosDraft-${d['id']}'),
                leading: Icon(d['kind'] == 'quotation' ? Icons.request_quote_outlined : Icons.pause_circle_outline),
                title: Text('${d['title']}'),
                subtitle: Text('${d['updated_at']}'.split('.').first.replaceFirst('T', ' ')),
                onTap: () => Navigator.of(context).pop(d),
                trailing: IconButton(tooltip: askodoxIconTip(Icons.delete_outline), 
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await ref.read(askodoxPosRepositoryProvider).deleteDraft(widget.businessId, '${d['id']}');
                    if (mounted) {
                      setState(() {
                        _drafts = ref.read(askodoxPosRepositoryProvider).drafts(widget.businessId);
                      });
                    }
                  },
                ),
              ),
          ]);
        },
      ),
    );
  }
}
