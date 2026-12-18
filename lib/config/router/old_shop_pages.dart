import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Owner 2026-12-18 ("అవన్నీ పాత పేజీలు మొత్తం తీసేసేయండి, కొత్తవే ఉంచండి"): the old shop pages are gone. Their jobs
/// live in the step groups on the shop side page, so an old link, push, chat card or button lands there instead:
/// `/biz/<id>` (old hub), `/biz/<id>/<group>` (old group pages) and `/pos/<id>` (old shop dashboard) open
/// `/mode?shop=<id>`; `/pos` (old "which shop?") and `/me/business` without `new=1` (old "My business") open
/// `/mode?seller=1`. `/me/business?new=1` (a new shop) stays.
/// The shop side with one shop in view (what the old pages' buttons open now).
String askodoxShopSideRoute(String businessId) => '/mode?shop=${Uri.encodeQueryComponent(businessId)}';

/// What an old shop page's route builds now: nothing of its own -- on the first frame it switches to the shop side
/// with `go` (the side page is a bottom-bar tab, so it is never pushed on top of another page).
class AskodoxOldShopPageHop extends StatefulWidget {
  const AskodoxOldShopPageHop({super.key, required this.to});
  final String to;

  @override
  State<AskodoxOldShopPageHop> createState() => _AskodoxOldShopPageHopState();
}

class _AskodoxOldShopPageHopState extends State<AskodoxOldShopPageHop> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) GoRouter.of(context).go(widget.to);
    });
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(key: Key('askodoxOldShopPageHop'), body: Center(child: CircularProgressIndicator()));
}
