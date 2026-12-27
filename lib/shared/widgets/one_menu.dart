import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/mode_names.dart';
import '../../features/agents/agent_pages.dart' show askodoxAutoAgent;
import '../../features/agents/agent_picker.dart' show askodoxAgentProvider, askodoxSideColor;
import '../../features/business/presentation/biz_hub.dart' show askodoxBizAllowed, askodoxBizHubProvider;
import '../../features/home/application/conversation_archive.dart'
    show AskodoxConversationSnapshot, askodoxConversationArchiveProvider;
import '../../features/home/application/saved_options.dart' show askodoxSavedOptionsProvider;
import '../../features/home/domain/shopping_mode.dart';
import '../../features/money_home/money_home_store.dart';
import '../../features/pos/data/pos_repository.dart' show askodoxPosInt, askodoxPosMap;
import '../../features/pos/domain/pos_money.dart' show askodoxPaise, askodoxShortPaise;
import '../../features/profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import 'header_menu.dart' show askodoxNewChatMenuValue, askodoxRestoreChatPrefix;
import 'page_use.dart' show askodoxChatStarsProvider;

/// Settings = one page (`lib/features/settings/one_settings_screen.dart`).
const askodoxOneSettingsRoute = '/me/setup';

/// The ☰ menu of the ONE SETUP (owner 2026-12-22, docs/designs/one-setup/): who am I (side, shop) and what did I say
/// before (old chats). No feature page is ever listed here: they live under the agent button in the chat box, set-once
/// things in Settings.
class AskodoxOneMenu extends ConsumerStatefulWidget {
  const AskodoxOneMenu({super.key, required this.te, required this.pick, required this.docked});
  final bool te, docked;

  /// Hands the choice over (a dialog closes with it; the docked tablet menu runs it).
  final ValueChanged<String> pick;

  @override
  ConsumerState<AskodoxOneMenu> createState() => _AskodoxOneMenuState();
}

class _AskodoxOneMenuState extends ConsumerState<AskodoxOneMenu> {
  final _find = TextEditingController();
  bool _shops = false;

