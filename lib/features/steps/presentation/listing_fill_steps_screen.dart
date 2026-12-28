import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';

/// Owner 2026-12-11: an item card filled from its photos `/pos/:id/listing-fill`. Photos of the pack (front, back,
/// label) -> the server reads them and fills the card (its own `reply` says what it filled and what is missing) ->
/// అవును saves the item / సరిచెయ్యి (say the change in the box, or other photos) / కాదు (leave)
/// (owner 2026-12-20: no ఆపు).
class AskodoxListingFillScreen extends ConsumerStatefulWidget {
  const AskodoxListingFillScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxListingFillScreen> createState() => _ListingFillState();
}

class _ListingFillState extends ConsumerState<AskodoxListingFillScreen> {
  final _said = TextEditingController();
  final _saidFocus = FocusNode();
  bool _busy = false;
  bool get _te => askodoxPosTe(context);

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void dispose() {
    _said.dispose();
    _saidFocus.dispose();
    super.dispose();
  }

  Future<void> _fill({bool camera = false}) async {
    if (_busy) return;
    final images = await askodoxPickPhotos(max: 8, camera: camera);
    if (images.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final draft = await _repo.listingPreview(widget.businessId, images, said: _said.text.trim());
      if (!mounted) return;
      final answer = await askodoxAskYesNoStop(context,
          keyPrefix: 'askodoxListingFill', title: askodoxBoth(_te, 'ఈ ఐటమ్ సేవ్ చేయనా?', 'Save this item?'), text: AskodoxLook.fresh ? askodoxOneTongue('${draft['reply'] ?? ''}', _te) : '${draft['reply'] ?? ''}');
      if (!mounted) return;
      if (answer == 'no') {
        if (context.canPop()) context.pop();
        return;
      }
      if (answer == 'edit') {
        _saidFocus.requestFocus();
        askodoxPosSnack(context, askodoxBoth(_te, 'మార్చాల్సింది ఇక్కడ రాయండి (ఉదా: ధర 120), లేదా వేరే ఫోటోలు ఎంచుకోండి', 'Write the change, or other photos'));
        return;
      }
      if (answer != 'yes') return;
      final out = await _repo.listingSave(widget.businessId, askodoxListingToSave(draft));
      if (!mounted) return;
      askodoxPosSnack(context, '${out['reply'] ?? askodoxBoth(_te, 'సేవ్ అయింది', 'Saved')}');
      if (context.canPop()) context.pop();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AskodoxStepScaffold(
      key: const Key('askodoxListingFill'),
      title: askodoxBoth(_te, 'ఫోటోల నుంచి ఐటమ్', 'Item from photos'),
      step: 1,
      total: 1,
      question: askodoxBoth(_te, 'ప్యాక్ ముందు, వెనక, లేబుల్ ఫోటోలు', 'Front, back, label'),
      hint: askodoxBoth(_te, 'పేరు, ధర, బరువు నేనే నింపుతాను; మీరు అవును / సరిచెయ్యి / కాదు అంటే చాలు', 'I fill it; you say yes / change / no'),
      more: [
        AskodoxStepMore('askodoxListingFillCamera', askodoxBoth(_te, 'కెమెరాతో', 'With camera'), Icons.photo_camera_outlined,
            () => unawaited(_fill(camera: true))),
      ],
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          key: const Key('askodoxListingFillSaid'),
          controller: _said,
          focusNode: _saidFocus,
          maxLength: 200,
          decoration: InputDecoration(
              border: const OutlineInputBorder(), labelText: askodoxBoth(_te, 'ఏమైనా చెప్పాలంటే', 'Anything to add, e.g. price 120')),
        ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxListingFillPick'),
        label: askodoxBoth(_te, 'ఫోటోలు ఎంచుకో', 'Choose photos'),
        icon: Icons.photo_library_outlined,
        busy: _busy,
        onPressed: () => _fill(),
      ),
    );
  }
}
