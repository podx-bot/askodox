import '../../../core/net/outbound_clicks.dart';
import '../../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../companion/companion_hub.dart';
import '../../matching/data/universal_match_repository.dart';
import '../application/conversation_archive.dart';
import '../data/askodox_video_service.dart';
import 'video_study_panel.dart';
import '../../../shared/widgets/askodox_page_chat_bar.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/net_picture.dart';

/// What the viewer returns when the user wants to discuss the video.
const askodoxVideoAskResult = 'ask';

/// The video page's own chat bar: a typed question ("chat:"), the mic
/// ("voice") or an attachment (`action:<camera|photos|video|files>`) goes
/// back to the SAME conversation, with this video as the topic.
const askodoxVideoChatPrefix = 'chat:';
const askodoxVideoVoiceResult = 'voice';
const askodoxVideoActionPrefix = 'action:';

/// The chat request a video page result asks for (null = nothing to do).
AskodoxChatRequest? askodoxVideoChatRequest(String? result, {required String title}) {
  if (result == null) return null;
  if (result == askodoxVideoVoiceResult) return AskodoxChatRequest.voice();
  if (result.startsWith(askodoxVideoActionPrefix)) {
    final name = result.substring(askodoxVideoActionPrefix.length);
    for (final action in AskodoxHubAction.values) {
      if (action.name == name) return AskodoxChatRequest.action(action);
    }
    return null;
  }
  if (result.startsWith(askodoxVideoChatPrefix)) {
    final text = result.substring(askodoxVideoChatPrefix.length).trim();
    if (text.isEmpty) return null;
    final topic = title.trim();
    return AskodoxChatRequest.ask(topic.isEmpty ? text : '$text (about the video "$topic")');
  }
  if (result.startsWith(askodoxVideoFollowUpPrefix)) {
    final ask = result.substring(askodoxVideoFollowUpPrefix.length).trim();
    return ask.isEmpty ? null : AskodoxChatRequest.ask(ask, search: true);
  }
  return null;
}

/// Embeddable URL for a video page: YouTube watch/short/youtu.be links use
/// the privacy-friendly inline player; other hosts load their page.
Uri askodoxVideoEmbedUri(String url) {
  final uri = Uri.tryParse(url.trim()) ?? Uri();
  final host = uri.host.toLowerCase();
  String? id;
  if (host.endsWith('youtu.be')) {
    id = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
  } else if (host.endsWith('youtube.com')) {
    if (uri.pathSegments.isNotEmpty &&
        (uri.pathSegments.first == 'shorts' || uri.pathSegments.first == 'embed') &&
        uri.pathSegments.length > 1) {
      id = uri.pathSegments[1];
    } else {
      id = uri.queryParameters['v'];
    }
  }
  if (id != null && RegExp(r'^[A-Za-z0-9_-]{6,20}$').hasMatch(id)) {
    return Uri.parse('https://www.youtube-nocookie.com/embed/$id?autoplay=1&playsinline=1&rel=0');
  }
  return uri;
}

/// The site ASKODOX identifies itself as when embedding a player.
const askodoxEmbedOrigin = 'https://askodox.com';

/// YouTube refuses embeds that do not say who embeds them ("Error 153 --
/// video player configuration error"). A YouTube embed therefore carries
/// `origin` + `widget_referrer` and is requested with a matching Referer;
/// other players are left untouched. Videos whose owner disabled embedding
/// still fail on YouTube's side -- the viewer keeps "Open original".
Uri askodoxEmbedWithOrigin(Uri uri) {
  final host = uri.host.toLowerCase();
  final youtube = host.endsWith('youtube-nocookie.com') || host.endsWith('youtube.com');
  if (!youtube || !uri.path.startsWith('/embed/')) return uri;
  return uri.replace(queryParameters: {
    ...uri.queryParameters,
    'origin': askodoxEmbedOrigin,
    'widget_referrer': askodoxEmbedOrigin,
    'enablejsapi': '0',
  });
}

/// Headers the embed request carries (the Referer YouTube checks).
Map<String, String> askodoxEmbedHeaders(Uri uri) {
  final host = uri.host.toLowerCase();
  return host.contains('youtube') ? const {'Referer': '$askodoxEmbedOrigin/'} : const {};
}

