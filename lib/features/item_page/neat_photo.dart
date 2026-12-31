import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../pos/data/pos_repository.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// THE ORDINARY PHOTO MADE NEAT (owner 2026-12-31: "an ordinary photo that is put up must be cleaned, lit well and changed by
/// itself"). The photo is already saved; this asks for the same thing in good light, shows both, and gives the new one back only on
/// a yes. The thing for sale is never changed (backend photo_neat.py).
Future<String?> askodoxNeatPhoto(BuildContext context, AskodoxPosRepository repo,
        {required String businessId, required String productId, required String photo}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NeatSheet(repo: repo, businessId: businessId, productId: productId, photo: photo),
    );

class _NeatSheet extends StatefulWidget {
  const _NeatSheet({required this.repo, required this.businessId, required this.productId, required this.photo});
  final AskodoxPosRepository repo;
  final String businessId, productId, photo;

  @override
  State<_NeatSheet> createState() => _NeatSheetState();
}

class _NeatSheetState extends State<_NeatSheet> {
  final _wish = TextEditingController();
  String _made = '', _how = '', _why = '', _wrong = '';
  bool _busy = true, _editing = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_make());
  }

  @override
  void dispose() {
    _wish.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (!_busy) setState(() => _busy = true);
    try {
      final out = await widget.repo.photoNeat(widget.businessId, widget.productId, widget.photo, wish: _wish.text.trim());
      if (!mounted) return;
      setState(() {
        _made = '${out['image_base64'] ?? ''}';
        _how = '${out['how'] ?? ''}';
        _why = '${out['why'] ?? ''}';
        _wrong = _made.isEmpty ? askodoxWords(_te, 'ఈసారి కుదరలేదు. మీ ఫోటో అలాగే ఉంది.', 'It did not work this time. Your photo stays as it is.') : '';
        _busy = _editing = false;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _wrong = e.message(_te);
          _busy = _editing = false;
        });
      }
    }
  }

  Widget _side(String label, Widget picture) => Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(18), child: ColoredBox(color: AskodoxLook.raised, child: picture))),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        ]),
      );

  Widget _photo(String base64) => Image.memory(base64Decode(base64), fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.shrink());

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final small = TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.muted);
    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('askodoxNeatSheet'),
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              _busy
                  ? askodoxWords(te, 'ఫోటోని నీట్‌గా చేస్తున్నాను…', 'Making the photo neat…')
                  : _made.isEmpty
                      ? askodoxWords(te, 'మీ ఫోటో సేవ్ అయ్యింది', 'Your photo is saved')
                      : askodoxWords(te, 'కొత్తది పెట్టనా?', 'Shall I use the new one?'),
              style: TextStyle(fontSize: 20, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _side(askodoxWords(te, 'మీరు తీసింది', 'Yours'), _photo(widget.photo)),
            const SizedBox(width: 12),
            _side(askodoxWords(te, 'నీట్‌గా చేసింది', 'Made neat'),
                _busy ? Center(child: CircularProgressIndicator(color: AskodoxLook.accentInk)) : (_made.isEmpty ? const SizedBox.shrink() : _photo(_made))),
          ]),
          const SizedBox(height: 10),
          if (_busy)
            Text(askodoxWords(te, 'అర నిమిషం పడుతుంది. మీ ఫోటో ఇప్పటికే సేవ్ అయ్యింది.', 'It takes about half a minute. Your photo is already saved.'), style: small)
          else if (_wrong.isNotEmpty)
            Text(_wrong, key: const Key('askodoxNeatWrong'), style: small)
          else if (_how == 'light')
            Text(
                _why == 'daily_limit'
                    ? askodoxWords(te, 'ఈ రోజు ఉచిత ఫోటోలు అయిపోయాయి: వెలుతురు, రంగు మాత్రమే సరిచేశాను.', "Today's free pictures are used up: only light and colour were put right.")
                    : askodoxWords(te, 'వెలుతురు, రంగు మాత్రమే సరిచేశాను.', 'Only light and colour were put right.'),
                key: const Key('askodoxNeatLight'),
                style: small)
          else
            Text(askodoxWords(te, 'మీ వస్తువు అలాగే ఉందా చూడండి: ముక్కలు, రంగు, ప్యాకెట్ మీది పేరు.', 'Check that your thing is the same: pieces, colour, the name on the packet.'),
                style: small),
          if (_editing) ...[
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxNeatWish'),
              controller: _wish,
              maxLength: 120,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: askodoxWords(te, 'ఎలా ఉండాలి?', 'How should it be?'),
                  hintText: askodoxWords(te, 'వెనక తెల్లగా ఉండాలి', 'A white background')),
            ),
            FilledButton(key: const Key('askodoxNeatAgain'), onPressed: () => unawaited(_make()), child: Text(askodoxWords(te, 'మళ్ళీ చెయ్యి', 'Make it again'))),
          ],
          const SizedBox(height: 14),
          if (_made.isNotEmpty)
            AskodoxYesNoStop(
              keyPrefix: 'askodoxNeat',
              busy: _busy,
              editing: _editing,
              onYes: () => Navigator.pop(context, _made),
              onEdit: () => setState(() => _editing = !_editing),
              onNo: () => Navigator.pop(context),
            )
          else
            OutlinedButton(
                key: const Key('askodoxNeatClose'),
                onPressed: () => Navigator.pop(context),
                child: Text(_busy ? askodoxWords(te, 'నా ఫోటో చాలు', 'Mine is enough') : askodoxWords(te, 'సరే', 'Done'))),
        ]),
      ),
    );
  }
}
