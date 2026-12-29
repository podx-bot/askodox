import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../services/media_picker.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../../config/theme/askodox_look.dart';
import '../privacy/domain/data_notes.dart';
import '../steps/presentation/step_kit.dart';
import 'print_logic.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// QR print, the customer's page `/order-desk/print?code=` / `?slug=` (owner 2026-12-13, design
/// docs/designs/qr-print section 15.10): 1 the files (any file, the paper scanner or photos; one file per upload) ->
/// 2 how (per file: B&W / colour, one / both sides, size, copies, pages; "are you in the shop?") -> 3 the ONE total the
/// server worked out + Send. The order then lives on the order track page (token, pay box, "కట్టాను"). The money goes
/// straight to the shop's own UPI; ASKODOX never holds it.
class AskodoxPrintOrderScreen extends ConsumerStatefulWidget {
  const AskodoxPrintOrderScreen({super.key, this.code = '', this.slug = ''});

  /// The shop's order QR text (`ASKODOX-ORDER:biz_...`).
  final String code;

  /// The shop link name (`askodox.com/s/<slug>/print`).
  final String slug;

  @override
  ConsumerState<AskodoxPrintOrderScreen> createState() => _PrintOrderState();
}

class _PrintOrderState extends ConsumerState<AskodoxPrintOrderScreen> {
  AskodoxJson? _info;
  Object? _error;
  bool _loading = true;
  int _step = 1;
  String _draft = '';
  final _files = <AskodoxPrintChoice>[];
  final _ranges = <String, TextEditingController>{};
  final _told = <String, TextEditingController>{};
  bool? _here;
  AskodoxJson? _quote;
  bool _busy = false;
  int _uploading = 0;
  String _txn = askodoxNewTxnId();
  final _search = TextEditingController();
  List<AskodoxJson> _shops = const [];
  Timer? _searchTimer;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _biz => '${_info?['business_id'] ?? ''}';
  AskodoxPrintRates get _rates => AskodoxPrintRates(askodoxPosList(_info?['rates']));

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _search.dispose();
    for (final c in [..._ranges.values, ..._told.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load({String? businessId}) async {
    final biz = businessId ?? askodoxPrintShopOfCode(widget.code);
    if (biz.isEmpty && widget.slug.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final info = biz.isNotEmpty ? await _repo.printInfo(biz) : await _repo.printInfoBySlug(widget.slug);
      if (!mounted) return;
      setState(() {
        _info = info;
        _error = null;
        _loading = false;
      });
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (businessId != null) {
        setState(() => _loading = false);
        askodoxPosSnack(context, askodoxWords(_te, 'ఈ షాప్ ఇంకా ప్రింట్ ఆర్డర్లు తీసుకోదు.', 'This shop does not take print orders yet.'));
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _findShops(String q) {
    _searchTimer?.cancel();
    if (q.trim().length < 2) {
      setState(() => _shops = const []);
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final found = await _repo.deskShops(q.trim());
        if (mounted) setState(() => _shops = found);
      } catch (_) {}
    });
  }

  // ------------------------------------------------------------------ step 1: the files
  Future<void> _pick(String source) async {
    final te = _te;
    // What is printed keeps every point it has; the print shop takes files of 25 MB.
    final picked = await ref.read(askodoxMediaPickerProvider).pickWithin(source, paper: 25 << 20, asItIs: true);
    if (picked.isEmpty || !mounted) return;
    final limit = askodoxPosInt(askodoxPosMap(_info?['limits'])['files']);
    for (final a in picked) {
      if (limit > 0 && _files.length >= limit) {
        askodoxPosSnack(context, te ? 'ఒక ఆర్డర్‌కి $limit ఫైళ్ళు మాత్రమే.' : askodoxFill('Only {0} files in one order.', [limit]));
        break;
      }
      setState(() => _uploading++);
      try {
        final up = await _repo.printUpload(_biz, a.bytes, a.name, draft: _draft);
        final token = '${up['token']}';
        if (_draft.isEmpty) {
          final f = await _repo.printFile(_biz, token);
          _draft = '${f['draft'] ?? ''}';
        }
        if (!mounted) return;
        final choice = _newChoice(token, a.name, '${up['kind']}', askodoxPosInt(up['pages']));
        setState(() {
          _files.add(choice);
          _quote = null;
        });
      } on AskodoxPosException catch (e) {
        if (mounted) askodoxPosSnack(context, e.message(te));
      } finally {
        if (mounted) setState(() => _uploading--);
      }
    }
  }

  AskodoxPrintChoice _newChoice(String token, String name, String kind, int pages) {
    final rates = _rates;
    final colour = rates.colours.contains('bw') || rates.colours.isEmpty ? 'bw' : rates.colours.first;
    final sizes = rates.sizes;
    var size = sizes.contains('A4') || sizes.isEmpty ? 'A4' : sizes.first;
    if (kind == 'image' && rates.has(colour, 1, '4x6')) size = '4x6';
    final choice = AskodoxPrintChoice(token: token, name: name, kind: kind, pages: pages, colour: colour, size: size);
    if (_files.isNotEmpty && kind != 'image') askodoxPrintFollowFirst(_files.first, choice, rates);
    _ranges[token] = TextEditingController();
    _told[token] = TextEditingController();
    return choice;
  }

  void _drop(AskodoxPrintChoice f) => setState(() {
        _files.remove(f);
        _quote = null;
      });

  /// కాదు · ఫైళ్ళు తీసేయి: the unsent files go from ASKODOX at once (owner 2026-12-20: no ఆపు; the key stays).
  Future<void> _stop() async {
    if (_draft.isNotEmpty && _biz.isNotEmpty) {
      try {
        await _repo.printDropDraft(_biz, _draft);
      } catch (_) {}
    }
    if (!mounted) return;
    askodoxPosSnack(context, askodoxWords(_te, 'ఫైళ్ళు తీసేశాం.', 'Your files are removed.'));
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/');
    }
  }

  // ------------------------------------------------------------------ step 2 -> 3: the one total
  Future<void> _askQuote() async {
    final te = _te;
    if (_here == null) {
      askodoxPosSnack(context, askodoxWords(te, 'ముందు చెప్పండి: మీరు షాప్‌లో ఉన్నారా?', 'First say: are you in the shop?'));
      return;
    }
    for (final f in _files) {
      f.range = _ranges[f.token]?.text ?? '';
      f.toldPages = int.tryParse(_told[f.token]?.text.trim() ?? '') ?? 0;
      if (f.other && f.toldPages <= 0) {
        askodoxPosSnack(context, te ? '"${f.name}" లో ఎన్ని పేజీలు? రాయండి.' : askodoxFill('How many pages in "{0}"?', [f.name]));
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final q = await _repo.printQuote(_biz, askodoxPrintBlock(_draft, _files, here: _here));
      if (!mounted) return;
      setState(() {
        _quote = q;
        _step = 3;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final te = _te;
    final q = _quote;
    if (q == null) return;
    setState(() => _busy = true);
    try {
      final order = await _repo.deskPlace({
        'code': '${_info?['code'] ?? ''}',
        'print': askodoxPrintBlock(_draft, _files, here: _here, seenTotal: askodoxPosInt(q['total_paise'])),
        'kind': 'takeaway',
        'client_txn_id': _txn,
      });
      if (mounted) context.pushReplacement('/order-desk/track/${order['id']}');
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.code == 'total_changed' && e.extra['total_paise'] != null) {
        setState(() => _quote = {...q, 'total_paise': e.extra['total_paise']});
        askodoxPosSnack(context, askodoxWords(te, 'మొత్తం మారింది. కొత్త మొత్తం చూసి మళ్ళీ పంపండి.', 'The total changed. See the new total and send again.'));
      } else {
        askodoxPosSnack(context, e.message(te));
        if (e.retryable) return;
        _txn = askodoxNewTxnId();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ pieces
  Widget _fileRow(int i, AskodoxPrintChoice f, bool te) => AskodoxStepPersonRow(
        key: Key('askodoxPrintFile-$i'),
        name: f.name,
        sub: f.other
            ? (askodoxWords(te, 'పేజీలు షాప్‌లో లెక్కిస్తారు · కౌంటర్‌లో కట్టాలి', 'Pages counted at the shop · pay at the counter'))
            : (te ? '${f.pages} పేజీలు' : askodoxFill('{0} pages', [f.pages])),
        amount: '',
        onTap: () {},
        action: TextButton(
          key: Key('askodoxPrintFileDrop-$i'),
          onPressed: () => _drop(f),
          child: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
        ),
      );

  Widget _chips<T>(List<(T, String)> options, T value, ValueChanged<T> onPick, String keyPrefix) => Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final (v, label) in options)
            ChoiceChip(
              key: Key('$keyPrefix-$v'),
              label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              selected: v == value,
              onSelected: (_) => setState(() {
                onPick(v);
                _quote = null;
              }),
            ),
        ],
      );

  Widget _howCard(int i, AskodoxPrintChoice f, bool te) {
    final rates = _rates;
    return Container(
      key: Key('askodoxPrintHow-$i'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: askodoxStepLine, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: askodoxStepInk)),
        const SizedBox(height: 6),
        if (rates.colours.length > 1)
          _chips<String>([('bw', 'B&W'), ('colour', askodoxWords(te, 'కలర్', 'Colour'))], f.colour, (v) => f.colour = v,
              'askodoxPrintColour-$i'),
        if (rates.sides.length > 1)
          _chips<int>([(1, askodoxWords(te, 'ఒక వైపు', 'One side')), (2, askodoxWords(te, 'రెండు వైపులా', 'Both sides'))], f.sides,
              (v) => f.sides = v, 'askodoxPrintSides-$i'),
        if (rates.sizes.length > 1)
          _chips<String>([for (final s in rates.sizes) (s, s)], f.size, (v) => f.size = v, 'askodoxPrintSize-$i'),
        if (!rates.has(f.colour, f.sides, f.size))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(askodoxWords(te, 'ఈ రకం ఈ షాప్‌లో లేదు · వేరేది ఎంచుకోండి', 'This shop does not print this kind · pick another'),
                style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: 6),
        Row(children: [
          Text(askodoxWords(te, 'కాపీలు', 'Copies'), style: TextStyle(fontWeight: FontWeight.w700, color: askodoxStepMuted)),
          const SizedBox(width: 8),
          TextButton(
            key: Key('askodoxPrintLess-$i'),
            onPressed: f.copies > 1
                ? () => setState(() {
                      f.copies--;
                      _quote = null;
                    })
                : null,
            child: const Text('−', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          ),
          Text('${f.copies}', key: Key('askodoxPrintCopies-$i'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          TextButton(
            key: Key('askodoxPrintMore-$i'),
            onPressed: f.copies < (askodoxPosInt(askodoxPosMap(_info?['limits'])['copies']).clamp(1, 999))
                ? () => setState(() {
                      f.copies++;
                      _quote = null;
                    })
                : null,
            child: const Text('+', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          ),
        ]),
        if (f.other)
          TextField(
            key: Key('askodoxPrintPages-$i'),
            controller: _told[f.token],
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _quote = null),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              labelText: askodoxWords(te, 'ఈ ఫైల్‌లో ఎన్ని పేజీలు?', 'How many pages in this file?'),
            ),
          )
        else if (f.pages > 1)
          TextField(
            key: Key('askodoxPrintRange-$i'),
            controller: _ranges[f.token],
            onChanged: (_) => setState(() => _quote = null),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              labelText: askodoxWords(te, 'ఏ పేజీలు? (ఖాళీ = అన్నీ)', 'Which pages? (blank = all)'),
              hintText: askodoxWords(te, 'ఉదా: 1-3, 5', 'e.g. 1-3, 5'),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final info = _info;
    final shopName = '${info?['name'] ?? ''}';
    final title = askodoxWords(te, 'ప్రింట్ చేయించు', 'Get it printed');
    final more = [
      if (_files.isNotEmpty)
        AskodoxStepMore('askodoxPrintStop', askodoxWords(te, 'కాదు · ఫైళ్ళు తీసేయి', 'No · remove my files'), Icons.close_rounded,
            () => unawaited(_stop())),
    ];
    if (_loading) return AskodoxStepScaffold(title: title, body: const AskodoxPageLoading());
    if (_error != null) {
      return AskodoxStepScaffold(
        title: title,
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
              askodoxWords(te, 'ఈ షాప్ ఇప్పుడు ప్రింట్ ఆర్డర్లు తీసుకోవడం లేదు. షాప్‌కి వెళ్ళి ఇవ్వండి.', 'This shop is not taking print orders right now. Please give it at the shop.'),
              key: const Key('askodoxPrintNoShop'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16)),
        ),
      );
    }
    if (info == null) return _chooseShop(te, title);
    final closed = info['open'] == false;
    return switch (_step) {
      1 => AskodoxStepScaffold(
          key: const Key('askodoxPrintOrder'),
          title: title,
          sub: shopName,
          step: 1,
          question: askodoxWords(te, 'ఏ ఫైల్ ప్రింట్ చేయాలి?', 'Which file to print?'),
          hint: askodoxWords(te, 'PDF, ఫోటో, Word / Excel ఫైల్ · పేపర్ అయితే స్కాన్ చేయండి', 'PDF, photo, Word / Excel · scan a paper'),
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            if (closed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AskodoxStepPill(askodoxWords(te, 'షాప్ ఇప్పుడు మూసి ఉంది', 'The shop is closed now'), kind: 'warn'),
              ),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                key: const Key('askodoxPrintPickFile'),
                style: FilledButton.styleFrom(minimumSize: const Size(150, 54)),
                onPressed: _uploading > 0 ? null : () => unawaited(_pick('files')),
                icon: const Icon(Icons.attach_file_rounded),
                label: Text(askodoxWords(te, 'ఫైల్ ఎంచుకో', 'Choose a file')),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxPrintScan'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(150, 54)),
                onPressed: _uploading > 0 ? null : () => unawaited(_pick('scan')),
                icon: const Icon(Icons.photo_camera_rounded),
                label: Text(askodoxWords(te, 'పేపర్ స్కాన్', 'Scan a paper')),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxPrintPhotos'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(150, 54)),
                onPressed: _uploading > 0 ? null : () => unawaited(_pick('photos')),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(askodoxWords(te, 'ఫోటోలు', 'Photos')),
              ),
            ]),
            const AskodoxDataNote('print_files'),
            if (_uploading > 0)
              const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
            const SizedBox(height: 8),
            for (var i = 0; i < _files.length; i++) _fileRow(i, _files[i], te),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintNext'),
            label: askodoxWords(te, 'తర్వాత · ఎలా ప్రింట్', 'Next · how to print'),
            onPressed: _files.isEmpty || _uploading > 0 ? null : () => setState(() => _step = 2),
          ),
        ),
      2 => AskodoxStepScaffold(
          key: const Key('askodoxPrintOrder'),
          title: title,
          sub: shopName,
          step: 2,
          question: askodoxWords(te, 'ఎలా ప్రింట్ చేయాలి?', 'How to print it?'),
          onBack: () => setState(() => _step = 1),
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            for (var i = 0; i < _files.length; i++) _howCard(i, _files[i], te),
            const SizedBox(height: 4),
            Text(askodoxWords(te, 'మీరు షాప్‌లో ఉన్నారా?', 'Are you in the shop?'),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 6),
            _chips<String>([
              ('yes', askodoxWords(te, 'అవును · ప్రింట్ అయ్యాక కౌంటర్‌లో కడతా', 'Yes · I will pay at the counter after printing')),
              ('no', askodoxWords(te, 'కాదు · ఇప్పుడే UPI లో కడతా', 'No · I will pay now by UPI')),
            ], _here == null ? '' : (_here! ? 'yes' : 'no'), (v) => _here = v == 'yes', 'askodoxPrintHere'),
            if (_files.any((f) => f.other))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(askodoxWords(te, 'Word / Excel ఫైళ్ళు: డబ్బు కౌంటర్‌లోనే.', 'Word / Excel files: pay at the counter.'),
                    style: TextStyle(color: askodoxStepMuted)),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintQuote'),
            label: askodoxWords(te, 'మొత్తం చూడు', 'See the total'),
            busy: _busy,
            onPressed: _busy ? null : () => unawaited(_askQuote()),
          ),
        ),
      _ => AskodoxStepScaffold(
          key: const Key('askodoxPrintOrder'),
          title: title,
          sub: shopName,
          step: 3,
          question: askodoxWords(te, 'పంపాలా?', 'Send it?'),
          onBack: () => setState(() => _step = 2),
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            AskodoxStepBigNumber(askodoxPaise(askodoxPosInt(_quote?['total_paise'])),
                key: const Key('askodoxPrintTotal'), label: askodoxWords(te, 'మొత్తం (షాప్ రేట్లతో)', 'Total (the shop\'s rates)')),
            const SizedBox(height: 6),
            Text('${_quote?['summary'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 10),
            for (final l in askodoxPosList(_quote?['lines']))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${l['qty']} × ${l['name']}')),
                  Text(askodoxPaise(askodoxPosInt(l['line_total_paise'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
            const SizedBox(height: 10),
            AskodoxStepPill(
                '${_quote?['pay']}' == 'counter'
                    ? (askodoxWords(te, 'ప్రింట్ అయ్యాక కౌంటర్‌లో కట్టండి', 'Pay at the counter after printing'))
                    : (askodoxWords(te, 'షాప్ తీసుకోగానే షాప్ UPI కి కట్టండి', 'Pay the shop\'s own UPI once it accepts')),
                kind: 'info'),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintSend'),
            label: askodoxWords(te, 'పంపు', 'Send'),
            icon: Icons.send_rounded,
            busy: _busy,
            onPressed: _busy ? null : () => unawaited(_send()),
          ),
        ),
    };
  }

  /// No QR / link: find the shop by name, or scan its QR.
  Widget _chooseShop(bool te, String title) => AskodoxStepScaffold(
        key: const Key('askodoxPrintChooseShop'),
        title: title,
        question: askodoxWords(te, 'ఏ షాప్‌లో ప్రింట్?', 'Which shop prints it?'),
        hint: askodoxWords(te, 'షాప్ పేరు రాయండి, లేదా షాప్ QR స్కాన్ చేయండి', 'Type the shop name, or scan the shop QR'),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          AskodoxStepSearch(
            fieldKey: const Key('askodoxPrintShopSearch'),
            controller: _search,
            hint: askodoxWords(te, 'షాప్ పేరు', 'Shop name'),
            onChanged: _findShops,
          ),
          const SizedBox(height: 10),
          for (final s in _shops)
            AskodoxStepPersonRow(
              key: Key('askodoxPrintShop-${s['id']}'),
              name: '${s['name']}',
              sub: '${s['address'] ?? ''}',
              amount: '›',
              amountColor: askodoxStepInk,
              onTap: () => unawaited(_load(businessId: '${s['id']}')),
            ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPrintScanQr'),
          label: askodoxWords(te, 'షాప్ QR స్కాన్', 'Scan the shop QR'),
          icon: Icons.qr_code_2_rounded,
          outline: true,
          onPressed: () => context.push('/order-desk/enter'),
        ),
      );
}
