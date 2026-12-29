import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../location/domain/geo_models.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/step_kit.dart';
import 'people_common.dart';
import '../../core/async/within.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Marketplace wave 2B (owner 2026-12-11): the shops directory -- every kind of shop on ASKODOX by kind and area,
/// with how far, open now and the rating. One tap opens the shop's own page.
/// `/shops/directory?kind=<category or sub key>`
class AskodoxShopsDirectoryScreen extends ConsumerStatefulWidget {
  const AskodoxShopsDirectoryScreen({super.key, this.kind = ''});
  final String kind;

  @override
  ConsumerState<AskodoxShopsDirectoryScreen> createState() => _DirState();
}

class _DirState extends ConsumerState<AskodoxShopsDirectoryScreen> {
  List<AskodoxJson> _kinds = const [];
  String _kind = '';
  String _km = '5';
  bool _openNow = false;
  final _q = TextEditingController();
  GeoPoint? _at;
  AskodoxJson? _out;
  Object? _error;
  bool _loading = true;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _kind = widget.kind;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final k = await _repo.directoryKinds();
        if (mounted) setState(() => _kinds = k);
      } catch (_) {}
      _at = await askodoxPeopleLocate(ref);
      await _load();
    });
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    if (!mounted) return;
    final turn = _latest.next(); // another chip tapped meanwhile: only the last question's answer is shown
    setState(() => _loading = true);
    try {
      final out = await _repo.directory({
        if (_kind.isNotEmpty) 'kind': _kind,
        if (_at != null) 'lat': '${_at!.latitude}',
        if (_at != null) 'lng': '${_at!.longitude}',
        'km': _km,
        if (_openNow) 'open_now': 'true',
        if (_q.text.trim().isNotEmpty) 'q': _q.text.trim(),
      });
      if (mounted && _latest.isNow(turn)) {
        setState(() {
          _out = out;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _latest.isNow(turn)) setState(() => _error = e);
    }
    if (mounted && _latest.isNow(turn)) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final shops = askodoxPosList(_out?['shops']);
    return AskodoxStepScaffold(
      key: const Key('askodoxShopsDirectory'),
      title: askodoxWords(te, 'దగ్గర షాపులు', 'Shops near me'),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        TextField(
          key: const Key('askodoxDirSearch'),
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => unawaited(_load()),
          decoration: InputDecoration(
              border: const OutlineInputBorder(), isDense: true, prefixIcon: const Icon(Icons.search_rounded),
              hintText: askodoxWords(te, 'షాప్ పేరు, ఏరియా…', 'Shop name, area…')),
        ),
        const SizedBox(height: 8),
        AskodoxPeopleChips(
          keyPrefix: 'askodoxDirKind',
          options: [('', askodoxWords(te, 'అన్నీ', 'All')), for (final k in _kinds) ('${k['key']}', te ? '${k['te']}' : '${k['en']}')],
          value: _kind,
          onPick: (v) {
            setState(() => _kind = v);
            unawaited(_load());
          },
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: AskodoxPeopleChips(
              keyPrefix: 'askodoxDirKm',
              options: [for (final k in const ['1', '2', '5', '10', '25']) (k, '$k km')],
              value: _km,
              onPick: (v) {
                setState(() => _km = v);
                unawaited(_load());
              },
            ),
          ),
        ]),
        CheckboxListTile(
          key: const Key('askodoxDirOpenNow'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _openNow,
          onChanged: (v) {
            setState(() => _openNow = v ?? false);
            unawaited(_load());
          },
          title: Text(askodoxWords(te, 'ఇప్పుడు తెరిచి ఉన్నవి మాత్రమే', 'Open now only')),
        ),
        if (_at == null && !_loading)
          Text(askodoxWords(te, 'లొకేషన్ లేదు: దూరం చూపించలేను.', 'No location: distances are not shown.'),
              style: TextStyle(color: askodoxStepWarn)),
        if ('${_out?['reply'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('${_out?['reply']}', key: const Key('askodoxDirReply'), style: TextStyle(color: askodoxStepMuted)),
          ),
        if (_error != null && _out == null)
          AskodoxPosError(error: _error!, onRetry: _load)
        else if (_loading && _out == null)
          const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading()),
        for (final s in shops)
          Card(
            key: Key('askodoxDirShop-${s['id']}'),
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(Icons.storefront_rounded, color: askodoxStepInfo),
              title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([
                  askodoxKm(s['distance_km']),
                  for (final n in askodoxPosList(s['kinds']).take(2)) te ? '${n['te']}' : '${n['en']}',
                ].where((x) => x.isNotEmpty).join(' · ')),
                if ('${s['address'] ?? ''}'.isNotEmpty) Text('${s['address']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Wrap(spacing: 6, children: [
                  AskodoxStepPill(s['open_now'] == true ? (askodoxWords(te, 'తెరిచి ఉంది', 'Open now')) : (askodoxWords(te, 'మూసి ఉంది', 'Closed')),
                      kind: s['open_now'] == true ? 'good' : 'grey'),
                  if (s['rating'] != null)
                    AskodoxStepPill('★ ${s['rating']} (${s['ratings']})', kind: 'info'),
                ]),
              ]),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/shops/${s['id']}'),
            ),
          ),
      ]),
    );
  }
}
