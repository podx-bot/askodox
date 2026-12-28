import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Canvas "StaffAdd" (owner 2026-11-29): the chat line "Sujatha came today, mark attendance" opens today's attendance
/// with the words (`?say=`). This card sits on top of that page:
/// - ONE person on the list is named -> "Mark present" in one tap;
/// - nobody on the list is named -> an add-staff card (name / phone / work / day pay, filled from the words where it
///   can) -> "Save and mark present" adds the person, saves the day pay and marks them present today.
/// Nothing is saved before the button. Two or more names -> no card (the list below is there).

/// The people on the list whose name is in the words (case-blind; names of 2+ letters).
List<Map<String, Object?>> askodoxSaidStaff(List<Map<String, Object?>> people, String said) {
  final words = said.toLowerCase();
  return [
    for (final p in people)
      if ('${p['name'] ?? ''}'.trim().length >= 2 && words.contains('${p['name']}'.trim().toLowerCase())) p,
  ];
}

/// Roles a new worker can get here (server `pos_store.ROLES` minus owner / manager / accountant).
const askodoxSaidStaffRoles = <(String, String, String)>[
  ('attendant', 'Helper', 'సహాయకులు'),
  ('cashier', 'Cashier', 'క్యాషియర్'),
  ('waiter', 'Waiter', 'వెయిటర్'),
  ('kitchen', 'Kitchen', 'వంటగది'),
  ('delivery', 'Delivery', 'డెలివరీ'),
];

/// 10 digits (a leading +91 / 0 is dropped), else null.
String? askodoxSaidStaffPhone(String text) {
  var d = text.replaceAll(RegExp(r'\D'), '');
  if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
  if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
  return RegExp(r'^[6-9]\d{9}$').hasMatch(d) ? d : null;
}

class AskodoxSaidAttendanceCard extends ConsumerStatefulWidget {
  const AskodoxSaidAttendanceCard({
    super.key,
    required this.businessId,
    required this.said,
    required this.people,
    required this.date,
    required this.onChanged,
  });
  final String businessId;
  final String said;
  final List<Map<String, Object?>> people;
  final String date;
  final VoidCallback onChanged;

  @override
  ConsumerState<AskodoxSaidAttendanceCard> createState() => _SaidAttendanceCardState();
}

