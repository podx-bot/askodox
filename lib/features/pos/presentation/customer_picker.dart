import 'dart:async';

import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import '../data/pos_repository.dart';
import '../domain/pos_money.dart' show askodoxPaise;

/// The shop's customers behind a search box, for every page that looks one up (full audit 2026-12-28): the list of a moment ago
/// stands there at once; when that list did not hold everybody, the server is asked too, also when the phone already has
/// somebody of that name (the other Ramesh was in the part that never came down, and was added a second time).
class AskodoxCustomerFinder {
  AskodoxCustomerFinder(this._repo, this._shop, this._changed);
  final AskodoxPosRepository _repo;
  final String _shop;

  /// Draws again; does nothing when the page is gone.
  final void Function() _changed;

  List<AskodoxJson>? all;
  String _q = '';
  List<AskodoxJson> _found = const [];
  bool looking = false;
  bool _gone = false;
  Timer? _wait;
  final _latest = AskodoxLatest();

  /// [again] zero = asked now, whatever is kept (the page where customers are worked on).
  Future<void> load({Duration again = AskodoxKeptLists.again}) async {
    void show(List<AskodoxJson> rows) {
      if (_gone) return;
      all = rows;
      // Typed before the list was here, or back from a person's page: looked up again, with the dues as they are now.
      if (_q.isNotEmpty && !looking) return type(_q);
      _changed();
    }

    show(await _repo.keptCustomers(_shop, meanwhile: show, again: again));
  }

  /// A number typed with gaps or +91 is saved without them.
  static String _digits(String q) {
    final d = q.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  static bool _has(AskodoxJson c, String q) {
    final digits = _digits(q);
    return '${c['name']}'.toLowerCase().contains(q) || (digits.length >= 3 && '${c['phone'] ?? ''}'.contains(digits));
  }

  List<AskodoxJson> get _here => [for (final c in all ?? const <AskodoxJson>[]) if (_q.isEmpty || _has(c, _q)) c];
  List<AskodoxJson> get shown {
    final here = _here;
    if (_found.isEmpty) return here;
    final ids = {for (final c in here) '${c['id']}'};
    return [...here, for (final c in _found) if (!ids.contains('${c['id']}')) c];
  }

  void type(String words) {
    _q = words.trim().toLowerCase();
    _wait?.cancel();
    final turn = _latest.next();
    _found = const [];
    looking = _q.length > 1 && all != null && _repo.customersCut(_shop);
    _changed();
    if (!looking) return;
    final q = RegExp(r'^[\d\s+()-]+$').hasMatch(_q) ? _digits(_q) : _q;
    _wait = Timer(const Duration(milliseconds: 400), () async {
      var rows = const <AskodoxJson>[];
      try {
        rows = await _repo.customers(_shop, q: q);
      } catch (_) {} // no net: the list on the phone stays all there is
      if (!_latest.isNow(turn)) return;
      _found = rows;
      looking = false;
      _changed();
    });
  }

  void stop() {
    _gone = true;
    _wait?.cancel();
    _latest.next();
  }
}

/// "Who is this bill for?": a person, `{}` = a walk-in customer, null = closed without a choice.
Future<AskodoxJson?> askodoxPickCustomer(BuildContext context, AskodoxPosRepository repo, String shop, {required bool te}) =>
    showModalBottomSheet<AskodoxJson?>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => FractionallySizedBox(heightFactor: 0.8, child: _CustomerSheet(repo: repo, shop: shop, te: te)));

class _CustomerSheet extends StatefulWidget {
  const _CustomerSheet({required this.repo, required this.shop, required this.te});
  final AskodoxPosRepository repo;
  final String shop;
  final bool te;

  @override
  State<_CustomerSheet> createState() => _CustomerSheetState();
}

class _CustomerSheetState extends State<_CustomerSheet> {
  late final _finder = AskodoxCustomerFinder(widget.repo, widget.shop, () {
    if (mounted) setState(() {});
  });
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _finder.load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(widget.te));
    }
  }

  @override
  void dispose() {
    _finder.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final rows = _finder.shown;
    final waits = _finder.all == null && _error.isEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(children: [
        ListTile(
            key: const Key('askodoxPickCustomerWalkIn'),
            title: Text(askodoxWords(te, 'వాక్-ఇన్ కస్టమర్', 'Walk-in customer')),
            onTap: () => Navigator.pop(context, <String, Object?>{})),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const Key('askodoxPickCustomerSearch'),
            onChanged: _finder.type,
            decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                hintText: askodoxWords(te, 'పేరు / ఫోన్ నంబర్', 'Name / phone number'),
                border: const OutlineInputBorder()),
          ),
        ),
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(_error, style: TextStyle(color: AskodoxLook.muted))),
        if (waits || _finder.looking) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (!waits && !_finder.looking && _error.isEmpty && rows.isEmpty)
          Padding(
              padding: const EdgeInsets.all(16),
              child: Text(askodoxWords(te, 'ఎవరూ దొరకలేదు', 'Nobody found'), style: TextStyle(color: AskodoxLook.muted))),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => ListTile(
              title: Text('${rows[i]['name']}'),
              subtitle: Text('${rows[i]['gstin'] ?? ''} ${te ? 'బాకీ' : askodoxWordsFor('due')} ${askodoxPaise(askodoxPosInt(rows[i]['balance_paise']))}'),
              onTap: () => Navigator.pop(context, rows[i]),
            ),
          ),
        ),
      ]),
    );
  }
}
