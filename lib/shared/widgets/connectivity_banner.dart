import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/offline/offline_models.dart';
import '../../core/providers/offline_providers.dart';
import '../../l10n_generated/app_localizations.dart';

class ConnectivityBanner extends ConsumerStatefulWidget {
  const ConnectivityBanner({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<ConnectivityBanner> createState() => _ConnectivityBannerState();
}

class _ConnectivityBannerState extends ConsumerState<ConnectivityBanner> {
  bool dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(connectivityStatusProvider).valueOrNull ?? ConnectivityStatus.unknown;
    final visible = !dismissed && status != ConnectivityStatus.online;
    final l10n = AppLocalizations.of(context)!;
    return Column(
      children: [
        if (visible)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                // A narrow phone or big letters: the words on one line, the buttons under them (nothing runs off the side).
                child: Builder(builder: (context) {
                  final words = Row(children: [
                    Icon(status == ConnectivityStatus.offline ? Icons.cloud_off : Icons.sync, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status == ConnectivityStatus.offline ? l10n.offlineCopy : l10n.connectionLimited,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ]);
                  final buttons = <Widget>[
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 6)),
                      onPressed: () => ref.read(connectivityServiceProvider).setStatus(ConnectivityStatus.reconnecting),
                      child: Text(l10n.retry),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 6)),
                      onPressed: () => context.push('/sync-status'),
                      child: Text(l10n.syncStatus),
                    ),
                    Semantics(
                      button: true,
                      label: l10n.dismiss,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => setState(() => dismissed = true),
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.close, size: 20),
                        ),
                      ),
                    ),
                  ];
                  final media = MediaQuery.of(context);
                  final narrow = AskodoxLook.fresh && media.size.width / media.textScaler.scale(14) * 14 < 340;
                  return narrow
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          words,
                          Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: buttons),
                        ])
                      : Row(children: [Expanded(child: words), ...buttons]);
                }),
              ),
            ),
          ),
        Expanded(child: widget.child),
      ],
    );
  }
}
