import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider;
import 'paymail_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// ASKODOX payment mail (owner 2026-12-08, approved canvas screens 5-8), inside నా ఫోన్ పేమెంట్లు:
///  5. my random ASKODOX mail address + why  -> అవును / సరిచెయ్యి (pick the banks first) / కాదు (not now)
///  6. my banks (found from my own payment rows) + Gmail forward -> అవును / సరిచెయ్యి (all banks) / కాదు (back)
///  7. the Gmail forward, one step at a time, spoken; step 3 = "this Gmail wants to send bank mails" -> అవును /
///     వేరే Gmail (add the address again from the right one) / వద్దు (API 'no')
///     (ASKODOX presses Google's Confirm itself; the code shows only if that failed); step 4 = bank-only filter words;
///     the other steps: done, next / back (the step before) / later (nothing lost)
///  8. bank mails that reached ASKODOX (real = "ASKODOX mail ✓"), fakes: block it / it is my bank (change the
///     banks) / no (do not block)
/// Owner 2026-12-20: no ఆపు. Turning payment mail off for good is its own switch ("పూర్తిగా ముగించు").
/// No "change e-mail at the bank" option (owner 2026-12-08).
class AskodoxPayMailScreen extends ConsumerStatefulWidget {
  const AskodoxPayMailScreen({super.key, this.step = 0, this.fake = ''});

  /// 0 = decide by the server state; 3 = open the Gmail guide at its step 3 (from the "your yes" notice).
  final int step;

  /// A fake mail to show first (from the "this mail looks fake" notice).
  final String fake;

  @override
  ConsumerState<AskodoxPayMailScreen> createState() => _PayMailState();
}