/// Builds the in-app player. Overridable so widget tests (which have no
/// platform WebView) can assert what would be embedded.
final askodoxVideoEmbedBuilderProvider = Provider<Widget Function(Uri uri)>(
  (ref) => (uri) => _WebVideoEmbed(uri: uri),
);

class _WebVideoEmbed extends StatefulWidget {
  const _WebVideoEmbed({required this.uri});
  final Uri uri;

  @override
  State<_WebVideoEmbed> createState() => _WebVideoEmbedState();
}

class _WebVideoEmbedState extends State<_WebVideoEmbed> {
  late final Uri _uri = askodoxEmbedWithOrigin(widget.uri);
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(Colors.black)
    ..loadRequest(_uri, headers: askodoxEmbedHeaders(_uri));

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}

/// A follow-up chosen in the viewer ("Find near me", "Show deals"...): the
/// viewer pops with `follow:<text>` and the chat sends that text in the SAME
/// conversation through the same discovery.
const askodoxVideoFollowUpPrefix = 'follow:';

/// The video's disclosure in the conversation language (the backend sends
/// the English wording; Telugu is shown for the ones ASKODOX writes).
String askodoxVideoDisclosure(String? disclosure, {bool telugu = false}) {
  final text = disclosure?.trim() ?? '';
  // Owner 2026-12-15: a commission link carries the one word "Affiliate" on the card and "Affiliate link" in
  // Details; the full explanation is on the website's affiliate-disclosure page.
  if (askodoxAffiliateDisclosures.contains(text)) return askodoxShopLinkNote(telugu: telugu);
  if (!telugu) return text;
  return switch (text) {
    "Creator's opinion -- not verified by ASKODOX" => 'క్రియేటర్ అభిప్రాయం -- ASKODOX ధృవీకరించలేదు',
    'Includes paid promotion (declared on YouTube)' => 'చెల్లింపు ప్రమోషన్ ఉంది (YouTubeలో ప్రకటించారు)',
    'From the business' => 'వ్యాపారం నుండి',
    "Creator's opinion" => 'క్రియేటర్ అభిప్రాయం',
    'Sponsored' => 'స్పాన్సర్డ్',
    'Promoted' => 'ప్రమోట్ చేయబడింది',
    _ => text,
  };
}

/// The backend's wordings for a commission link (the card shows only the "Affiliate" badge for them).
const askodoxAffiliateDisclosures = {
  'Affiliate link',
  'Affiliate -- ASKODOX may earn a commission',
  'Affiliate link -- ASKODOX may earn a commission if you buy.',
};

/// True when the "Affiliate" badge already says it all: no second line under the card. Partner campaigns
/// (finance, app install, referral) and videos keep their own longer notice.
bool askodoxAffiliateBadgeIsEnough(String? disclosure) {
  final text = disclosure?.trim() ?? '';
  return text.isEmpty || askodoxAffiliateDisclosures.contains(text) ||
      text.startsWith('Partner link -- ASKODOX may earn a commission.');
}

/// The Details line of a commission link. Owner 2026-12-15: the app says only "Affiliate link"; how it works and who
/// earns is explained on the website (Terms + askodox.com/affiliate-disclosure). The word itself always stays.
String askodoxShopLinkNote({bool telugu = false}) =>
    telugu ? 'Affiliate లింక్' : 'Affiliate link';

String _serviceAsk(String service) =>
    service.trim().toLowerCase().endsWith('service') ? service.trim() : '${service.trim()} service';

