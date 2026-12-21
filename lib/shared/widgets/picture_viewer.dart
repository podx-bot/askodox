import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Full-screen picture (owner 2026-12-04: "tap the picture -> it must zoom; two fingers apart = bigger, together =
/// smaller"). Pinch zoom 1x-6x, drag to move, double-tap = 2.5x / back. Used for story pictures, posters, drawings.
Future<void> askodoxOpenPicture(BuildContext context, String url, {String title = ''}) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: true,
    pageBuilder: (context, animation, secondary) => AskodoxPictureViewer(url: url, title: title),
    transitionsBuilder: (context, animation, secondary, child) => FadeTransition(opacity: animation, child: child),
  ));
}

class AskodoxPictureViewer extends StatefulWidget {
  const AskodoxPictureViewer({super.key, required this.url, this.title = ''});

  final String url;
  final String title;

  @override
  State<AskodoxPictureViewer> createState() => _AskodoxPictureViewerState();
}

class _AskodoxPictureViewerState extends State<AskodoxPictureViewer> {
  final _zoom = TransformationController();
  TapDownDetails? _tap;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _doubleTap() {
    if (_zoom.value.getMaxScaleOnAxis() > 1.05) {
      _zoom.value = Matrix4.identity();
      return;
    }
    final at = _tap?.localPosition ?? Offset.zero;
    const scale = 2.5;
    _zoom.value = Matrix4.translationValues(-at.dx * (scale - 1), -at.dy * (scale - 1), 0)
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1));
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Scaffold(
      key: const Key('askodoxPictureViewer'),
      backgroundColor: AskodoxLook.camBg,
      appBar: AskodoxAppBar(
        backgroundColor: AskodoxLook.camBg,
        foregroundColor: AskodoxLook.camText,
        titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: IconButton(
          key: const Key('askodoxPictureViewerClose'),
          tooltip: askodoxWords(te, 'మూసివేయి', 'Close'),
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          IconButton(
            key: const Key('askodoxPictureViewerSave'),
            tooltip: askodoxWords(te, 'సేవ్ / షేర్', 'Save / share'),
            icon: const Icon(Icons.download_rounded),
            onPressed: () async {
              final uri = Uri.tryParse(widget.url);
              if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(children: [
          Positioned.fill(
            child: GestureDetector(
              onDoubleTapDown: (d) => _tap = d,
              onDoubleTap: _doubleTap,
              child: InteractiveViewer(
                key: const Key('askodoxPictureViewerZoom'),
                transformationController: _zoom,
                minScale: 1,
                maxScale: 6,
                child: Center(
                  child: Image.network(
                    widget.url,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) => progress == null
                        ? child
                        : const Center(child: CircularProgressIndicator(color: AskodoxLook.camText)),
                    errorBuilder: (context, error, stack) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        askodoxWords(te, 'ఈ బొమ్మ ఇప్పుడు అందుబాటులో లేదు. మళ్ళీ అడగండి.', 'This picture is not available now. Please ask again.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AskodoxLook.camText, fontSize: 16),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: IgnorePointer(
              child: Text(
                askodoxWords(te, 'రెండు వేళ్ళతో దూరం చేస్తే పెద్దగా, దగ్గర చేస్తే చిన్నగా', 'Two fingers apart = bigger, together = smaller'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: AskodoxLook.camMuted, fontSize: 13),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