class _SaidAttendanceCardState extends ConsumerState<AskodoxSaidAttendanceCard> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _pay = TextEditingController();
  String _role = 'attendant';
  bool _busy = false;
  bool _hidden = false;
  String? _doneName;
  String? _error;
  bool _filled = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled) return;
    _filled = true;
    if (askodoxSaidStaff(widget.people, widget.said).isEmpty) unawaited(_fillFromWords());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _pay.dispose();
    super.dispose();
  }

  /// The words -> name / phone / day pay boxes (same form filler as the page mics). A failure leaves the boxes empty.
  Future<void> _fillFromWords() async {
    try {
      final out = await _repo.formFill([
        {'key': 'name', 'label': 'Worker name (the person who came)', 'kind': 'text', 'options': <String>[]},
        {'key': 'phone', 'label': 'Worker phone number', 'kind': 'phone', 'options': <String>[]},
        {'key': 'pay', 'label': 'Pay per day in rupees', 'kind': 'number', 'options': <String>[]},
      ], widget.said, locale: _te ? 'te' : 'en');
      final v = askodoxPosMap(out['values']);
      if (!mounted) return;
      setState(() {
        if (_name.text.isEmpty && v['name'] != null) _name.text = '${v['name']}';
        if (_phone.text.isEmpty && v['phone'] != null) _phone.text = '${v['phone']}';
        if (_pay.text.isEmpty && v['pay'] != null) _pay.text = '${v['pay']}';
      });
    } catch (_) {
      // The boxes stay for the owner to type.
    }
  }

  Future<void> _markPresent(String ref0, String name) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.attendanceMark(widget.businessId, ref0, widget.date, 'P');
      if (!mounted) return;
      setState(() => _doneName = name);
      widget.onChanged();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addAndMark() async {
    final te = _te;
    final name = _name.text.trim();
    final phone = askodoxSaidStaffPhone(_phone.text);
    if (name.isEmpty || phone == null) {
      setState(() => _error = askodoxWords(te, 'పేరు, 10 అంకెల ఫోన్ నంబర్ పెట్టండి.', 'Add the name and a 10-digit phone number.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final added = await _repo.setMember(widget.businessId, phone, _role, label: name);
      final ref0 = '${added['phone_last4'] ?? phone.substring(6)}';
      final rupees = int.tryParse(_pay.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (rupees > 0) {
        await _repo.staffPay(widget.businessId, ref0, {'salary_kind': 'day', 'salary_paise': rupees * 100});
      }
      await _repo.attendanceMark(widget.businessId, ref0, widget.date, 'P');
      if (!mounted) return;
      setState(() => _doneName = name);
      widget.onChanged();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  BoxDecoration get _card => BoxDecoration(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AskodoxLook.line, width: 1.5));

  ButtonStyle get _main => FilledButton.styleFrom(
      backgroundColor: AskodoxLook.accent,
      foregroundColor: AskodoxLook.onAccent,
      minimumSize: const Size.fromHeight(56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16));

  ButtonStyle get _second => OutlinedButton.styleFrom(
      foregroundColor: AskodoxLook.text,
      backgroundColor: AskodoxLook.sheet,
      minimumSize: const Size.fromHeight(56),
      side: BorderSide(color: AskodoxLook.line, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16));

  Widget _errorLine() => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_error!,
              key: const Key('askodoxSaidAttError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_hidden || widget.said.trim().isEmpty) return const SizedBox.shrink();
    if (_doneName != null) {
      return Container(
        key: const Key('askodoxSaidAttDone'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: _card,
        child: Row(children: [
          Icon(Icons.check_circle_rounded, color: AskodoxLook.good),
          const SizedBox(width: 10),
          Expanded(
            child: Text(te ? '$_doneName: ఈరోజు హాజరు వేశాను — వచ్చారు ✓' : askodoxFill('{0}: marked present today ✓', [_doneName]),
                style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          ),
        ]),
      );
    }
    final found = askodoxSaidStaff(widget.people, widget.said);
    if (found.length > 1) return const SizedBox.shrink();
    if (found.length == 1) {
      final p = found.single;
      final name = '${p['name']}';
      final already = '${askodoxPosMap(p['today'])['status'] ?? ''}' == 'P';
      return Container(
        key: const Key('askodoxSaidAttOne'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: _card,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(already ? (te ? '$name ఈరోజు ఇప్పటికే వచ్చారు ✓' : askodoxFill('{0} is already present today ✓', [name])) : (te ? '$name: వచ్చారు' : askodoxFill('{0}: came today', [name])),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          if (!already) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('askodoxSaidAttMark'),
              style: _main,
              onPressed: _busy ? null : () => _markPresent('${p['ref']}', name),
              icon: const Icon(Icons.check_rounded),
              label: Text(askodoxWords(te, 'హాజరు వెయ్యి', 'Mark present')),
            ),
          ],
          _errorLine(),
        ]),
      );
    }
    InputDecoration box(String label, {String? prefix}) => InputDecoration(labelText: label, prefixText: prefix);
    return Container(
      key: const Key('askodoxSaidAttAdd'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: _card,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(askodoxWords(te, 'ఈ పేరు స్టాఫ్ లిస్ట్‌లో లేదు. ముందు జోడిద్దాం:', 'This name is not on the staff list. Add them first:'),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
        const SizedBox(height: 10),
        TextField(key: const Key('askodoxSaidAttName'), controller: _name, decoration: box(askodoxWords(te, 'పేరు', 'Name'))),
        const SizedBox(height: 8),
        TextField(
            key: const Key('askodoxSaidAttPhone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: box(askodoxWords(te, 'ఫోన్ (10 అంకెలు)', 'Phone (10 digits)'))),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (id, en, tel) in askodoxSaidStaffRoles)
            ChoiceChip(
              key: ValueKey('askodoxSaidAttRole-$id'),
              label: Text(te ? tel : askodoxInWords(en)),
              selected: _role == id,
              onSelected: (_) => setState(() => _role = id),
            ),
        ]),
        const SizedBox(height: 8),
        TextField(
            key: const Key('askodoxSaidAttPay'),
            controller: _pay,
            keyboardType: TextInputType.number,
            decoration: box(askodoxWords(te, 'రోజు జీతం (ఖాళీ = తర్వాత)', 'Pay per day (empty = later)'), prefix: '₹ ')),
        _errorLine(),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            flex: 3,
            child: FilledButton(
              key: const Key('askodoxSaidAttSave'),
              style: _main,
              onPressed: _busy ? null : _addAndMark,
              child: _busy
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AskodoxLook.onAccent))
                  : Text(askodoxWords(te, 'సేవ్ చేసి హాజరు వెయ్యి', 'Save and mark present'), textAlign: TextAlign.center),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: OutlinedButton(
              key: const Key('askodoxSaidAttSkip'),
              style: _second,
              onPressed: _busy ? null : () => setState(() => _hidden = true),
              child: Text(askodoxWords(te, 'వద్దు', 'Not now')),
            ),
          ),
        ]),
      ]),
    );
  }
}
