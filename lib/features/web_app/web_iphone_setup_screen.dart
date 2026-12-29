import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_bridge.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import 'web_pay_voice_screen.dart' show askodoxWebIphoneLimits;

/// Kept once the person finished or closed the iPhone setup (the top strip stops showing).
const askodoxWebIphoneSetupDoneKey = 'askodox.web.iphone.setup.v1';

/// ASKODOX on iPhone, one step at a time (owner 2026-12-14): put it on the Home Screen from Safari, then payment
/// voice. Each step asks అవును / సరిచెయ్యి / కాదు (సరిచెయ్యి shows how to fix that step; కాదు closes, nothing lost).
class AskodoxWebIphoneSetupScreen extends StatefulWidget {
  const AskodoxWebIphoneSetupScreen({super.key});

  @override
  State<AskodoxWebIphoneSetupScreen> createState() => _IphoneSetupState();
}

class _IphoneSetupState extends State<AskodoxWebIphoneSetupScreen> {
  int _step = 0;
  bool _stuck = false;

  bool get _te => Localizations.localeOf(context).languageCode != 'en';

  List<String> get _steps => _te
      ? const [
          'ఈ పేజీని Safari లో తెరవండి (Chrome లో కాదు).',
          'కింద మధ్యలో ఉన్న Share బటన్ నొక్కండి (బాక్స్ నుండి పైకి బాణం ⬆️).',
          'కిందికి జరిపి "Add to Home Screen" నొక్కండి.',
          'పైన కుడివైపు "Add" నొక్కండి.',
          'Home Screen లో కొత్త ASKODOX బొమ్మ నొక్కి తెరవండి.',
        ]
      : const [
          'Open this page in Safari (not Chrome).',
          'Tap the Share button at the bottom middle (a box with an arrow up ⬆️).',
          'Scroll down and tap "Add to Home Screen".',
          'Tap "Add" at the top right.',
          'Open ASKODOX from the new icon on the Home Screen.',
        ];

  Future<void> _done() async {
    try {
      await (await SharedPreferences.getInstance()).setBool(askodoxWebIphoneSetupDoneKey, true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final theme = Theme.of(context);
    final installed = askodoxWebIsStandalone();
    final steps = _steps;
    final last = _step >= steps.length;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'iPhone లో ASKODOX' : 'ASKODOX on iPhone')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (installed || last) ...[
              Text(
                te ? 'ASKODOX Home Screen లో ఉంది. ఇప్పుడు పేమెంట్ వాయిస్ ఆన్ చేయాలా?' : 'ASKODOX is on the Home Screen. Turn on payment voice now?',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                  onPressed: () async {
                    await _done();
                    if (context.mounted) context.go('/payment-voice/iphone');
                  },
                  child: Text(te ? 'అవును' : 'Yes'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await _done();
                    if (context.mounted) context.go('/');
                  },
                  child: Text(te ? 'కాదు, తర్వాత' : 'No, later'),
                ),
              ]),
            ] else ...[
              Text(te ? 'స్టెప్ ${_step + 1} / ${steps.length}' : 'Step ${_step + 1} of ${steps.length}', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Text(steps[_step], style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              if (_stuck)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(te
                      ? 'Share బటన్ కనిపించకపోతే స్క్రీన్ కొంచెం పైకి జరపండి. iPad లో అది పైన కుడివైపు ఉంటుంది. Chrome లో ఉంటే, ఈ లింక్ కాపీ చేసి Safari లో తెరవండి.'
                      : 'If you cannot see Share, scroll up a little. On iPad it is at the top right. In Chrome, copy this link and open it in Safari.'),
                ),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                  onPressed: () => setState(() {
                    _step++;
                    _stuck = false;
                  }),
                  child: Text(te ? 'అవును, అయింది' : 'Yes, done'),
                ),
                OutlinedButton(onPressed: () => setState(() => _stuck = true), child: Text(te ? 'సరిచెయ్యి' : 'Change')),
                TextButton(
                  onPressed: () async {
                    await _done();
                    if (context.mounted) context.canPop() ? context.pop() : context.go('/');
                  },
                  child: Text(te ? 'కాదు' : 'No'),
                ),
              ]),
            ],
            const SizedBox(height: 24),
            Text(te ? 'iPhone లో కుదరనివి' : 'What an iPhone cannot do', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final line in askodoxWebIphoneLimits(te)) Text('• $line'),
          ],
        ),
      ),
    );
  }
}
