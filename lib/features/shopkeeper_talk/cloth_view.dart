import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxHushGuide;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'see_on_me.dart';
import '../../shared/widgets/net_picture.dart';
import '../../shared/widgets/teach_card.dart';

/// The language the words are written in, by their letters.
String askodoxClothLanguage(String words) => RegExp(r'[\u0C00-\u0C7F]').hasMatch(words)
    ? 'te'
    : RegExp(r'[\u0900-\u097F]').hasMatch(words)
        ? 'hi'
        : 'en';

/// Draws one 360 view; [onEvent] gets 'ready' (with the front picture when it was asked for) or 'failed'.
typedef AskodoxClothCanvas = Widget Function(String view, {required bool shot, required void Function(String event, String message) onEvent});

/// The page the server gives (`/api/cloth-view/{id}`), in the phone's own web view: WebGL, no picture maker, no new plugin.
final askodoxClothCanvasProvider = Provider<AskodoxClothCanvas>((ref) {
  final base = ref.watch(appConfigProvider).apiBaseUrl;
  return (view, {required shot, required onEvent}) => AskodoxPageWeb(
      key: ValueKey('cloth-$view'), url: (base ?? Uri.parse('https://admin.askodox.com')).resolve('/api/cloth-view/$view${shot ? '?shot=1' : ''}'), onEvent: onEvent);
});

/// One page of our own server in the phone's web view, which tells what happened on it (also turn_view.dart).
class AskodoxPageWeb extends StatefulWidget {
  const AskodoxPageWeb({super.key, required this.url, required this.onEvent});
  final Uri url;
  final void Function(String event, String message) onEvent;

  @override
  State<AskodoxPageWeb> createState() => _AskodoxPageWebState();
}

class _AskodoxPageWebState extends State<AskodoxPageWeb> {
  late final WebViewController _web;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('AskodoxCloth', onMessageReceived: (m) {
        if (!mounted) return;
        try {
          final data = jsonDecode(m.message) as Map;
          widget.onEvent('${data['event']}', '${data['message'] ?? ''}');
        } catch (_) {}
      })
      // Only its own page: nothing on it leads anywhere else.
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) => Uri.tryParse(r.url)?.path == widget.url.path ? NavigationDecision.navigate : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (mounted && e.isForMainFrame != false) widget.onEvent('failed', '');
        },
      ))
      ..loadRequest(widget.url);
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}

/// A saree turned by a finger, the seller's voice behind it, and "how will it look on me" under it (owner 2026-12-25).
class AskodoxClothViewScreen extends ConsumerStatefulWidget {
  const AskodoxClothViewScreen({super.key, required this.view, required this.name, required this.picture});
  final String view;
  final String name;
  final String picture;

  @override
  ConsumerState<AskodoxClothViewScreen> createState() => _AskodoxClothViewScreenState();
}