  /// Owner 2026-12-22: the old chats filled the whole page. The newest three, half a page; the arrow shows the rest.
  static const _fewChats = 3;
  bool _allChats = false;

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Widget _side(bool seller, bool active) => Expanded(
        child: Semantics(
          button: true,
          selected: active,
          child: Material(
            color: active
                ? (AskodoxLook.fresh ? AskodoxLook.dock : askodoxSideColor(seller))
                : AskodoxLook.sheet.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key(seller ? 'askodoxMenuSide-sell' : 'askodoxMenuSide-buy'),
              onTap: () {
                if (active) return;
                // The other side = other work: the chat box's button goes back to Auto.
                ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
                unawaited(askodoxSetSellerMode(ref, seller));
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                child: Text(askodoxSideLabel(seller: seller, te: widget.te),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700, color: active
                            ? (AskodoxLook.fresh ? AskodoxLook.dockInk : AskodoxLook.sheet)
                            : AskodoxLook.text)),
              ),
            ),
          ),
        ),
      );

  Widget _title(String name, {String? line}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: AskodoxLook.fresh ? 21 : 18, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        if (line != null)
          Text(line,
              key: const Key('askodoxMenuShopToday'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      ]);

  Widget _shopPart(bool te, bool signedIn) {
    if (!signedIn) return const SizedBox.shrink();
    final shops = ref.watch(askodoxMyShopsProvider).valueOrNull ?? const [];
    final shop = askodoxPickShop(shops, ref.watch(askodoxMoneyShopProvider));
    final id = shop == null ? null : '${shop['id']}';
    final pair = id == null ? null : ref.watch(askodoxBizHubProvider(id)).valueOrNull;
    final hub = pair?.$2;
    var today = hub == null
        ? null
        : '${askodoxWords(te, 'అమ్మకం', 'Sales')} ${askodoxPaise(askodoxPosInt(askodoxPosMap(hub['sales'])['paise']))} · '
            '${askodoxWords(te, 'బాకీ', 'Dues')} ${askodoxPaise(askodoxPosInt(askodoxPosMap(hub['dues'])['paise']))} · '
            '${askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders')} ${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}';
    // New look: the day's sales stand big on Home; what still waits (dues, orders) stays in sight here. Money only for a
    // person the owner lets see reports.
    if (AskodoxLook.fresh && hub != null) {
      final money = askodoxBizAllowed('reports', pair!.$1);
      today = '${money ? '${askodoxWords(te, 'బాకీ', 'Dues')} ${askodoxShortPaise(askodoxPosInt(askodoxPosMap(hub['dues'])['paise']))} · ' : ''}'
          '${askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders')} ${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: const ValueKey('askodoxMenu-shop'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _shops = !_shops),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(
                child: _title(shop == null ? askodoxWords(te, 'ఇంకా షాప్ లేదు', 'No shop yet') : '${shop['name'] ?? ''}',
                    line: today)),
            Icon(_shops ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                color: AskodoxLook.muted, semanticLabel: askodoxWords(te, 'షాప్ మార్చు', 'Change shop')),
          ]),
        ),
      ),
      if (_shops) ...[
        for (final s in shops)
          _line(
            key: ValueKey('askodoxMenuShop-${s['id']}'),
            icon: '${s['id']}' == id ? Icons.check_circle_rounded : Icons.storefront_outlined,
            text: '${s['role']}' == 'owner'
                ? '${s['name'] ?? ''}'
                : '${s['name'] ?? ''} · ${askodoxWords(te, 'నేను ఇక్కడ సిబ్బంది', 'I work here')}',
            onTap: () {
              setState(() => _shops = false);
              if ('${s['id']}' != id) ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
              unawaited(ref.read(askodoxMoneyShopProvider.notifier).choose('${s['id']}'));
            },
          ),
        _line(
          key: const ValueKey('askodoxMenu-mybusiness'),
          icon: Icons.add_rounded,
          text: askodoxWords(te, 'కొత్త షాప్', 'Add a shop'),
          onTap: () => widget.pick('/me/auto-setup'),
        ),
      ],
    ]);
  }

  Widget _line({required Key key, required IconData icon, required String text, required VoidCallback onTap}) => InkWell(
        key: key,
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Icon(icon, size: 22, color: AskodoxLook.accentText),
            const SizedBox(width: 12),
            Expanded(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AskodoxLook.text))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final seller = ref.watch(askodoxSellerModeProvider);
    final user = ref.watch(authSessionProvider).user;
    final signedIn = user != null;
    final profile = ref.watch(askodoxUserProfileProvider).valueOrNull;
    final name = [profile?.name, profile?.lastName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
    final stars = ref.watch(askodoxChatStarsProvider);
    final words = _find.text.trim().toLowerCase();
    final chats = [
      for (final c in ref.watch(askodoxConversationArchiveProvider))
        if (c.title.trim().isNotEmpty && (words.isEmpty || c.title.toLowerCase().contains(words))) c
    ]..sort((a, b) {
        final s = (stars.contains(b.id) ? 1 : 0) - (stars.contains(a.id) ? 1 : 0);
        return s != 0 ? s : b.updatedAt.compareTo(a.updatedAt);
      });

    if (AskodoxLook.fresh) return _freshBox(te, seller: seller, signedIn: signedIn, name: name, chats: chats, stars: stars);
    final few = !_allChats && words.isEmpty;
    final shownChats = chats.take(few ? _fewChats : 60).toList();

    final box = Material(
      key: Key(widget.docked ? 'askodoxMenuDocked' : 'askodoxMenuBox'),
      color: AskodoxLook.bgTop,
      borderRadius: widget.docked ? null : const BorderRadius.vertical(bottom: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        bottom: widget.docked,
        child: Column(
            mainAxisSize: widget.docked ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, widget.docked ? 16 : 4, 0),
            child: Row(children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(28)),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(children: [_side(false, !seller), _side(true, seller)]),
                  ),
                ),
              ),
              if (!widget.docked)
                IconButton(
                  key: const Key('askodoxMenuClose'),
                  tooltip: askodoxWords(te, 'మూసేయండి', 'Close'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: AskodoxLook.text),
                ),
            ]),
          ),
          // On a phone the box is only as tall as its lines; with all chats open it grows and scrolls.
          Flexible(
            fit: widget.docked ? FlexFit.tight : FlexFit.loose,
            child: ListView(
                shrinkWrap: !widget.docked,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                children: [
              if (seller)
                _shopPart(te, signedIn)
              else if (name.isNotEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: _title(name)),
              Divider(color: AskodoxLook.line, height: 17),
              TextField(
                key: const Key('askodoxMenuFindChat'),
                controller: _find,
                onChanged: (_) => setState(() {}),
                style: TextStyle(fontSize: 15, color: AskodoxLook.text),
                decoration: InputDecoration(
                  hintText: askodoxWords(te, 'పాత చాట్ వెతకండి', 'Find an old chat'),
                  hintStyle: TextStyle(color: AskodoxLook.muted),
                  prefixIcon: Icon(Icons.search_rounded, color: AskodoxLook.muted),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
              Row(children: [
                Expanded(
                    child: Text(askodoxWords(te, 'ఇటీవలి చాట్లు', 'Recent chats'),
                        key: const Key('askodoxMenuRecent'), style: TextStyle(fontSize: 14, color: AskodoxLook.muted))),
                if (ref.watch(askodoxSavedOptionsProvider).isNotEmpty) TextButton(
                  key: const ValueKey('askodoxMenu-saved'),
                  onPressed: () => widget.pick('/me/saved'),
                  child: Text(askodoxWords(te, 'దాచినవి ›', 'Saved ›'), style: TextStyle(color: AskodoxLook.accentText)),
                ),
              ]),
              if (chats.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                      words.isEmpty
                          ? askodoxWords(te, 'ఇంకా చాట్స్ లేవు.', 'No chats yet.')
                          : askodoxWords(te, 'ఆ మాటతో చాట్ దొరకలేదు.', 'No chat has that word.'),
                      style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
                ),
              for (final (i, c) in shownChats.indexed)
                Row(children: [
                  Expanded(
                    child: InkWell(
                      key: ValueKey('askodoxMenuRecent-$i'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.pick('$askodoxRestoreChatPrefix${c.id}'),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(c.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 16, color: AskodoxLook.text)),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('askodoxMenuStar-$i'),
                    tooltip: askodoxWords(te, 'నచ్చినది', 'Star'),
                    onPressed: () => ref.read(askodoxChatStarsProvider.notifier).toggle(c.id),
                    icon: Icon(stars.contains(c.id) ? Icons.star_rounded : Icons.star_border_rounded,
                        size: 20, color: stars.contains(c.id) ? AskodoxLook.accentInk : AskodoxLook.muted),
                  ),
                ]),
              if (words.isEmpty && chats.length > _fewChats)
                InkWell(
                  key: const Key('askodoxMenuAllChats'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _allChats = !_allChats),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                            _allChats
                                ? askodoxWords(te, 'తక్కువ చూపించు', 'Show less')
                                : askodoxWords(te, 'పాత చాట్లన్నీ చూపించు', 'Show all old chats'),
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
                      ),
                      Icon(_allChats ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AskodoxLook.accentText),
                    ]),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Wrap(spacing: 10, runSpacing: 8, alignment: WrapAlignment.spaceBetween, children: [
              if (signedIn)
                FilledButton.icon(
                  key: const ValueKey('askodoxMenu-newchat'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accent,
                      foregroundColor: AskodoxLook.onAccent,
                      minimumSize: const Size(48, 52)),
                  onPressed: () => widget.pick(askodoxNewChatMenuValue),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(askodoxWords(te, 'కొత్త చాట్', 'New chat')),
                )
              else
                FilledButton.icon(
                  key: const ValueKey('askodoxMenu-signin'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accent,
                      foregroundColor: AskodoxLook.onAccent,
                      minimumSize: const Size(48, 52)),
                  onPressed: () => widget.pick('/onboarding?signin=1'),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(askodoxWords(te, 'సైన్ ఇన్', 'Sign in')),
                ),
              OutlinedButton.icon(
                key: const ValueKey('askodoxMenu-settings'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: AskodoxLook.text,
                    backgroundColor: AskodoxLook.sheet,
                    side: BorderSide(color: AskodoxLook.line),
                    minimumSize: const Size(48, 52)),
                onPressed: () => widget.pick(askodoxOneSettingsRoute),
                icon: const Icon(Icons.settings_outlined),
                label: Text(askodoxWords(te, 'సెట్టింగ్స్', 'Settings')),
              ),
            ]),
          ),
        ]),
      ),
    );
    return widget.docked ? box : Align(alignment: Alignment.topCenter, child: box);
  }

  /// The new look's drawer (owner 2026-12-27, docs/designs/new-look): the side, the shop, the newest five chats, everything
  /// older under "చరిత్ర అంతా" (with search, stars and saved), the person + Settings at the bottom. The new-chat pen is in
  /// the header, today's numbers are on Home: neither is repeated here.
  static const _freshChats = 5;

  Widget _freshBox(bool te,
      {required bool seller,
      required bool signedIn,
      required String name,
      required List<AskodoxConversationSnapshot> chats,
      required Set<String> stars}) {
    final docked = widget.docked;
    final all = _allChats;
    final shown = chats.take(all ? 60 : _freshChats).toList();
    final first = name.trim().isEmpty ? '' : name.trim().characters.first;
    final box = Material(
      key: Key(docked ? 'askodoxMenuDocked' : 'askodoxMenuBox'),
      color: AskodoxLook.bg,
      borderRadius: docked ? null : const BorderRadius.horizontal(right: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: DecoratedBox(
              decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(28)),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(children: [_side(false, !seller), _side(true, seller)]),
              ),
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 12), children: [
              if (seller) _shopPart(te, signedIn),
              if (seller && signedIn) Divider(color: AskodoxLook.line, height: 17) else const SizedBox(height: 8),
              if (all)
                TextField(
                  key: const Key('askodoxMenuFindChat'),
                  controller: _find,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: 16, color: AskodoxLook.text),
                  decoration: InputDecoration(
                    hintText: askodoxWords(te, 'పాత చాట్ వెతకండి', 'Find an old chat'),
                    hintStyle: TextStyle(color: AskodoxLook.muted),
                    prefixIcon: Icon(Icons.search_rounded, color: AskodoxLook.muted),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                ),
              Row(children: [
                Expanded(
                    child: Text(
                        all ? askodoxWords(te, 'చరిత్ర', 'History') : askodoxWords(te, 'ఇటీవలి చాట్లు', 'Recent chats'),
                        key: const Key('askodoxMenuRecent'),
                        style: TextStyle(fontSize: 15, color: AskodoxLook.muted))),
                if (all && ref.watch(askodoxSavedOptionsProvider).isNotEmpty)
                  TextButton(
                    key: const ValueKey('askodoxMenu-saved'),
                    onPressed: () => widget.pick('/me/saved'),
                    child: Text(askodoxWords(te, 'దాచినవి', 'Saved'), style: TextStyle(color: AskodoxLook.accentText)),
                  ),
              ]),
              if (chats.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                      _find.text.trim().isEmpty
                          ? askodoxWords(te, 'ఇంకా చాట్స్ లేవు.', 'No chats yet.')
                          : askodoxWords(te, 'ఆ మాటతో చాట్ దొరకలేదు.', 'No chat has that word.'),
                      style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
                ),
              for (final (i, c) in shown.indexed)
                Row(children: [
                  Expanded(
                    child: InkWell(
                      key: ValueKey('askodoxMenuRecent-$i'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.pick('$askodoxRestoreChatPrefix${c.id}'),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 50),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(c.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 18, color: AskodoxLook.text)),
                        ),
                      ),
                    ),
                  ),
                  if (all)
                    IconButton(
                      key: ValueKey('askodoxMenuStar-$i'),
                      tooltip: askodoxWords(te, 'నచ్చినది', 'Star'),
                      onPressed: () => ref.read(askodoxChatStarsProvider.notifier).toggle(c.id),
                      icon: Icon(stars.contains(c.id) ? Icons.star_rounded : Icons.star_border_rounded,
                          size: 20, color: stars.contains(c.id) ? AskodoxLook.accentInk : AskodoxLook.muted),
                    ),
                ]),
              if (chats.isNotEmpty || all || ref.watch(askodoxSavedOptionsProvider).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OutlinedButton(
                    key: const Key('askodoxMenuAllChats'),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(54),
                        backgroundColor: AskodoxLook.sheet,
                        foregroundColor: AskodoxLook.text,
                        side: BorderSide(color: AskodoxLook.line, width: 1.5),
                        shape: const StadiumBorder()),
                    onPressed: () => setState(() {
                      _allChats = !_allChats;
                      if (!_allChats) _find.clear();
                    }),
                    child: Row(children: [
                      Icon(Icons.history_rounded, size: 23, color: AskodoxLook.accentText),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(
                              all ? askodoxWords(te, 'తక్కువ చూపించు', 'Show less') : askodoxWords(te, 'చరిత్ర అంతా', 'All history'),
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                      Icon(all ? Icons.expand_less_rounded : Icons.chevron_right_rounded, color: AskodoxLook.muted),
                    ]),
                  ),
                ),
            ]),
          ),
          Divider(color: AskodoxLook.line, height: 1),
          if (signedIn)
            InkWell(
              key: const ValueKey('askodoxMenu-settings'),
              onTap: () => widget.pick(askodoxOneSettingsRoute),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                child: Row(children: [
                  CircleAvatar(
                    radius: 23,
                    backgroundColor: AskodoxLook.accent,
                    child: first.isEmpty
                        ? const Icon(Icons.person_rounded, color: AskodoxLook.onAccent)
                        : Text(first,
                            style: const TextStyle(
                                fontSize: 21, fontWeight: FontWeight.w700, color: AskodoxLook.onAccent)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AskodoxLook.text))),
                  const SizedBox(width: 8),
                  Icon(Icons.tune_rounded, size: 24, color: AskodoxLook.text),
                  const SizedBox(width: 8),
                  Text(askodoxWords(te, 'సెట్టింగ్స్', 'Settings'),
                      style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
                ]),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Row(children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('askodoxMenu-signin'),
                    style: FilledButton.styleFrom(minimumSize: const Size(48, 52), shape: const StadiumBorder()),
                    onPressed: () => widget.pick('/onboarding?signin=1'),
                    child: Text(askodoxWords(te, 'సైన్ ఇన్', 'Sign in')),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const ValueKey('askodoxMenu-settings'),
                  tooltip: askodoxWords(te, 'సెట్టింగ్స్', 'Settings'),
                  constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
                  onPressed: () => widget.pick(askodoxOneSettingsRoute),
                  icon: Icon(Icons.tune_rounded, color: AskodoxLook.text),
                ),
              ]),
            ),
        ]),
      ),
    );
    if (docked) return box;
    // The page stays in sight on the right; ✕ stands on it, and a tap anywhere there closes the drawer too.
    return LayoutBuilder(builder: (context, room) {
      final wide = (room.maxWidth - 54).clamp(220.0, 360.0);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: wide, height: room.maxHeight, child: box),
        SafeArea(
          child: Material(
            type: MaterialType.transparency,
            child: IconButton(
              key: const Key('askodoxMenuClose'),
              tooltip: askodoxWords(te, 'మూసేయండి', 'Close'),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, color: AskodoxLook.dockInk, size: 28),
            ),
          ),
        ),
      ]);
    });
  }
}
