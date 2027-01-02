import 'dart:async';

import 'shared/widgets/askodox_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/theme/askodox_look.dart';
import 'config/brand/brand_config.dart';
import 'config/router/app_router.dart';
import 'core/api/api_client.dart';
import 'core/navigation/back_goes_home.dart';
import 'config/theme/askodox_letter_size.dart';
import 'config/theme/app_theme.dart';
import 'shared/widgets/askodox_inner_theme.dart';
import 'config/theme/askodox_design_tokens.dart';
import 'core/providers/app_settings_provider.dart';
import 'core/offline/offline_models.dart';
import 'core/share/too_big.dart' show askodoxMessengerProvider;
import 'core/providers/offline_providers.dart';
import 'l10n_generated/app_localizations.dart';
import 'shared/widgets/connectivity_banner.dart';
import 'core/update/patch_status.dart';
import 'core/net/server_restart.dart';
import 'features/test_guide/test_guide_bar.dart';
import 'features/guide/in_app_guide.dart';
import 'core/diagnostics/test_mode.dart';
import 'features/guide/ask_everywhere.dart';
import 'shared/widgets/askodox_brand.dart';
import 'features/claude_test/claude_test_button.dart';
import 'features/home/application/conversation_archive.dart';
import 'features/notifications/application/notification_opener.dart';
import 'features/phone_os/phone_os.dart';
import 'features/guide/screen_help_button.dart';
import 'features/web_app/web_iphone_layer.dart';
import 'core/i18n/app_words.dart';
import 'core/i18n/l10n_words.dart';
import 'core/api/api_models.dart';
import 'core/providers/backend_providers.dart';

Locale askodoxUiLocale(Locale? requested, Iterable<Locale> supportedLocales) {
  final supported = supportedLocales.toList(growable: false);
  if (supported.isEmpty) return const Locale('en');
  if (requested == null) return supported.first;

  for (final locale in supported) {
    if (locale.languageCode == requested.languageCode) return locale;
  }

  for (final locale in supported) {
    if (locale.languageCode == 'en') return locale;
  }

  return supported.first;
}

class PodxApp extends ConsumerWidget {
  const PodxApp({super.key, this.onReady});