/// Contextual next steps for a video: local / deals / compare / reviews and
/// used (products) or a local service (services). Pure, so it is testable.
List<({String action, String label, String ask, String event})> askodoxVideoNextSteps(UniversalMatch video,
    {bool telugu = false}) {
  // Only a STRUCTURED product / service the backend linked to the video is
  // searched. The raw video title (often another language or clickbait) is
  // never sent as a search -- it could be misread as a translation or an
  // unrelated request (real-phone regression).
  final String? linked = video.relatedServices.isNotEmpty
      ? video.relatedServices.first
      : video.relatedProducts.isNotEmpty
          ? video.relatedProducts.first
          : null;
  if (linked == null || linked.trim().isEmpty) return const [];
  final subject = linked.trim();
  final steps = <({String action, String label, String ask, String event})>[
    (action: 'find_local', label: telugu ? 'దగ్గరలో కనుగొనండి' : 'Find near me', ask: '$subject near me',
     event: 'video_local_search'),
    if (video.relatedServices.isNotEmpty)
      (action: 'local_service', label: telugu ? 'స్థానిక సేవ' : 'Book a local service',
       ask: '${_serviceAsk(video.relatedServices.first)} near me', event: 'video_service_click'),
    (action: 'deals', label: telugu ? 'డీల్స్ చూపించండి' : 'Show deals', ask: '$subject offers',
     event: 'video_product_click'),
    (action: 'compare', label: telugu ? 'పోల్చండి' : 'Compare', ask: 'Compare $subject with alternatives',
     event: 'video_product_click'),
    if (video.relatedServices.isEmpty)
      (action: 'used', label: telugu ? 'వాడినది / తక్కువ ధర' : 'Used / cheaper', ask: 'used $subject',
       event: 'video_product_click'),
    (action: 'reviews', label: telugu ? 'రివ్యూలు' : 'More reviews', ask: '$subject reviews',
     event: 'video_product_click'),
  ];
  return steps;
}

/// Plays a result video INSIDE ASKODOX where the platform offers an
/// official embed; otherwise it says so and opens the video in its own app
/// / web page. Back returns to the same chat position (the chat stays
/// mounted underneath); the user can ask ASKODOX about the video or pick a
/// next step, both in the same conversation.
class AskodoxVideoViewerScreen extends ConsumerStatefulWidget {
  const AskodoxVideoViewerScreen(
      {super.key, required this.video, this.telugu = false, this.related = const [], this.lang});

  final UniversalMatch video;
  final bool telugu;

  /// Other videos from the same results: shown under the description and
  /// played with this same in-app viewer.
  final List<UniversalMatch> related;

  /// The conversation language (te / hi / en); defaults from [telugu].
  final String? lang;

  @override
  ConsumerState<AskodoxVideoViewerScreen> createState() => _AskodoxVideoViewerScreenState();
}

class _AskodoxVideoViewerScreenState extends ConsumerState<AskodoxVideoViewerScreen> {
  UniversalMatch get video => widget.video;
  bool get telugu => widget.telugu;
  String get _lang => widget.lang ?? (telugu ? 'te' : 'en');

  /// Jump-to-timestamp: the embed reloads at this second.
  int? _start;
  bool _descriptionOpen = false;

