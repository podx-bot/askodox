import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/i18n/app_words.dart';
import '../../core/net/outbound_clicks.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/page_loading.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';

/// What a tapped link of ours opens (core/navigation/link_door.dart): a shop's link = that shop's menu, ready to order; an order, an
/// item or a video = its own page, here in the app.
class AskodoxLinkOpenScreen extends ConsumerStatefulWidget {
  const AskodoxLinkOpenScreen({super.key, this.shop = '', this.page = ''});
  final String shop;
  final String page;

  @override
  ConsumerState<AskodoxLinkOpenScreen> createState() => _LinkOpenState();
}

/// Only these pages of ours are shown here; anything else asked for is refused.
final _ours = RegExp(r'^/(s/[a-z0-9-]{2,40}/o/[A-Za-z0-9_-]{10,64}|s/[a-z0-9-]{2,40}|p/[0-9]{1,12}|v/[A-Za-z0-9_-]{2,64})$');

class _LinkOpenState extends ConsumerState<AskodoxLinkOpenScreen> {
  String _show = '';
  Object? _error;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    if (widget.shop.isEmpty) {
      _ours.hasMatch(widget.page) ? _show = widget.page : _gone = true;
    } else {
      unawaited(_shop());
    }
  }

  Future<void> _shop() async {
    try {
      final got = await ref.read(askodoxPosRepositoryProvider).shopOfLink(widget.shop);
      if (!mounted) return;
      final id = '${got['business_id'] ?? ''}';
      if (id.isEmpty) {
        setState(() => _gone = true);
      } else if (got['menu'] == false) {
        setState(() => _show = '/s/${got['slug']}'); // the owner shows no menu on the link: call, map, WhatsApp are there
      } else {
        context.pushReplacement('/order-desk?code=${Uri.encodeQueryComponent(id)}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    if (_show.isNotEmpty) return AskodoxOurPage(path: _show);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షాప్', 'Shop'))),
      body: _gone
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(askodoxWords(te, 'ఈ లింక్ ఇప్పుడు పనిచేయడం లేదు. పంపిన వాళ్ళని కొత్త లింక్ అడగండి.', 'This link does not work any more. Ask who sent it for the new one.'),
                      key: const Key('askodoxLinkGone'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: () => context.go('/'), child: Text(askodoxWords(te, 'హోమ్‌కి', 'Home'))),
                ]),
              ))
          : _error != null
              ? AskodoxPosError(
                  error: _error!,
                  onRetry: () {
                    setState(() => _error = null);
                    unawaited(_shop());
                  })
              : const AskodoxPageLoading(),
    );
  }
}

/// A page of askodox.com inside the app. Calls, payments, WhatsApp, maps, files and other sites open where they always do.
class AskodoxOurPage extends StatefulWidget {
  const AskodoxOurPage({super.key, required this.path});
  final String path;

  /// Tests put a plain box here: the phone's web view is not there.
  static Widget Function(Uri url)? standIn;

  @override
  State<AskodoxOurPage> createState() => _OurPageState();
}

/// May [uri] be shown here, or does the phone open it? Our own `/go/map`, `/p/<id>/buy` stay: they lead on to the map or the store,
/// and THAT opens outside. Given to the phone they would come straight back to ASKODOX as a tapped link.
bool askodoxStaysHere(Uri uri) => uri.scheme == 'https' && uri.host == 'askodox.com' && !uri.path.endsWith('.pdf');

class _OurPageState extends State<AskodoxOurPage> {
  late final Uri _url = Uri.parse('https://askodox.com${widget.path}');
  WebViewController? _web;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (AskodoxOurPage.standIn == null) _start();
  }

  void _start() {
    _web = WebViewController()
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          final to = Uri.tryParse(r.url);
          if (to == null || askodoxStaysHere(to)) return to == null ? NavigationDecision.prevent : NavigationDecision.navigate;
          unawaited(askodoxOpenOutside(context, to, source: 'our_page'));
          return NavigationDecision.prevent;
        },
        onWebResourceError: (e) {
          if (mounted && e.isForMainFrame == true) setState(() => _failed = true);
        },
      ))
      ..loadRequest(_url);
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final stand = AskodoxOurPage.standIn;
    return Scaffold(
      appBar: AskodoxAppBar(
          title: Text(widget.path.startsWith('/p/')
              ? askodoxWords(te, 'వస్తువు', 'Item')
              : widget.path.startsWith('/v/')
                  ? askodoxWords(te, 'వీడియో', 'Video')
                  : widget.path.contains('/o/')
                      ? askodoxWords(te, 'మీ ఆర్డర్', 'Your order')
                      : askodoxWords(te, 'షాప్', 'Shop'))),
      body: _failed
          ? Center(
              child: FilledButton(
                  onPressed: () => setState(() {
                        _failed = false;
                        _start();
                      }),
                  child: Text(askodoxWords(te, 'పేజీ రాలేదు. మళ్ళీ చూడు', 'The page did not come. Try again'))))
          : stand != null
              ? stand(_url)
              : WebViewWidget(controller: _web!),
    );
  }
}