class _PayMailState extends ConsumerState<AskodoxPayMailScreen> {
  Map<String, Object?>? _status;
  List<AskodoxPayMailBank> _banks = const [];
  List<String> _found = const [];
  final Set<String> _chosen = {};
  String _screen = 'address'; // address | banks | guide | history | stopped
  int _guideStep = 1;
  bool _busy = false;
  bool _failed = false;
  bool _showAllBanks = false;
  String _filter = '';
  AskodoxWhileInFront? _poll;
  final Set<String> _blocked = {};
  final Set<String> _kept = {};

  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return code == 'hi' || code == 'en' ? code : (code == 'te' ? 'te' : 'en');
  }

  String w(String key) => askodoxPayMailWord(key, _lang);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _poll?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(askodoxSignedApiProvider);
    try {
      final out = await api.get<Map<String, Object?>>('/api/me/paymail');
      final banks = await api.get<Map<String, Object?>>('/api/me/paymail/banks');
      if (!mounted) return;
      if (out is! ApiSuccess<Map<String, Object?>>) {
        setState(() => _failed = true);
        return;
      }
      final list = banks is ApiSuccess<Map<String, Object?>>
          ? [for (final b in (banks.data['banks'] as List? ?? const [])) AskodoxPayMailBank.fromJson(b)].whereType<AskodoxPayMailBank>().toList()
          : <AskodoxPayMailBank>[];
      var rows = <Map<String, Object?>>[];
      try {
        rows = [for (final e in await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents()) Map<String, Object?>.from(e)];
      } catch (_) {}
      final found = askodoxBanksFromHistory(rows, list);
      setState(() {
        _status = out.data;
        _banks = list;
        _found = found;
        if (_chosen.isEmpty) _chosen.addAll(found);
        _failed = false;
        final fwd = (out.data['forwarding'] as Map?)?['state'] ?? 'none';
        if (widget.fake.isNotEmpty || (out.data['address'] != null && fwd == 'confirmed' && widget.step == 0)) {
          _screen = 'history';
        } else if (widget.step == 3 || fwd == 'asked' || fwd == 'code_waiting') {
          _screen = 'guide';
          _guideStep = 3;
        }
      });
      unawaited(_takeWaiting());
      if (_screen == 'guide') _startPoll();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Money mails the push did not bring (phone was off): the phone takes them now and matches them like any SMS.
  Future<void> _takeWaiting() async {
    try {
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/paymail/waiting');
      if (out is! ApiSuccess<Map<String, Object?>>) return;
      for (final id in (out.data['ids'] as List? ?? const [])) {
        await ref.read(askodoxPaymentAlertsBridgeProvider).takeMail('$id');
      }
    } catch (_) {}
  }

  void _startPoll() {
    _poll?.stop();
    _poll = AskodoxWhileInFront(const Duration(seconds: 4), () async {
      if (!mounted || _screen != 'guide' || _guideStep != 3) return;
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/paymail');
      if (out is ApiSuccess<Map<String, Object?>> && mounted) setState(() => _status = out.data);
    }, page: this)..start();
  }

  Future<void> _say(String text) async {
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _lang);
    } catch (_) {}
  }

  String get _address => '${_status?['address'] ?? ''}';
  Map get _fwd => (_status?['forwarding'] as Map?) ?? const {};

  Future<void> _makeAddress({bool regenerate = false}) async {
    setState(() => _busy = true);
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/paymail', body: {'regenerate': regenerate});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (out is ApiSuccess<Map<String, Object?>>) _status = out.data;
    });
  }

  Future<void> _stop() async {
    askodoxHushGuide();
    await ref.read(askodoxSignedApiProvider).delete<Map<String, Object?>>('/api/me/paymail');
    if (!mounted) return;
    setState(() {
      _status = {...?_status, 'address': null};
      _screen = 'stopped';
    });
    unawaited(_say(w('stopTitle')));
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(w('copied')), duration: const Duration(seconds: 1)));
  }

  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _toGuide() async {
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/paymail/filter', body: {'banks': _chosen.toList()});
    if (!mounted) return;
    setState(() {
      if (out is ApiSuccess<Map<String, Object?>>) _filter = '${out.data['query'] ?? ''}';
      _screen = 'guide';
      // Back from "change banks" after Gmail already forwards: only the new filter words are left.
      _guideStep = _fwd['state'] == 'confirmed' ? 4 : 1;
    });
    unawaited(_say(askodoxPayMailSteps(_lang)[_guideStep - 1]));
  }

  Future<void> _guideAction() async {
    switch (_guideStep) {
      case 1:
        await _open(askodoxGmailForwardingUrl);
      case 2:
        await _copy(_address);
      case 4:
        await _copy(_filter);
        await _open(askodoxGmailFiltersUrl);
    }
  }

  void _nextStep() {
    if (_guideStep >= 4) {
      setState(() => _screen = 'history');
      unawaited(_say(w('done')));
      return;
    }
    setState(() => _guideStep++);
    if (_guideStep == 3) _startPoll();
    unawaited(_say(askodoxPayMailSteps(_lang)[_guideStep - 1]));
  }

  Future<void> _forwardChoice(String choice) async {
    setState(() => _busy = true);
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/paymail/forwarding', body: {'choice': choice});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (out is ApiSuccess<Map<String, Object?>>) {
        _status = {...?_status, 'forwarding': out.data};
        if (out.data['state'] == 'confirmed') _guideStep = 4;
      }
    });
    if (choice == 'stop') unawaited(_stop());
    if (_guideStep == 4) unawaited(_say(askodoxPayMailSteps(_lang)[3]));
  }

  Future<void> _codeTyped() async {
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/paymail/forwarding/done', body: const {});
    if (!mounted) return;
    setState(() {
      if (out is ApiSuccess<Map<String, Object?>>) _status = {...?_status, 'forwarding': out.data};
      _guideStep = 4;
    });
  }

  Future<void> _block(String id) async {
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/paymail/block', body: {'id': id});
    if (!mounted) return;
    if (out is ApiSuccess<Map<String, Object?>>) setState(() => _blocked.add(id));
  }

  // ------------------------------------------------------------------------------------------------- widgets --

  /// అవును / సరిచెయ్యి / కాదు, or the answers of the question's own ([yesWord], [editWord], [noWord]: keys of the words list).
  Widget _yesEditNo({required String keyBase, required VoidCallback? yes, required VoidCallback? edit,
      required VoidCallback? no, String yesWord = 'yes', String editWord = 'edit', String noWord = 'no'}) {
    const pad = EdgeInsets.symmetric(horizontal: 6);
    return Row(children: [
      Expanded(
          child: FilledButton(
              key: Key('${keyBase}Yes'),
              style: FilledButton.styleFrom(padding: pad, minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : yes,
              child: Text(w(yesWord), textAlign: TextAlign.center))),
      const SizedBox(width: 8),
      Expanded(
          child: OutlinedButton(
              key: Key('${keyBase}Edit'),
              style: OutlinedButton.styleFrom(padding: pad, minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : edit,
              child: Text(w(editWord), textAlign: TextAlign.center))),
      const SizedBox(width: 8),
      Expanded(
          child: OutlinedButton(
              key: Key('${keyBase}No'),
              style: OutlinedButton.styleFrom(padding: pad, minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : no,
              child: Text(w(noWord), textAlign: TextAlign.center))),
    ]);
  }

  Widget _point(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
        ]),
      );

  Widget _addressScreen() {
    final has = _address.isNotEmpty;
    return ListView(key: const Key('askodoxPayMailAddress'), padding: const EdgeInsets.all(16), children: [
      Text(w('why'), style: const TextStyle(fontSize: 15)),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(w('addressLabel'), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (has)
              Row(children: [
                Expanded(
                    child: SelectableText(_address,
                        key: const Key('askodoxPayMailAddressText'),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                IconButton(
                    key: const Key('askodoxPayMailCopy'),
                    tooltip: w('copy'),
                    onPressed: () => _copy(_address),
                    icon: const Icon(Icons.copy_rounded)),
              ])
            else
              FilledButton(
                  key: const Key('askodoxPayMailMake'),
                  onPressed: _busy ? null : () => _makeAddress(),
                  child: Text(w('makeAddress'))),
            const SizedBox(height: 6),
            Text(w('addressNote'), style: const TextStyle(fontSize: 12.5)),
            if (has)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    key: const Key('askodoxPayMailNewAddress'),
                    onPressed: _busy ? null : () => _makeAddress(regenerate: true),
                    child: Text(w('newAddress'))),
              ),
          ]),
        ),
      ),
      _point(Icons.cloud_done_outlined, w('point1')),
      _point(Icons.record_voice_over_outlined, w('point2')),
      _point(Icons.lock_outline_rounded, w('point3')),
      const SizedBox(height: 12),
      Text(w('askSetup'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 10),
      _yesEditNo(
        keyBase: 'askodoxPayMailSetup',
        yes: () async {
          if (!has) await _makeAddress();
          if (!mounted) return;
          // Owner 2026-12-14 ("make it simple"): banks found from the phone's own payments are taken as they are --
          // one yes goes straight to the Gmail steps; the bank list shows only when none was found (or on "change").
          if (_found.isNotEmpty) {
            await _toGuide();
          } else {
            setState(() => _screen = 'banks');
          }
        },
        // సరిచెయ్యి: see / change the banks before the Gmail steps
        edit: () async {
          if (!has) await _makeAddress();
          if (mounted) setState(() => _screen = 'banks');
        },
        no: () => Navigator.of(context).maybePop(),
      ),
      if (has)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(key: const Key('askodoxPayMailStopAll'), onPressed: _busy ? null : _stop, child: Text(w('stop'))),
        ),
    ]);
  }

  Widget _banksScreen() {
    final byId = {for (final b in _banks) b.id: b};
    final shown = <String>[
      ..._found,
      if (_found.isEmpty || _showAllBanks) ...askodoxPayMailCommonBanks.where((id) => !_found.contains(id)),
      if (_showAllBanks) ..._banks.map((b) => b.id).where((id) => !_found.contains(id) && !askodoxPayMailCommonBanks.contains(id)),
    ].where(byId.containsKey).toList();
    return ListView(key: const Key('askodoxPayMailBanks'), padding: const EdgeInsets.all(16), children: [
      Text(w('banksTitle'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      const SizedBox(height: 6),
      Text(_found.isEmpty ? w('banksNone') : w('banksNote')),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final id in shown)
          FilterChip(
            key: ValueKey('askodoxPayMailBank-$id'),
            label: Text(byId[id]!.name),
            selected: _chosen.contains(id),
            onSelected: (on) => setState(() => on ? _chosen.add(id) : _chosen.remove(id)),
          ),
        if (!_showAllBanks)
          ActionChip(
              key: const Key('askodoxPayMailOtherBank'),
              label: Text(w('otherBank')),
              onPressed: () => setState(() => _showAllBanks = true)),
      ]),
      const SizedBox(height: 18),
      Text(w('wayTitle'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      Card(
        child: ListTile(
          leading: const Icon(Icons.forward_to_inbox_outlined),
          title: Text(w('wayGmail'), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(w('wayNote')),
        ),
      ),
      Text(w('otherMail'), style: const TextStyle(fontSize: 12.5)),
      const SizedBox(height: 14),
      Text(w('askForward'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 10),
      _yesEditNo(
        keyBase: 'askodoxPayMailForward',
        yes: _toGuide,
        // సరిచెయ్యి: every bank in the list, to add or take off
        edit: _showAllBanks ? null : () => setState(() => _showAllBanks = true),
        no: () => setState(() => _screen = 'address'),
      ),
    ]);
  }

  Widget _guideScreen() {
    final steps = askodoxPayMailSteps(_lang);
    final state = '${_fwd['state'] ?? 'none'}';
    final actionLabel = switch (_guideStep) {
      1 => w('openGmail'),
      2 => w('copyAddress'),
      4 => w('copyFilter'),
      _ => '',
    };
    return ListView(key: const Key('askodoxPayMailGuide'), padding: const EdgeInsets.all(16), children: [
      Text(w('guideTitle'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      Text('Step $_guideStep / 4', key: const Key('askodoxPayMailStepCount')),
      const SizedBox(height: 10),
      for (var i = 1; i <= 4; i++)
        Card(
          key: ValueKey('askodoxPayMailStep-$i'),
          color: i == _guideStep ? Theme.of(context).colorScheme.primaryContainer : null,
          child: ListTile(
            leading: Icon(i < _guideStep ? Icons.check_circle : (i == _guideStep ? Icons.touch_app : Icons.circle_outlined)),
            title: Text(steps[i - 1], style: TextStyle(fontWeight: i == _guideStep ? FontWeight.w700 : FontWeight.w400)),
            trailing: i == _guideStep
                ? IconButton(
                    key: const Key('askodoxPayMailHear'),
                    tooltip: w('hear'),
                    onPressed: () => _say(steps[i - 1]),
                    icon: const Icon(Icons.volume_up_outlined))
                : null,
          ),
        ),
      // Owner 2026-12-14: the same steps as drawn Gmail pictures, one tap each.
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
            key: const Key('askodoxPayMailPictures'),
            onPressed: () => context.push('/me/guide/gmail-forward?part=$_guideStep', extra: {'address': _address, 'filter': _filter}),
            icon: const Icon(Icons.photo_library_outlined),
            label: Text(_lang == 'en' ? 'Show in pictures' : (_lang == 'hi' ? 'तस्वीरों में दिखाएँ' : 'బొమ్మలతో చూపించు'))),
      ),
      const SizedBox(height: 8),
      if (_guideStep == 4 && _chosen.isNotEmpty) ...[
        Text(w('banksAuto'), style: const TextStyle(fontSize: 13)),
        Text([for (final id in _chosen) _banks.where((b) => b.id == id).map((b) => b.name).firstOrNull ?? id].join(', '),
            key: const Key('askodoxPayMailChosenBanks'), style: const TextStyle(fontWeight: FontWeight.w700)),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
              key: const Key('askodoxPayMailChangeBanks'),
              onPressed: () => setState(() => _screen = 'banks'),
              child: Text(w('changeBanks'))),
        ),
      ],
      if (_guideStep == 2 || _guideStep == 4)
        SelectableText(_guideStep == 2 ? _address : _filter, key: const Key('askodoxPayMailCopyText'), style: const TextStyle(fontSize: 13)),
      if (actionLabel.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FilledButton.icon(
              key: const Key('askodoxPayMailStepAction'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _guideAction,
              icon: Icon(_guideStep == 1 ? Icons.open_in_browser : Icons.copy_rounded),
              label: Text(actionLabel)),
        ),
      if (_guideStep == 3) ...[
        Text(askodoxForwardingLine(state, _lang), key: const Key('askodoxPayMailFwdLine'),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        if (state == 'asked') ...[
          if ('${_fwd['gmail'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('${_fwd['gmail']}', key: const Key('askodoxPayMailFwdGmail'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          _yesEditNo(
              keyBase: 'askodoxPayMailFwd',
              editWord: 'otherGmail',
              noWord: 'notWanted',
              yes: () => _forwardChoice('yes'),
              // not this Gmail -- not confirmed (API 'no'), then add the address again from the right one
              edit: () async {
                await _forwardChoice('no');
                if (mounted) setState(() => _guideStep = 2);
              },
              no: () => _forwardChoice('no')),
        ],
        if (state == 'code_waiting') ...[
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
                child: SelectableText('${_fwd['code'] ?? ''}',
                    key: const Key('askodoxPayMailCode'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
            IconButton(tooltip: w('copy'), onPressed: () => _copy('${_fwd['code'] ?? ''}'), icon: const Icon(Icons.copy_rounded)),
          ]),
          FilledButton(key: const Key('askodoxPayMailCodeDone'), onPressed: _codeTyped, child: Text(w('codeDone'))),
        ],
        if (state == 'confirmed')
          FilledButton(key: const Key('askodoxPayMailToFilter'), onPressed: _nextStep, child: Text(w('next'))),
      ],
      if (_guideStep != 3) ...[
        const SizedBox(height: 6),
        Text(w('onlyBanks'), style: const TextStyle(fontSize: 12.5)),
        const SizedBox(height: 10),
        _yesEditNo(
            keyBase: 'askodoxPayMailStep',
            yesWord: 'doneNext',
            editWord: 'back',
            noWord: 'doLater',
            yes: _nextStep,
            // the step before (or the banks)
            edit: () => setState(() {
                  if (_guideStep > 1) {
                    _guideStep--;
                  } else {
                    _screen = 'banks';
                  }
                }),
            // not now, nothing lost (the address and the steps done stay)
            no: () => Navigator.of(context).maybePop()),
      ],
    ]);
  }

  Widget _historyScreen() {
    final events = [for (final e in (_status?['events'] as List? ?? const [])) if (e is Map) e];
    final fakes = [for (final e in (_status?['fakes'] as List? ?? const [])) if (e is Map) e];
    final unchecked = [for (final e in (_status?['unchecked'] as List? ?? const [])) if (e is Map) e];
    if (widget.fake.isNotEmpty) {
      fakes.sort((a, b) => a['id'] == widget.fake ? -1 : (b['id'] == widget.fake ? 1 : 0));
    }
    String amount(Map e) => '${e['direction'] == 'out' ? '−' : '+'}${askodoxPayMailRupees(e['amount_paise'])}';
    return ListView(key: const Key('askodoxPayMailHistory'), padding: const EdgeInsets.all(16), children: [
      if (_address.isNotEmpty)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.alternate_email),
          title: Text(_address, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(askodoxForwardingLine('${_fwd['state'] ?? 'none'}', _lang)),
          trailing: IconButton(tooltip: w('copy'), onPressed: () => _copy(_address), icon: const Icon(Icons.copy_rounded)),
        ),
      for (final f in fakes)
        Card(
          key: ValueKey('askodoxPayMailFake-${f['id']}'),
          color: AskodoxLook.warnBg,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('⚠️ ${w('fakeTitle')} · ${amount(f)}', style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
              const SizedBox(height: 6),
              Text(w('fakeWhy'), style: TextStyle(color: AskodoxLook.warnText)),
              const SizedBox(height: 10),
              if (_kept.contains('${f['id']}'))
                const SizedBox.shrink()
              else if (_blocked.contains('${f['id']}'))
                Text('✓ ${w('blocked')}', key: ValueKey('askodoxPayMailBlocked-${f['id']}'),
                    style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700))
              else ...[
                Text(w('askBlock'), style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.warnText)),
                const SizedBox(height: 8),
                _yesEditNo(
                    keyBase: 'askodoxPayMailBlock-${f['id']}-',
                    yesWord: 'blockIt',
                    editWord: 'myBank',
                    noWord: 'notWanted',
                    yes: () => _block('${f['id']}'),
                    // it is my bank's mail -- change the banks so its mails count
                    edit: () => setState(() {
                          _showAllBanks = true;
                          _screen = 'banks';
                        }),
                    no: () => setState(() => _kept.add('${f['id']}'))),
              ],
            ]),
          ),
        ),
      if (events.isNotEmpty) Text(w('historyTitle'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      for (final e in events)
        Card(
          key: ValueKey('askodoxPayMailEvent-${e['id']}'),
          child: ListTile(
            title: Text('${amount(e)} · ${e['bank'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('ASKODOX mail ✓ ${w('mailOk')}'),
          ),
        ),
      for (final u in unchecked)
        Card(
          key: ValueKey('askodoxPayMailUnchecked-${u['id']}'),
          child: ListTile(
            leading: const Icon(Icons.help_outline),
            title: Text('${w('uncheckedTitle')} · ${amount(u)}'),
            subtitle: Text(w('uncheckedWhy')),
          ),
        ),
      if (events.isEmpty && fakes.isEmpty && unchecked.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(w('done'))),
      const SizedBox(height: 12),
      OutlinedButton(
          key: const Key('askodoxPayMailRedoGuide'),
          onPressed: () => setState(() {
                _screen = 'guide';
                _guideStep = 1;
              }),
          child: Text(w('guideTitle'))),
      TextButton(key: const Key('askodoxPayMailStopAll'), onPressed: _stop, child: Text(w('stop'))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_failed) {
      body = Center(child: TextButton(onPressed: _load, child: Text(w('loadFail'))));
    } else if (_status == null) {
      body = const AskodoxPageLoading();
    } else {
      body = switch (_screen) {
        'banks' => _banksScreen(),
        'guide' => _guideScreen(),
        'history' => _historyScreen(),
        'stopped' => Padding(padding: const EdgeInsets.all(20), child: Text(w('stopTitle'), key: const Key('askodoxPayMailStopped'))),
        _ => _addressScreen(),
      };
    }
    return Scaffold(appBar: AskodoxAppBar(title: Text(w('title'))), body: SafeArea(child: body));
  }
}