  Uri? _withStart(Uri? uri) {
    if (uri == null || _start == null) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, 'start': '$_start', 'autoplay': '1'});
  }

  void _openRelated(UniversalMatch other) {
    Navigator.of(context).pushReplacement(MaterialPageRoute<String>(
      builder: (_) => AskodoxVideoViewerScreen(
        video: other,
        telugu: telugu,
        lang: widget.lang,
        related: [video, ...widget.related.where((m) => m.id != other.id)],
      ),
    ));
  }

  /// Reviewed (Command Center) videos carry the backend's embed decision;
  /// web-found videos keep the YouTube-or-page behaviour.
  Uri? get _embed {
    if (video.videoId != null) {
      final embed = video.embedUrl?.trim() ?? '';
      return embed.isEmpty ? null : Uri.tryParse(embed);
    }
    final url = video.destinationUrl ?? '';
    return url.isEmpty ? null : askodoxVideoEmbedUri(url);
  }

  @override
  void initState() {
    super.initState();
    final service = ref.read(askodoxVideoServiceProvider);
    service.track('video_open', video.videoId);
    if (_embed != null) service.track('video_watch_start', video.videoId);
  }

  void _follow(({String action, String label, String ask, String event}) step) {
    ref.read(askodoxVideoServiceProvider).track(step.event, video.videoId);
    Navigator.of(context).pop('$askodoxVideoFollowUpPrefix${step.ask}');
  }

  Future<void> _openOriginal() async {
    final url = video.destinationUrl ?? '';
    if (url.isEmpty) return;
    if (video.affiliate) ref.read(askodoxVideoServiceProvider).track('video_affiliate_click', video.videoId);
    await askodoxOpenOutside(context, Uri.parse(url), source: AskodoxOutSource.video, partner: video.affiliate);
  }

  String get _platformName {
    final p = (video.videoPlatform ?? video.sourceName ?? '').trim();
    return p.isEmpty ? (telugu ? 'యాప్' : 'its app') : p[0].toUpperCase() + p.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final url = video.destinationUrl ?? '';
    final embed = _withStart(_embed);
    final label = video.paidPlacementLabel;
    final disclosure = label == 'Affiliate' && askodoxAffiliateBadgeIsEnough(video.disclosure)
        ? ''
        : askodoxVideoDisclosure(video.disclosure, telugu: telugu);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AskodoxAppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(video.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Column(children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: embed != null
                ? KeyedSubtree(
                    key: ValueKey('askodoxVideoEmbed${_start == null ? '' : '-$_start'}'),
                    child: ref.watch(askodoxVideoEmbedBuilderProvider)(embed),
                  )
                : Container(
                    key: const Key('askodoxVideoNoEmbed'),
                    color: const Color(0xFF10204A),
                    padding: const EdgeInsets.all(20),
                    alignment: Alignment.center,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.smart_display_rounded, color: Colors.white70, size: 42),
                      const SizedBox(height: 10),
                      Text(
                        telugu
                            ? 'ఈ వీడియోను ఇక్కడ ప్లే చేయడానికి $_platformName అనుమతించదు.'
                            : '$_platformName does not allow playing this video inside ASKODOX.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        key: const Key('askodoxVideoOpenInApp'),
                        onPressed: url.isEmpty ? null : _openOriginal,
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(telugu ? '$_platformNameలో చూడండి' : 'Watch in $_platformName'),
                      ),
                    ]),
                  ),
          ),
          Expanded(
            child: ColoredBox(
              color: Colors.white,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text(video.title,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFF10204A))),
                const SizedBox(height: 6),
                Text(
                  [
                    if (video.sourceName?.isNotEmpty == true) video.sourceName!,
                    if (video.duration?.isNotEmpty == true) video.duration!,
                  ].join(' • '),
                  style: const TextStyle(color: Color(0xFF667085), fontWeight: FontWeight.w700),
                ),
                if (label != null || disclosure.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (label != null)
                      Container(
                        key: const Key('askodoxVideoPaidLabel'),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                            color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(6)),
                        child: Text(label,
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF9A5B00))),
                      ),
                    if (disclosure.isNotEmpty)
                      Text(disclosure,
                          key: const Key('askodoxVideoDisclosure'),
                          style: const TextStyle(fontSize: 12, color: Color(0xFF667085))),
                  ]),
                ],
                // A short preview of the description; the rest on demand, so
                // the related videos stay visible without scrolling.
                if (video.subtitle?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: 10),
                  Text(video.subtitle!,
                      key: const Key('askodoxVideoDescription'),
                      maxLines: _descriptionOpen ? null : 3,
                      overflow: _descriptionOpen ? TextOverflow.visible : TextOverflow.ellipsis,
                      style: const TextStyle(height: 1.35)),
                  if (video.subtitle!.trim().length > 140 || video.subtitle!.contains('\n'))
                    TextButton(
                      key: Key(_descriptionOpen ? 'askodoxVideoDescLess' : 'askodoxVideoDescMore'),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 30)),
                      onPressed: () => setState(() => _descriptionOpen = !_descriptionOpen),
                      child: Text(_descriptionOpen
                          ? (telugu ? 'తక్కువ చూపించు' : 'Show less')
                          : (telugu ? 'మరింత / వివరణ' : 'More / Description')),
                    ),
                ],
                if (widget.related.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(telugu ? 'సంబంధిత / తదుపరి వీడియోలు' : 'Related / Next videos',
                      style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF10204A))),
                  const SizedBox(height: 6),
                  for (final other in widget.related.take(6))
                    InkWell(
                      key: ValueKey('askodoxRelatedVideo-${other.id}'),
                      onTap: () => _openRelated(other),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 96,
                              height: 54,
                              child: other.imageUrl?.trim().isNotEmpty == true
                                  ? AskodoxNetPicture(other.imageUrl!,
                                      width: 96, height: 54, fallback: const ColoredBox(color: Color(0xFF10204A)))
                                  : const ColoredBox(color: Color(0xFF10204A)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(other.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                              Text(
                                [
                                  if (other.sourceName?.isNotEmpty == true) other.sourceName!,
                                  if (other.duration?.isNotEmpty == true) other.duration!,
                                ].join(' • '),
                                style: const TextStyle(color: Color(0xFF667085), fontSize: 12),
                              ),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                ],
                const SizedBox(height: 12),
                // ASKODOX Video Study: only for videos up to the study cap;
                // longer ones play normally with a clear note.
                AskodoxVideoStudyPanel(
                  videoRef: video.videoId,
                  durationSeconds: askodoxDurationSeconds(video.duration),
                  lang: _lang,
                  onJump: (seconds) => setState(() => _start = seconds),
                  onFollow: (ask) {
                    ref.read(askodoxVideoServiceProvider).track('video_contact', video.videoId);
                    Navigator.of(context).pop('$askodoxVideoFollowUpPrefix$ask');
                  },
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('askodoxVideoAsk'),
                  // Back to the same chat with this video as the topic.
                  onPressed: () => Navigator.of(context).pop(askodoxVideoAskResult),
                  icon: const Icon(Icons.forum_outlined),
                  label: Text(telugu ? 'చాట్‌లో చర్చించండి' : 'Discuss in chat'),
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final step in askodoxVideoNextSteps(video, telugu: telugu))
                    ActionChip(
                      key: Key('askodoxVideoNext_${step.action}'),
                      label: Text(step.label),
                      onPressed: () => _follow(step),
                    ),
                ]),
                const SizedBox(height: 8),
                TextButton.icon(
                  key: const Key('askodoxVideoOpenOriginal'),
                  onPressed: url.isEmpty ? null : _openOriginal,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(telugu ? 'అసలు పేజీ తెరవండి' : 'Open original'),
                ),
              ]),
            ),
          ),
          _AskodoxVideoChatBar(telugu: telugu),
        ]),
      ),
    );
  }
}

