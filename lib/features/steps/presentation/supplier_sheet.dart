import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// The States most suppliers / business customers are in (GST state codes), for one without a GSTIN. With a GSTIN the
/// server reads the State from its first two digits (`add_supplier` / `add_customer`), so the row is not shown then.
const askodoxGstStateChoices = <(String, String, String)>[
  ('37', 'ఆంధ్రప్రదేశ్', 'Andhra Pradesh'),
  ('36', 'తెలంగాణ', 'Telangana'),
  ('29', 'కర్ణాటక', 'Karnataka'),
  ('33', 'తమిళనాడు', 'Tamil Nadu'),
  ('27', 'మహారాష్ట్ర', 'Maharashtra'),
  ('21', 'ఒడిశా', 'Odisha'),
];

/// ONE add-supplier sheet (old pages removal, owner 2026-12-11): name, phone, GSTIN (the State comes from it), else the
/// State, and an address. Used by the Purchases page and by step 1 of a purchase bill. Returns the new supplier, or null.
/// Purchase GST reads the supplier's GSTIN / State, so both are kept exactly as typed.
Future<AskodoxJson?> askodoxAddSupplierSheet(BuildContext context, WidgetRef ref, String businessId) async {
  final te = askodoxPosTe(context);
  var name = '';
  var phone = '';
  var gstin = '';
  var address = '';
  var state = '';
  final go = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setInner) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'కొత్త సప్లయర్', 'New supplier'),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('askodoxSupplierName'),
              initialValue: name,
              maxLength: 80,
              onChanged: (v) => name = v,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Name')),
            ),
            TextFormField(
              key: const Key('askodoxSupplierPhone'),
              initialValue: phone,
              keyboardType: TextInputType.phone,
              onChanged: (v) => phone = v,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఫోన్', 'Phone')),
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('askodoxSupplierGstin'),
              initialValue: gstin,
              maxLength: 15,
              textCapitalization: TextCapitalization.characters,
              onChanged: (v) => setInner(() => gstin = v),
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: askodoxWords(te, 'GSTIN (ఉంటే — రాష్ట్రం దాని నుండే)', 'GSTIN (if any — the State comes from it)')),
            ),
            if (gstin.trim().isEmpty) ...[
              Text(askodoxWords(te, 'సప్లయర్ రాష్ట్రం (GSTIN లేకపోతే)', "Supplier's State (when no GSTIN)"),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final (code, tel, en) in askodoxGstStateChoices)
                  ChoiceChip(
                    key: Key('askodoxSupplierState-$code'),
                    visualDensity: VisualDensity.compact,
                    label: Text(te ? tel : askodoxInWords(en)),
                    selected: state == code,
                    onSelected: (on) => setInner(() => state = on ? code : ''),
                  ),
              ]),
              const SizedBox(height: 10),
            ],
            TextFormField(
              key: const Key('askodoxSupplierAddress'),
              initialValue: address,
              maxLength: 240,
              onChanged: (v) => address = v,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'చిరునామా (అవసరమైతే)', 'Address (if you like)')),
            ),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxSupplierSave'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () {
                  if (name.trim().isEmpty) return;
                  Navigator.of(sheet).pop(true);
                },
                child: Text(askodoxWords(te, 'సప్లయర్‌ని చేర్చు', 'Add supplier'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
  if (go != true || !context.mounted) return null;
  try {
    return await ref.read(askodoxPosRepositoryProvider).addSupplier(businessId, {
      'name': name.trim(),
      'phone': phone.trim(),
      if (gstin.trim().isNotEmpty) 'gstin': gstin.trim().toUpperCase(),
      if (gstin.trim().isEmpty && state.isNotEmpty) 'state_code': state,
      if (address.trim().isNotEmpty) 'address': address.trim(),
    });
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return null;
  }
}
