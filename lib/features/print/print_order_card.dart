import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart';
import '../steps/presentation/step_kit.dart';
import 'print_logic.dart';
import '../../core/i18n/app_words.dart';

/// Shown once per phone before the first print: the file lands in Downloads, delete it after printing.
const askodoxPrintDownloadsSeenKey = 'askodox.print.downloads.v1';

/// QR print on the shop's Live orders (design 15.10): token, files, pages, options, the money state (never claims
/// money the shop has not confirmed), and the buttons: "ప్రింట్ చేయి" (print ok + claim -> the signed 5-minute PDF
/// link opens in the phone's PDF app / print), "డబ్బు వచ్చింది" (cash / UPI: one bill), "ప్రింట్ అయింది", "ఇచ్చేశాం".
/// A payment-voice match only makes it READY for one tap -- never an automatic print (owner 2026-12-14).
class AskodoxPrintOrderCard extends ConsumerStatefulWidget {
  const AskodoxPrintOrderCard({
    super.key,
    required this.businessId,
    required this.order,
    required this.onChanged,
    this.onOpen,
  });

  final String businessId;
  final AskodoxJson order;
  final Future<void> Function() onChanged;

  /// A new (placed) order: opens the desk's accept / reject sheet.
  final VoidCallback? onOpen;

  @override
  ConsumerState<AskodoxPrintOrderCard> createState() => _PrintOrderCardState();
}

