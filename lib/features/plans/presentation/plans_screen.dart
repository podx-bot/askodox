import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../shared/widgets/navigator_section.dart';
import '../data/plans_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/app_words.dart';

/// Plans & subscription: Free / Plus / Pro from the server. Plans not yet on
/// sale say so. A plan the server marks payable (TEST mode: billing testers
/// only) gets "Pay": the server's hosted Razorpay checkout opens in the
/// browser, and the status shown here always comes back from the server. The
/// add-on Travel Radio pass lives on its own screen.
class AskodoxPlansScreen extends ConsumerWidget {
  const AskodoxPlansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String t(String en, String tel) => te ? tel : askodoxInWords(en);
    final state = ref.watch(plansProvider);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(t('Plans & subscription', 'ప్లాన్లు & సబ్‌స్క్రిప్షన్'))),
      body: state.when(
        loading: () => const AskodoxPageLoading(),
        error: (_, __) => Center(child: Text(t('Plans are not available right now.', askodoxTalk('ప్లాన్లు ఇప్పుడు అందుబాటులో లేవు.')))),
        data: (s) => ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          if (s.currentPlan != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  '${t('Your plan', 'మీ ప్లాన్')}: ${s.plans.where((p) => p.code == s.currentPlan).map((p) => p.name).firstOrNull ?? s.currentPlan} · ${s.currentStatus}',
                  key: const Key('askodoxPlansCurrent'),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          AskodoxNavSection(
            title: t('Plans', 'ప్లాన్లు'),
            icon: Icons.workspace_premium_outlined,
            children: [
              for (final p in s.plans)
                ListTile(
                  key: ValueKey('askodoxPlan-${p.code}'),
                  title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text([
                    p.price == 0 ? t('Free', 'ఉచితం') : '₹${p.price} / ${p.periodDays} ${t('days', 'రోజులు')}',
                    if (p.trialDays > 0) t('${p.trialDays}-day trial', '${p.trialDays} రోజుల ట్రయల్'),
                    if (s.payable.contains(p.code))
                      s.paymentMode == 'test'
                          ? t('Test payment available', 'టెస్ట్ పేమెంట్ చేయొచ్చు')
                          : t('Available', 'తీసుకోవచ్చు')
                    else if (!p.available)
                      t('Not available yet', 'ఇంకా రాలేదు'),
                  ].join(' · ')),
                  trailing: s.currentPlan == p.code && s.currentStatus != 'PENDING_PAYMENT'
                      ? Icon(Icons.check_circle_rounded, color: AskodoxLook.adapt(const Color(0xFF2B823E)))
                      : s.payable.contains(p.code)
                          ? FilledButton(
                              key: ValueKey('askodoxPlanPay-${p.code}'),
                              onPressed: () => _pay(context, ref, p, t),
                              child: Text(s.paymentMode == 'test' ? t('Pay (test)', 'కట్టు (టెస్ట్)') : t('Pay', 'కట్టు')))
                          : p.available
                          ? TextButton(
                              key: ValueKey('askodoxPlanChoose-${p.code}'),
                              onPressed: () async {
                                final status = await ref.read(plansRepositoryProvider).choose(p.code);
                                ref.invalidate(plansProvider);
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(status == null
                                        ? t('Please sign in first.', 'ముందు సైన్ ఇన్ చేయండి.')
                                        : status == 'PENDING_PAYMENT'
                                            ? t('Payment is not available in the app yet.', 'యాప్‌లో పేమెంట్ ఇంకా లేదు.')
                                            : t('Plan updated.', 'ప్లాన్ మారింది.'))));
                              },
                              child: Text(t('Choose', 'ఎంచుకోండి')))
                          : null,
                ),
            ],
          ),
          if (_payNote(s, t) case final note?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(note,
                  key: const Key('askodoxPlansPayNote'),
                  style: TextStyle(fontSize: 13, color: AskodoxLook.adapt(const Color(0xFF4E3C2A)))),
            ),
          if (s.paymentMode == 'test' && s.payable.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                  t('TEST MODE: no real money. Use Razorpay test card / test UPI only.',
                      'టెస్ట్ మోడ్: నిజమైన డబ్బు కాదు. Razorpay టెస్ట్ కార్డ్ / టెస్ట్ UPI మాత్రమే వాడండి.'),
                  key: const Key('askodoxPlansTestMode'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
                t('Card / UPI details are entered only on Razorpay\'s page. Paid plans open once billing is approved.',
                    'కార్డ్ / UPI వివరాలు Razorpay పేజీలో మాత్రమే. బిల్లింగ్ ఓకే అయ్యాకే పెయిడ్ ప్లాన్లు.'),
                key: const Key('askodoxPlansBillingNote'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F)))),
          ),
        ]),
      ),
    );
  }

  /// Why there is no Pay button, from the SERVER's answer (never guessed).
  static String? _payNote(AskodoxPlansState s, String Function(String, String) t) {
    if (s.paymentNeedsSignIn) {
      return t('Sign in again to see payment options.', 'పేమెంట్ దారులు చూడడానికి మళ్ళీ సైన్ ఇన్ చేయండి.');
    }
    if (s.payable.isNotEmpty) return null;
    final reasons = s.payReasons.values.toSet();
    if (reasons.contains('TEST_MODE_TESTERS_ONLY')) {
      final who = s.accountLast4.isEmpty ? '' : ' (••••${s.accountLast4})';
      return t(
          'Payments are in TEST mode: only billing testers chosen by staff can pay. '
              'This account$who is not on the billing tester list.',
          'పేమెంట్లు టెస్ట్ మోడ్‌లో ఉన్నాయి: స్టాఫ్ ఎంచుకున్న బిల్లింగ్ టెస్టర్లు మాత్రమే కట్టగలరు. '
              'ఈ అకౌంట్$who బిల్లింగ్ టెస్టర్ల లిస్ట్‌లో లేదు.');
    }
    if (reasons.contains('NO_PAYMENT_GATEWAY')) {
      return t('Online payment is not available yet.', 'ఆన్‌లైన్ పేమెంట్ ఇంకా లేదు.');
    }
    return null;
  }

  Future<void> _pay(BuildContext context, WidgetRef ref, AskodoxPlan p, String Function(String, String) t) async {
    final repo = ref.read(plansRepositoryProvider);
    final started = await repo.startCheckout(p.code);
    if (!context.mounted) return;
    final url = started.payUrl == null ? null : Uri.tryParse(started.payUrl!);
    if (started.purchaseId == null || url == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t('Payment could not start (${started.error ?? 'unavailable'}).',
              'పేమెంట్ మొదలవలేదు. కాసేపు ఆగి మళ్ళీ నొక్కండి.'))));
      return;
    }
    await ref.read(askodoxPayLauncherProvider)(url);
    if (!context.mounted) return;
    await showDialog<void>(
        context: context,
        builder: (_) => AskodoxPaymentStatusDialog(purchaseId: started.purchaseId!, repo: repo, t: t));
    ref.invalidate(plansProvider);
  }
}