  final ValueChanged<BuildContext>? onReady;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    // Every language on screen (design app-words-every-language): the English side of each line in this language.
    final wordsLang = (settings.locale ?? WidgetsBinding.instance.platformDispatcher.locale).languageCode;
    if (wordsLang != askodoxWordsLanguage) {
      final api = ref.read(apiClientProvider);
      unawaited(askodoxLoadAppWords(wordsLang, (path) async {
        final r = await api.get<Map<String, Object?>>(path);
        return r is ApiSuccess<Map<String, Object?>> ? r.data : null;
      }));
    }
    // Phone-as-OS (owner 2026-12-08): assistant gesture / home key / the bubble. Listened at the ROOT, so it works on
    // every page -- in the shell it was missed on top-level pages (the bubble opened the setup page instead).
    ref.listen<int>(askodoxPhoneOsProvider.select((s) => s.launches), (previous, next) {
      if (previous == null || next <= previous) return;
      final router = ref.read(appRouterProvider);
      final kind = ref.read(askodoxPhoneOsProvider).lastLaunch;
      if (kind == 'home') return router.go('/launcher');
      // The ASKODOX bubble: tap -> the write page, already listening.
      if (kind == 'write') return router.go('/write-for-app');
      router.go('/');
      ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.voice();
    });
    return MaterialApp.router(
      scaffoldMessengerKey: ref.watch(askodoxMessengerProvider),
      debugShowCheckedModeBanner: false,
      title: BrandConfig.displayName,
      onGenerateTitle: (_) => BrandConfig.displayName,
      // Inner pages (redesign 2026-11-13); the shell (Home) keeps AppTheme.light itself.
      theme: askodoxInnerTheme(AppTheme.light),
      darkTheme: AppTheme.dark,
      // The shell is light; every pushed screen (Location, Privacy, Feedback,
      // Mobility, Videos) must match it -- dark here rendered them black.
      themeMode: ThemeMode.light,
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: (locale, supportedLocales) =>
          askodoxUiLocale(locale, supportedLocales),
      localizationsDelegates: const [
        AskodoxL10nDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Back never closes the app from an inner page: with nothing under it, it goes Home (owner 2026-12-02).
      routeInformationProvider: ref.watch(appRouterProvider).routeInformationProvider,
      routeInformationParser: ref.watch(appRouterProvider).routeInformationParser,
      routerDelegate: ref.watch(appRouterProvider).routerDelegate,
      backButtonDispatcher: AskodoxBackGoesHome.of(ref.watch(appRouterProvider)),
      onNavigationNotification: AskodoxBackGoesHome.of(ref.watch(appRouterProvider)).navigation,
      builder: (context, child) {
        // Server error sentences follow the screen's language (message_te on Telugu, error_words.py).
        askodoxErrorLanguage = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
        return _AppReadyCallback(
        onReady: onReady,
        // The new look's smallest letters, on every page (off = the phone's own, as before).
        child: AskodoxLetterSize(child: _StartupGate(
          // The iPhone web app (owner 2026-12-14): a strip in iPhone Safari to put ASKODOX on the Home Screen.
          // Outside a browser it is only its child.
          child: AskodoxIphoneWebLayer(router: ref.watch(appRouterProvider), child:
          // The in-app Screen Guide points at real buttons on every screen.
          // Test Mode (staff only) records what happened during a phone test.
          // The voice test guide card (owner 2026-12-05) floats above every screen while a test run is on.
          // The owner + staff "Claude కి చూపించు" test button floats above everything (owner 2026-12-09).
          // A tapped notification opens its page from anywhere in the app (owner 2026-12-22).
          AskodoxNotificationOpener(router: ref.watch(appRouterProvider), child: AskodoxClaudeTestLayer(router: ref.watch(appRouterProvider), child: AskodoxTestModeHost(child: AskodoxTestGuideBar(router: ref.watch(appRouterProvider), child: ConnectivityBanner(
              // owner 2026-12-10: a strip says when a Shorebird patch is downloading / ready / in; another while the
              // server restarts (speed fix 2, AskodoxRestartStrip).
              child: AskodoxPatchBanner(child: AskodoxRestartStrip(child: AskodoxGuideOverlay(
                  router: ref.watch(appRouterProvider),
                  // The guide button on every screen: one press = what to do here. Hidden for now (owner 2026-11-14).
                  // ONE Ask button on every page outside the bottom bar (owner 2026-11-26; on only in the real app).
                  child: AskodoxAskLayer(
                      router: ref.watch(appRouterProvider),
                      child: askodoxGuideButtonOn
                          ? AskodoxScreenHelpLayer(
                              router: ref.watch(appRouterProvider), child: child ?? const SizedBox.shrink())
                          : (child ?? const SizedBox.shrink()))))))))))),
        )),
      );
      },
    );
  }
}

class _AppReadyCallback extends StatefulWidget {
  const _AppReadyCallback({required this.onReady, required this.child});
  final ValueChanged<BuildContext>? onReady;
  final Widget child;

  @override
  State<_AppReadyCallback> createState() => _AppReadyCallbackState();
}

class _AppReadyCallbackState extends State<_AppReadyCallback> {
  bool _called = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_called || widget.onReady == null) return;
    _called = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady!(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StartupGate extends ConsumerStatefulWidget {
  const _StartupGate({required this.child});
  final Widget child;
  @override
  ConsumerState<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends ConsumerState<_StartupGate> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(startupControllerProvider.notifier).initialize());
  }

  @override
  Widget build(BuildContext context) {
    final startup = ref.watch(startupControllerProvider);
    final waiting = startup.phase == StartupPhase.initializing ||
        startup.phase == StartupPhase.restoringSession ||
        startup.phase == StartupPhase.loadingPreferences;
    if (waiting) {
      // The new look opens in the splash's own teal, so nothing flashes between the two.
      return ColoredBox(
        color: AskodoxLook.fresh ? AskodoxLook.logoTile : AskodoxDesignTokens.ink,
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AskodoxLogo(size: 88, boxed: false),
              SizedBox(height: 14),
              AskodoxBrand(size: 30, onDark: true, showMark: false),
              SizedBox(height: 16),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }
    return widget.child;
  }
}