class _PrintOrderCardState extends ConsumerState<AskodoxPrintOrderCard> {
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _id => '${widget.order['id']}';

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      await action();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await widget.onChanged();
  }

  Future<void> _downloadsOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(askodoxPrintDownloadsSeenKey) == true || !mounted) return;
    final te = askodoxPosTe(context);
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        key: const Key('askodoxPrintDownloadsNote'),
        content: Text(askodoxWords(te, 'ఫైల్ మీ ఫోన్ PDF యాప్‌లో తెరుచుకుంటుంది. అక్కడ ప్రింట్ నొక్కండి. ప్రింట్ అయ్యాక Downloads లో ఫైల్ తీసేయండి — అది కస్టమర్‌ది.', 'The file opens in your phone\'s PDF app; print from there. After printing, delete it from Downloads -- it is the customer\'s.')),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'సరే', 'OK')))],
      ),
    );
    await prefs.setBool(askodoxPrintDownloadsSeenKey, true);
  }

  Future<void> _openLink(AskodoxJson link) async {
    final path = '${link['url'] ?? ''}';
    if (path.isEmpty) return;
    final base = ref.read(appConfigProvider).apiBaseUrl;
    final uri = base == null ? Uri.parse(path) : base.resolve(path);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  /// "ప్రింట్ చేయి": money not in yet on a pay-first order = the shop's own risk, asked once.
  Future<void> _print(AskodoxJson p) async {
    final te = askodoxPosTe(context);
    if (p['ready_to_print'] != true && p['pay_mode'] != 'counter') {
      final sure = await askodoxAskYesNoStop(context,
          keyPrefix: 'askodoxPrintRisk',
          text: askodoxWords(te, 'డబ్బు ఇంకా రాలేదు. అయినా ప్రింట్ చేయాలా?', 'The money is not in yet. Print anyway?'),
          yesLabel: askodoxWords(te, 'ప్రింట్ చేయి', 'Print'),
          editLabel: askodoxWords(te, 'డబ్బు వచ్చింది', 'Money came'),
          noLabel: askodoxWords(te, 'వద్దు', 'No'));
      // The money did come -> mark how it came.
      if (sure == 'edit' && mounted) {
        await _money();
        return;
      }
      if (sure != 'yes' || !mounted) return;
    }
    await _downloadsOnce();
    if (!mounted) return;
    AskodoxJson? link;
    await _run(() async {
      if (p['ready_to_print'] != true) await _repo.printOk(widget.businessId, _id);
      final out = await _repo.printClaim(widget.businessId, _id);
      final files = askodoxPosList(p['files']);
      if (files.isEmpty || !files.every((f) => f['kind'] == 'other')) link = askodoxPosMap(out['link']);
    });
    // The PDF app opens after the claim is saved (never holds the card busy while the other app is open).
    if (link != null) unawaited(_openLink(link!));
  }

  Future<void> _again({String fileId = ''}) async {
    AskodoxJson? link;
    await _run(() async => link = await _repo.printLink(widget.businessId, _id, fileId: fileId));
    if (link != null) unawaited(_openLink(link!));
  }

  Future<void> _money() async {
    final te = askodoxPosTe(context);
    final method = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxPaise(askodoxPosInt(askodoxPosMap(widget.order['print'])['total_paise'])),
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
            Text(askodoxWords(te, 'ఎలా వచ్చింది? (మీ ఖాతాలో చూసి నొక్కండి)', 'How did it come? (check your account first)'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: Key('askodoxPrintMoneyCash-$_id'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: () => Navigator.pop(ctx, 'cash'),
              icon: const Icon(Icons.payments_outlined),
              label: Text(askodoxWords(te, 'క్యాష్', 'Cash')),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: Key('askodoxPrintMoneyUpi-$_id'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
              onPressed: () => Navigator.pop(ctx, 'upi'),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('UPI'),
            ),
          ]),
        ),
      ),
    );
    if (method == null || !mounted) return;
    await _run(() async => _repo.printMoney(widget.businessId, _id, method));
  }

  Widget _button(String key, String label, VoidCallback? onTap, {bool filled = false, IconData? icon}) {
    final style = filled
        ? FilledButton.styleFrom(minimumSize: const Size(120, 50))
        : OutlinedButton.styleFrom(minimumSize: const Size(120, 50));
    final child = Text(label, style: const TextStyle(fontWeight: FontWeight.w800));
    if (filled) {
      return icon == null
          ? FilledButton(key: Key(key), style: style, onPressed: onTap, child: child)
          : FilledButton.icon(key: Key(key), style: style, onPressed: onTap, icon: Icon(icon), label: child);
    }
    return OutlinedButton(key: Key(key), style: style, onPressed: onTap, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final o = widget.order;
    final p = askodoxPosMap(o['print']);
    final stage = '${o['stage'] ?? ''}';
    final state = '${p['state'] ?? ''}';
    final token = '${p['token'] ?? o['token'] ?? ''}';
    final files = askodoxPosList(p['files']);
    final busy = _busy;
    final placed = stage == 'placed';
    final money = askodoxPrintMoneyLine(p, te);
    return Container(
      key: Key('askodoxPrintCard-$_id'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AskodoxLook.sheet,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p['ready_to_print'] == true && state != 'printed' ? askodoxStepGreen : askodoxStepLine, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Text('🖨 ', style: TextStyle(fontSize: 22)),
          Expanded(
            child: Text('${askodoxWords(te, 'టోకెన్', 'Token')} $token${'${o['customer_name'] ?? ''}'.isEmpty ? '' : ' · ${o['customer_name']}'}',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          ),
          Text(askodoxPaise(askodoxPosInt(p['total_paise'])), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        ]),
        Text('${p['summary'] ?? ''}', style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        for (final f in files)
          Text('📄 ${f['name']} · ${askodoxPrintFileLine(f, te)}${f['gone'] == true ? (askodoxWords(te, ' · తీసేశాం', ' · removed')) : ''}',
              maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text(money,
            key: Key('askodoxPrintMoneyLine-$_id'),
            style: TextStyle(
                fontWeight: FontWeight.w800, color: p['billed'] == true ? askodoxStepDone : askodoxStepWarn)),
        if (state == 'printing')
          Text(askodoxWords(te, 'ప్రింట్ అయ్యాక Downloads లో ఫైల్ తీసేయండి', 'Delete the file from Downloads after printing'),
              style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (placed && widget.onOpen != null)
            _button('askodoxPrintOpen-$_id', askodoxWords(te, 'చూసి ఒప్పుకో', 'See and accept'), busy ? null : widget.onOpen, filled: true),
          if (stage == 'accepted' && p['sent'] != true)
            _button('askodoxPrintClaim-$_id', askodoxWords(te, 'ప్రింట్ చేయి', 'Print'), busy ? null : () => unawaited(_print(p)),
                filled: true, icon: Icons.print_rounded),
          if (state == 'printing' || (p['sent'] == true && stage == 'preparing')) ...[
            if (!files.every((f) => f['kind'] == 'other'))
              _button('askodoxPrintAgain-$_id', askodoxWords(te, 'మళ్ళీ తెరువు', 'Open again'), busy ? null : () => unawaited(_again())),
            _button('askodoxPrintPrinted-$_id', askodoxWords(te, 'ప్రింట్ అయింది', 'Printed'), busy ? null : () => unawaited(_run(() async {
                  await _repo.printPrinted(widget.businessId, _id);
                })),
                filled: true),
          ],
          if (p['sent'] == true && stage == 'preparing')
            for (final f in files.where((f) => f['kind'] == 'other' && f['gone'] != true))
              _button('askodoxPrintFileOpen-${f['fid']}', '📄 ${f['name']}', busy ? null : () => unawaited(_again(fileId: '${f['fid']}'))),
          if (p['billed'] != true && !const ['placed', 'rejected', 'cancelled', 'done'].contains(stage))
            _button('askodoxPrintMoney-$_id', askodoxWords(te, 'డబ్బు వచ్చింది', 'Money in'), busy ? null : () => unawaited(_money())),
          if (stage == 'ready')
            _button('askodoxPrintHanded-$_id', askodoxWords(te, 'ఇచ్చేశాం', 'Handed over'), busy ? null : () => unawaited(_run(() async {
                  await _repo.deskAdvance(widget.businessId, _id, 'handed');
                }))),
        ]),
      ]),
    );
  }
}
