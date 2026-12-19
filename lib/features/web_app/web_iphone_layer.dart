import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_bridge.dart';
import 'web_iphone_setup_screen.dart' show askodoxWebIphoneSetupDoneKey;

/// One thin strip at the top, only in Safari on an iPhone / iPad that has not put ASKODOX on the Home Screen yet
/// (owner 2026-12-14). Everywhere else (the Android app, a computer, the installed iPhone app) it is just [child].
class AskodoxIphoneWebLayer extends StatefulWidget {
  const AskodoxIphoneWebLayer({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  State<AskodoxIphoneWebLayer> createState() => _IphoneWebLayerState();
}

class _IphoneWebLayerState extends State<AskodoxIphoneWebLayer> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb && askodoxWebIsIos() && !askodoxWebIsStandalone()) _check();
  }

  Future<void> _check() async {
    try {
      final done = (await SharedPreferences.getInstance()).getBool(askodoxWebIphoneSetupDoneKey) ?? false;
      if (!done && mounted) setState(() => _show = true);
    } catch (_) {}
  }

  Future<void> _hide() async {
    setState(() => _show = false);
    try {
      await (await SharedPreferences.getInstance()).setBool(askodoxWebIphoneSetupDoneKey, true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb || !_show) return widget.child;
    final te = (Localizations.maybeLocaleOf(context)?.languageCode ?? 'te') != 'en';
    return Stack(children: [
      widget.child,
      Positioned(
        left: 8,
        right: 8,
        bottom: MediaQuery.paddingOf(context).bottom + 72,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() => _show = false);
              widget.router.push('/payment-voice/iphone-setup');
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
              child: Row(children: [
                const Icon(Icons.add_to_home_screen),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(te
                      ? 'ASKODOX ని Home Screen కి పెట్టాలా? నొక్కండి'
                      : 'Put ASKODOX on the Home Screen? Tap here'),
                ),
                IconButton(
                  tooltip: te ? 'ఆపు' : 'Stop',
                  onPressed: _hide,
                  icon: const Icon(Icons.close),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