/// Shows the server's status for one purchase; "Check status" asks again
/// (the server reads it back from Razorpay). Nothing here marks a payment paid.
class AskodoxPaymentStatusDialog extends StatefulWidget {
  const AskodoxPaymentStatusDialog(
      {super.key, required this.purchaseId, required this.repo, required this.t, this.credits = false, this.shopPlan = false});
  final String purchaseId;

  /// AI Credits pack instead of a plan (different words for ACTIVE / TEST_PAID).
  final bool credits;

  /// A shop plan / trial: a TEST payment really starts a TEST term on that shop.
  final bool shopPlan;
  final PlansRepository repo;
  final String Function(String, String) t;

  @override
  State<AskodoxPaymentStatusDialog> createState() => AskodoxPaymentStatusDialogState();
}

class AskodoxPaymentStatusDialogState extends State<AskodoxPaymentStatusDialog> {
  String? _status;
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    final s = await widget.repo.purchaseStatus(widget.purchaseId);
    if (!mounted) return;
    setState(() {
      _status = s;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final text = switch (_status) {
      null => t('Finish the payment on the Razorpay page, then tap Check status.',
          'Razorpay పేజీలో పేమెంట్ పూర్తి చేసి, "స్టేటస్ చూడండి" నొక్కండి.'),
      'ACTIVE' when widget.credits =>
        t('Paid. AI Credits were added to your balance.', 'పేమెంట్ అయింది. AI Credits మీ బ్యాలెన్స్‌లో చేరాయి.'),
      'TEST_PAID' when widget.credits => t('Test payment confirmed: TEST credits added (sandbox money, not real).',
          'టెస్ట్ పేమెంట్ కన్ఫర్మ్: TEST credits చేరాయి (sandbox, నిజమైన డబ్బు కాదు).'),
      'TEST_PAID' when widget.shopPlan => t('Test payment confirmed: a TEST plan runs on this shop (not real money).',
          'టెస్ట్ పేమెంట్ కన్ఫర్మ్: ఈ షాపుకి TEST ప్లాన్ నడుస్తోంది (నిజమైన డబ్బు కాదు).'),
      'ACTIVE' => t('Paid. Your plan is active.', 'పేమెంట్ అయింది. మీ ప్లాన్ యాక్టివ్.'),
      'TEST_PAID' => t('Test payment confirmed. TEST mode: no plan was activated.',
          'టెస్ట్ పేమెంట్ కన్ఫర్మ్ అయింది. టెస్ట్ మోడ్: ఏ ప్లాన్ యాక్టివ్ కాలేదు.'),
      'PENDING' => t('Not confirmed yet. If you paid, wait a moment and check again.',
          'ఇంకా కన్ఫర్మ్ కాలేదు. కట్టి ఉంటే కాసేపు ఆగి మళ్ళీ చూడండి.'),
      'CANCELLED' => t('Checkout was closed. No payment was confirmed.', 'చెక్‌అవుట్ మూసేశారు. పేమెంట్ కన్ఫర్మ్ కాలేదు.'),
      _ => '${t('Status', 'స్థితి')}: $_status',
    };
    return AlertDialog(
      title: Text(t('Payment status', 'పేమెంట్ స్టేటస్')),
      content: Text(text, key: const Key('askodoxPayStatusText')),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t('Close', 'మూసేయి'))),
        FilledButton(
            key: const Key('askodoxPayCheck'),
            onPressed: _busy ? null : _check,
            child: Text(t('Check status', 'స్టేటస్ చూడండి'))),
      ],
    );
  }
}
