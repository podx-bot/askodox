import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart' show ApiRequestOptions;
import '../../core/api/api_models.dart' show ApiSuccess;
import '../../core/flags/askodox_release_phase.dart' show askodoxPhase2;
import '../../core/i18n/app_words.dart' show askodoxWordsLanguage;
import '../../core/providers/app_settings_provider.dart' show appSettingsProvider;
import '../../core/providers/backend_providers.dart' show appConfigProvider, askodoxSignedApiProvider, authSessionProvider;
import '../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../services/in_app_assistant_service.dart';
import '../home/domain/conversation_language.dart' show askodoxSetScreensLanguage;
import '../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider, askodoxSayPaymentsIn;
import '../pos/data/pos_repository.dart' show askodoxListsAfterTalk, askodoxPosRepositoryProvider;
import '../shops/application/shop_place_taker.dart' show askodoxShopPlaceTakerProvider;

/// One thing said on a page's bar, for the chat's own brain.
class AskodoxPageAsk {
  const AskodoxPageAsk({
    required this.words,
    required this.lang,
    this.title = '',
    this.steps = const [],
    this.shop = '',
    this.history = const [],
    this.pages = const [],
  });

  final String words, lang, title;
  final List<String> steps;

  /// The shop whose page is in front ("" = none).
  final String shop;

  /// What was said on the bar before: (role `user` / `assistant`, words), oldest first.
  final List<(String, String)> history;

  /// The pages this person can open now: (key, English name).
  final List<(String, String)> pages;
}

class AskodoxPageAnswer {
  const AskodoxPageAnswer(this.reply, {this.chips = const [], this.action, this.openPage = '', this.toChat = false, this.wrote = false});
  final String reply;
  final List<String> chips;

  /// A page to open: one of the chat's own actions, or the key of an [AskodoxPageAsk.pages] entry.
  final AskodoxAppAction? action;
  final String openPage;

  /// Results, a card or a file: only the chat room shows those, so the same words go there.
  final bool toChat;

  /// Something was written into the shop's records just now: the page in front shows old figures until it is read again.
  final bool wrote;
}

/// Null = the brain gave nothing (no net, no model): the page's own help answers.
typedef AskodoxPageBrain = Future<AskodoxPageAnswer?> Function(AskodoxPageAsk ask);

/// Owner 2026-12-25: ONE AI. The bar of every page asks the Home chat's brain, with the person's own sign-in (the older
/// page help was asked without it and never knew whose shop it was). No card capability is sent: a page opens as a page.
final askodoxPageBrainProvider = Provider<AskodoxPageBrain>((ref) => (ask) async {
      try {
        final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/assistant',
            options: const ApiRequestOptions(timeout: Duration(seconds: 30)),
            body: {
              'message': ask.words,
              'locale': ask.lang,
              'history': [
                for (final (role, text) in ask.history) {'role': role, 'text': text}
              ],
              'page': {
                'title': ask.title,
                'steps': [for (final s in ask.steps.take(12)) s],
                'business_id': ask.shop,
                'pages': [
                  for (final (key, name) in ask.pages.take(200)) {'key': key, 'name': name}
                ],
              },
              if (askodoxWordsLanguage.isNotEmpty) 'screens': askodoxWordsLanguage,
              'capabilities': [
                'app_actions', 'suggestions', 'chat_cards', 'payment_voice', 'talk_brief', 'auto_open',
                if (!askodoxPhase2) 'phase1_only',
                ask.shop.isNotEmpty || askodoxSellerMode ? 'seller_mode' : 'buyer_mode',
                if (askodoxOneSetupOn) 'one_setup',
                if (askodoxPlaceOnTop) ...['side_on_button', 'place_on_top'],
              ],
            });
        if (out case ApiSuccess<Map<String, Object?>>(:final data)) {
          if (data['to_chat'] == true) return const AskodoxPageAnswer('', toChat: true);
          final said = InAppAssistantDecision.fromJson(Map<String, dynamic>.from(data));
          unawaited(ref.read(askodoxShopPlaceTakerProvider).worked('${said.entities['billed_shop'] ?? ''}')); // a bill made by talk
          askodoxListsAfterTalk(ref.read(askodoxPosRepositoryProvider), said.action);
          askodoxSetScreensLanguage(ref.read(appSettingsProvider.notifier), said.appLanguage);
          if (said.paymentVoice.isNotEmpty) {
            unawaited(askodoxSayPaymentsIn(said.paymentVoice, ref.read(askodoxPaymentAlertsBridgeProvider), shop: said.paymentVoiceShop,
                baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: ref.read(authSessionProvider).tokenPlaceholder ?? ''));
          }
          if (said.reply.trim().isEmpty && '${data['open_page'] ?? ''}'.isEmpty && said.appAction == null) return null;
          return AskodoxPageAnswer(said.reply.trim(),
              chips: said.suggestions, action: said.appAction, openPage: '${data['open_page'] ?? ''}', wrote: '${said.entities['wrote'] ?? ''}'.isNotEmpty);
        }
      } catch (_) {}
      return null;
    });