class _AskodoxClothViewScreenState extends ConsumerState<AskodoxClothViewScreen> {
  String _voice = '';
  bool _failed = false;
  bool _onMe = false;
  bool _said = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_words());
  }

  Future<void> _words() async {
    try {
      final r = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/cloth-view/${widget.view}/about');
      if (r case ApiSuccess<Map<String, Object?>>(:final data) when mounted) setState(() => _voice = '${data['voice'] ?? ''}');
    } catch (_) {
      // No words: the saree still turns.
    }
  }

  void _say() {
    if (_voice.isEmpty) return;
    askodoxHushGuide();
    _said = true;
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(_voice, askodoxClothLanguage(_voice)).catchError((_) {}));
  }

  void _event(String event, String _) {
    if (event == 'failed') setState(() => _failed = true);
  }

  @override
  void dispose() {
    if (_said) askodoxHushGuide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(widget.name)),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _failed
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (widget.picture.isNotEmpty) Flexible(child: AskodoxNetPicture(widget.picture, fit: BoxFit.contain)),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(askodoxWords(te, 'ఈ ఫోన్‌లో 360 వ్యూ తెరుచుకోలేదు. ఫోటో చూడండి.', 'The 360 view did not open on this phone. See the photo.'),
                            key: const Key('askodoxClothFailed'), textAlign: TextAlign.center, style: TextStyle(color: AskodoxLook.text)),
                      ),
                    ]),
                  )
                : ref.watch(askodoxClothCanvasProvider)(widget.view, shot: false, onEvent: _event),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!_onMe) ...[
                Text(askodoxWords(te, 'వేలితో తిప్పండి. రెండు వేళ్ళతో దగ్గరగా చూడండి.', 'Turn it with a finger. Two fingers bring it nearer.'),
                    textAlign: TextAlign.center, style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
                const SizedBox(height: 8),
                Row(children: [
                  if (_voice.isNotEmpty) ...[
                    Expanded(
                      child: OutlinedButton(
                          key: const Key('askodoxClothVoice'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: _say,
                          child: Text(askodoxWords(te, 'సెల్లర్ మాట వినండి', 'Hear the seller'), textAlign: TextAlign.center)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton(
                        key: const Key('askodoxClothOnMe'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: () {
                          askodoxHushGuide();
                          setState(() => _onMe = true);
                        },
                        child: Text(askodoxWords(te, 'నాకు ఎలా ఉంటుందో చూపించు', 'Show it on me'), textAlign: TextAlign.center)),
                  ),
                ]),
              ] else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .55),
                  child: SingleChildScrollView(child: AskodoxSeeOnMe(name: widget.name, imageUrl: widget.picture)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

enum _Make { ask, busy, voice, words, price, done }

/// The seller's side: ONE photo -> the 360 view -> "shall I put a voice behind it?" -> the price -> it stands in the demo shop.
class AskodoxClothMakeScreen extends ConsumerStatefulWidget {
  const AskodoxClothMakeScreen({super.key});

  @override
  ConsumerState<AskodoxClothMakeScreen> createState() => _AskodoxClothMakeScreenState();
}

class _AskodoxClothMakeScreenState extends ConsumerState<AskodoxClothMakeScreen> {
  final _words = TextEditingController();
  final _price = TextEditingController();
  _Make _at = _Make.ask;
  String _view = '';
  String _name = '';
  String _front = '';
  String _note = '';
  bool _clear = true;
  bool _voice = true;
  bool _saving = false;
  bool _pallu = true; // the decorated end is in its place, or was not asked for yet
  bool _palluBusy = false;
  int _drawn = 0;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void dispose() {
    askodoxHushGuide();
    _words.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _make(String source) async {
    final te = _te;
    final lang = Localizations.localeOf(context).languageCode;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _at = _Make.busy;
      _note = '';
    });
    ApiResult<Map<String, Object?>>? r;
    try {
      r = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/cloth-views',
          body: {'photo': base64Encode(picked.first.bytes), 'language': lang}, options: const ApiRequestOptions(timeout: Duration(seconds: 120)));
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    setState(() {
      final data = r is ApiSuccess<Map<String, Object?>> ? r.data : null;
      if (data == null || '${data['id'] ?? ''}'.isEmpty) {
        _at = _Make.ask;
        _note = data != null
            ? askodoxWords(te, 'ఈ ఫోటోలో చీర బట్ట స్పష్టంగా దొరకలేదు. చీరని విప్పి, పరిచినట్టు పట్టుకుని ఇంకో ఫోటో తీయండి.',
                'I could not find the cloth clearly in this photo. Hold the saree open and flat, and take another one.')
            : askodoxWords(te, '360 వ్యూ తయారవలేదు. ఇంకోసారి ప్రయత్నించండి.', 'The 360 view was not made. Try once more.');
        return;
      }
      _view = '${data['id']}';
      _name = '${data['name'] ?? ''}';
      _words.text = '${data['voice'] ?? ''}';
      _clear = data['clear'] != false;
      _pallu = data['pallu'] != false;
      _front = '';
      _at = _Make.voice;
    });
  }

  /// The decorated end from its own photo; the saree is drawn again with it.
  Future<void> _addPallu() async {
    final te = _te;
    final view = _view;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('photos')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted || view != _view) return;
    setState(() {
      _palluBusy = true;
      _note = '';
    });
    ApiResult<Map<String, Object?>>? r;
    try {
      r = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/cloth-views/$view/pallu',
          body: {'photo': base64Encode(picked.first.bytes)}, options: const ApiRequestOptions(timeout: Duration(seconds: 120)));
    } catch (_) {
      r = null;
    }
    if (!mounted || view != _view) return;
    setState(() {
      _palluBusy = false;
      final data = r is ApiSuccess<Map<String, Object?>> ? r.data : null;
      if (data?['ok'] == true) {
        _pallu = true;
        _drawn++;
      } else {
        _note = data != null
            ? askodoxWords(te, 'ఈ ఫోటోలో పల్లు స్పష్టంగా దొరకలేదు. పల్లుని పరిచి ఇంకో ఫోటో పెట్టండి.', 'I could not find the pallu clearly in this photo. Spread it flat and give another one.')
            : askodoxWords(te, 'పల్లు చేరలేదు. ఇంకోసారి ప్రయత్నించండి.', 'The pallu was not added. Try once more.');
      }
    });
  }

  void _hear() {
    askodoxHushGuide();
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(_words.text, askodoxClothLanguage(_words.text)).catchError((_) {}));
  }

  Future<void> _keep() async {
    final te = _te;
    final price = int.tryParse(_price.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (price < 1 || price > 200000) {
      setState(() => _note = askodoxWords(te, 'ధర రాయండి.', 'Write the price.'));
      return;
    }
    setState(() {
      _saving = true;
      _note = '';
    });
    ApiResult<Map<String, Object?>>? r;
    try {
      r = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/cloth-views/$_view/keep',
          body: {'price': price, 'voice': _voice, 'words': _words.text.trim(), if (_front.isNotEmpty) 'front': _front});
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (r is ApiSuccess<Map<String, Object?>>) {
        _at = _Make.done;
      } else {
        _note = askodoxWords(te, 'పెట్టలేకపోయాను. ఇంకోసారి నొక్కండి.', 'It was not put there. Tap once more.');
      }
    });
  }

  Future<void> _drop() async {
    final view = _view;
    askodoxHushGuide();
    setState(() {
      _at = _Make.ask;
      _view = '';
      _note = '';
    });
    try {
      await ref.read(askodoxSignedApiProvider).delete<Map<String, Object?>>('/api/me/cloth-views/$view');
    } catch (_) {
      // It goes by itself after 30 days.
    }
  }

  void _event(String event, String message) {
    if (event == 'ready' && message.startsWith('data:image/')) _front = message.substring(message.indexOf(',') + 1);
  }

  Widget _photoButtons(bool te) => Row(children: [
        Expanded(
          child: FilledButton(
              key: const Key('askodoxClothCamera'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => unawaited(_make('camera')),
              child: Text(askodoxWords(te, 'ఫోటో తీయి', 'Take a photo'))),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
              key: const Key('askodoxClothGallery'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () => unawaited(_make('photos')),
              child: Text(askodoxWords(te, 'గ్యాలరీ నుంచి', 'From the gallery'))),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final te = _te;
    TextStyle big() => TextStyle(color: AskodoxLook.text, fontSize: 17, height: 1.45, fontWeight: FontWeight.w600);
    final shown = _view.isNotEmpty;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(shown && _name.isNotEmpty ? _name : askodoxWords(te, 'చీర ఫోటో → 360', 'Saree photo → 360'))),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: shown
                ? KeyedSubtree(key: ValueKey('$_view-$_drawn'), child: ref.watch(askodoxClothCanvasProvider)(_view, shot: true, onEvent: _event))
                : Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: _at == _Make.busy
                          ? Column(mainAxisSize: MainAxisSize.min, children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: 16),
                              Text(askodoxWords(te, 'మీ చీరని 360 వ్యూలోకి మారుస్తున్నాను…', 'Turning your saree into a 360 view…'), style: big()),
                            ])
                          : AskodoxTeach(
                              id: 'cloth-view',
                              te: te,
                              child: Text(
                                  askodoxWords(te, 'చీరని విప్పి, అంచు, పల్లు కనిపించేలా ఒక్క ఫోటో తీయండి. వెలుతురు చీర మీద పడాలి. దాన్ని చుట్టూ తిప్పి చూసేలా చేస్తాను.',
                                      'Hold the saree open so that its border and pallu are seen, and take one photo. The light should fall on the saree, not come from behind it. I turn it into a view all round.'),
                                  textAlign: TextAlign.center,
                                  style: big())),
                    ),
                  ),
          ),
          Flexible(
            flex: 0,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_note.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_note, key: const Key('askodoxClothNote'), style: TextStyle(color: AskodoxLook.bad, fontSize: 15))),
                if (shown && !_clear && _at == _Make.voice)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                          askodoxWords(te, 'ఫోటోలో వెలుతురు తక్కువ, రంగులు తేడాగా ఉండొచ్చు. వెలుతురు చీర మీద పడేలా ఇంకో ఫోటో తీస్తే బాగుంటుంది.',
                              'The photo is dark, so the colours may differ. Another photo with light on the saree would be better.'),
                          key: const Key('askodoxClothDark'),
                          style: TextStyle(color: AskodoxLook.warnText, fontSize: 14))),
                ...switch (_at) {
                  _Make.ask => [_photoButtons(te)],
                  _Make.busy => const <Widget>[],
                  _Make.voice => [
                      if (!_pallu)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                              key: const Key('askodoxClothPallu'),
                              onPressed: _palluBusy ? null : () => unawaited(_addPallu()),
                              child: Text(_palluBusy
                                  ? askodoxWords(te, 'పల్లు చేరుస్తున్నాను…', 'Adding the pallu…')
                                  : askodoxWords(te, 'పల్లు కనిపించలేదు. పల్లు ఫోటో పెట్టండి', 'The pallu was not seen. Add its photo'))),
                        ),
                      Text(askodoxWords(te, 'ఇదిగో మీ చీర, వేలితో తిప్పండి. వెనకాల నా వాయిస్ కూడా పెట్టనా?', 'Here is your saree, turn it with a finger. Shall I put my voice behind it too?'), style: big()),
                      const SizedBox(height: 4),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                            key: const Key('askodoxClothHear'), onPressed: _words.text.isEmpty ? null : _hear, child: Text(askodoxWords(te, 'వాయిస్ ఒకసారి వినండి', 'Hear the voice first'))),
                      ),
                      AskodoxYesNoStop(
                        keyPrefix: 'askodoxClothVoice',
                        onYes: () => setState(() {
                          _voice = true;
                          _at = _Make.price;
                        }),
                        onEdit: () => setState(() => _at = _Make.words),
                        onNo: () => setState(() {
                          _voice = false;
                          _at = _Make.price;
                        }),
                      ),
                    ],
                  _Make.words => [
                      TextField(
                          key: const Key('askodoxClothWords'),
                          controller: _words,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 400,
                          decoration: InputDecoration(labelText: askodoxWords(te, 'వాయిస్ ఏం చెప్పాలి?', 'What should the voice say?'))),
                      FilledButton(
                          key: const Key('askodoxClothWordsDone'),
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: () => setState(() => _at = _Make.voice),
                          child: Text(askodoxWords(te, 'సరే', 'OK'))),
                    ],
                  _Make.price => [
                      Text(askodoxWords(te, 'ధర ఎంత?', 'What is the price?'), style: big()),
                      const SizedBox(height: 8),
                      TextField(
                          key: const Key('askodoxClothPrice'),
                          controller: _price,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(prefixText: '₹ ', labelText: askodoxWords(te, 'ధర', 'Price'))),
                      const SizedBox(height: 8),
                      AskodoxYesNoStop(
                          keyPrefix: 'askodoxClothKeep',
                          yesLabel: askodoxWords(te, 'డెమో షాప్‌లో పెట్టు', 'Put it in the demo shop'),
                          editLabel: askodoxWords(te, 'వాయిస్ మార్చు', 'Change the voice'),
                          noLabel: askodoxWords(te, 'తీసేయి', 'Remove'),
                          busy: _saving, onYes: () => unawaited(_keep()), onEdit: () => setState(() => _at = _Make.voice), onNo: () => unawaited(_drop())),
                    ],
                  _Make.done => [
                      Text(askodoxWords(te, 'పెట్టాను. డెమో షాప్‌కి వెళ్ళి "చీర కావాలి" అని అడిగి చూడండి.', 'It is there. Go to the demo shop and ask for a saree.'),
                          key: const Key('askodoxClothDone'), style: big()),
                      const SizedBox(height: 8),
                      FilledButton(
                          key: const Key('askodoxClothToShop'),
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: () => Navigator.of(context).pop(true),
                          child: Text(askodoxWords(te, 'డెమో షాప్‌కి వెళ్ళు', 'Go to the demo shop'))),
                    ],
                },
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