/// Type, speak or attach from the video page; the conversation continues in
/// Main Chat (one chat engine, one voice path, one attachment pipeline).
class _AskodoxVideoChatBar extends StatefulWidget {
  const _AskodoxVideoChatBar({required this.telugu});

  final bool telugu;

  @override
  State<_AskodoxVideoChatBar> createState() => _AskodoxVideoChatBarState();
}

class _AskodoxVideoChatBarState extends State<_AskodoxVideoChatBar> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop('$askodoxVideoChatPrefix$text');
  }

  Future<void> _attach() async {
    final te = widget.telugu;
    final choice = await showModalBottomSheet<AskodoxHubAction>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (action, icon, en, tel) in const [
            (AskodoxHubAction.camera, Icons.photo_camera_outlined, 'Camera', 'కెమెరా'),
            (AskodoxHubAction.photos, Icons.photo_library_outlined, 'Photos', 'ఫోటోలు'),
            (AskodoxHubAction.video, Icons.videocam_outlined, 'Video', 'వీడియో'),
            (AskodoxHubAction.files, Icons.attach_file_rounded, 'Files', 'ఫైల్స్'),
          ])
            ListTile(
              key: Key('askodoxVideoAttach_${action.name}'),
              leading: Icon(icon),
              title: Text(te ? tel : en),
              onTap: () => Navigator.of(context).pop(action),
            ),
        ]),
      ),
    );
    if (choice != null && mounted) Navigator.of(context).pop('$askodoxVideoActionPrefix${choice.name}');
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.telugu;
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        // Owner 2026-12-12: the same Claude-style bar as every chat box. The mic hands the voice back to the chat about
        // this video (as before); the round button is Send.
        child: AskodoxPageChatBar(
          keyPrefix: 'askodoxVideoChat',
          fieldKey: const Key('askodoxVideoChatInput'),
          sendKey: const Key('askodoxVideoSend'),
          micKey: const Key('askodoxVideoMic'),
          alsoKeys: const {'plus': Key('askodoxVideoAttach')},
          controller: _text,
          lang: te ? 'te' : 'en',
          talk: false,
          clearOnSend: false,
          hint: askodoxWords(te, 'ఈ వీడియో గురించి అడగండి…', 'Ask about this video…'),
          onPlus: _attach,
          onMic: () => Navigator.of(context).pop(askodoxVideoVoiceResult),
          onSend: (_) => _send(),
        ),
      ),
    );
  }
}
