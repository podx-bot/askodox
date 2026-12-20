import 'dart:math' as math;

// CAMERA AI (owner 2026-12-11, docs/designs/camera-ai-modes/design_draft.md). Pure logic, no Flutter: turns the
// object finder's raw rows into boxes on the picture. The native side (AskodoxVision.kt) runs EfficientDet-Lite0 and
// sends only anchors whose best score reached the asked minimum, as [anchor, label, score, ty, tx, th, tw].
//
// Anchors and box decoding were checked against the model in Python (a person pasted at x .625-.781, y .469-.781 of
// a test picture was found at .65-.77 / .43-.81, score .86); the golden rows live in test/features/camera_ai.

/// The model's input side (pixels).
const askodoxAiSide = 320;

/// Number of anchors the model scores (levels 3..7, 9 per cell).
const askodoxAiAnchorCount = 19206;

/// One anchor: centre and size as shares of the 320 x 320 input.
class AskodoxAiAnchor {
  const AskodoxAiAnchor(this.cy, this.cx, this.h, this.w);
  final double cy, cx, h, w;
}

List<AskodoxAiAnchor>? _anchors;

/// EfficientDet anchors: strides 8..128, ceil(320 / stride)^2 cells, 9 per cell, scale (2^0, 2^1/3, 2^2/3) outer and
/// ratio (1, 2, 0.5) inner; base = 4 x stride x scale.
List<AskodoxAiAnchor> askodoxAiAnchors() {
  final cached = _anchors;
  if (cached != null) return cached;
  final out = <AskodoxAiAnchor>[];
  for (var level = 3; level <= 7; level++) {
    final stride = 1 << level;
    final n = (askodoxAiSide / stride).ceil();
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final cy = (y + 0.5) * stride / askodoxAiSide, cx = (x + 0.5) * stride / askodoxAiSide;
        for (final s in const [0.0, 1 / 3, 2 / 3]) {
          for (final r in const [1.0, 2.0, 0.5]) {
            final base = 4.0 * stride * math.pow(2, s);
            out.add(AskodoxAiAnchor(
                cy, cx, base / math.sqrt(r) / askodoxAiSide, base * math.sqrt(r) / askodoxAiSide));
          }
        }
      }
    }
  }
  return _anchors = List.unmodifiable(out);
}

/// COCO labels by the model's label index ('' = unused index).
const askodoxAiLabels = <String>[
  'person', 'bicycle', 'car', 'motorcycle', 'airplane', 'bus', 'train', 'truck', 'boat', 'traffic light', //
  'fire hydrant', '', 'stop sign', 'parking meter', 'bench', 'bird', 'cat', 'dog', 'horse', 'sheep', //
  'cow', 'elephant', 'bear', 'zebra', 'giraffe', '', 'backpack', 'umbrella', '', '', //
  'handbag', 'tie', 'suitcase', 'frisbee', 'skis', 'snowboard', 'sports ball', 'kite', 'baseball bat', 'baseball glove',
  'skateboard', 'surfboard', 'tennis racket', 'bottle', '', 'wine glass', 'cup', 'fork', 'knife', 'spoon', //
  'bowl', 'banana', 'apple', 'sandwich', 'orange', 'broccoli', 'carrot', 'hot dog', 'pizza', 'donut', //
  'cake', 'chair', 'couch', 'potted plant', 'bed', '', 'dining table', '', '', 'toilet', //
  '', 'tv', 'laptop', 'mouse', 'remote', 'keyboard', 'cell phone', 'microwave', 'oven', 'toaster', //
  'sink', 'refrigerator', '', 'book', 'clock', 'vase', 'scissors', 'teddy bear', 'hair drier', 'toothbrush',
];

String askodoxAiLabel(int index) => index >= 0 && index < askodoxAiLabels.length ? askodoxAiLabels[index] : '';

/// One thing found on the picture. Box l / t / r / b are shares (0..1) of the ORIGINAL picture (letterbox undone).
class AskodoxAiThing {
  const AskodoxAiThing(this.label, this.score, this.l, this.t, this.r, this.b);
  final String label;
  final double score, l, t, r, b;

  double get w => r - l;
  double get h => b - t;
  double get cx => (l + r) / 2;
  double get cy => (t + b) / 2;
  double get area => math.max(0, w) * math.max(0, h);

  /// Height / width in the picture's own shape ([aspect] = picture width / height): > 1 standing, < 1 lying.
  double tallness(double aspect) => w <= 0 ? 0 : (h / w) / aspect;

  double iou(AskodoxAiThing o) {
    final il = math.max(l, o.l), it = math.max(t, o.t), ir = math.min(r, o.r), ib = math.min(b, o.b);
    final inter = math.max(0.0, ir - il) * math.max(0.0, ib - it);
    final union = area + o.area - inter;
    return union <= 0 ? 0 : inter / union;
  }

  Map<String, Object?> toJson() => {'label': label, 'score': score, 'box': [l, t, r, b]};

  @override
  String toString() => '$label ${score.toStringAsFixed(2)} [${l.toStringAsFixed(2)} ${t.toStringAsFixed(2)} '
      '${r.toStringAsFixed(2)} ${b.toStringAsFixed(2)}]';
}

/// Where the picture sits inside the square input: the picture was scaled by [scale] (of the square) and shifted by
/// [padX] / [padY] (shares of the square). A plain stretch is (1, 1, 0, 0) per axis.
class AskodoxAiLetterbox {
  const AskodoxAiLetterbox(this.scaleX, this.scaleY, this.padX, this.padY);
  final double scaleX, scaleY, padX, padY;

  static const stretch = AskodoxAiLetterbox(1, 1, 0, 0);

  /// Letterbox for a [w] x [h] picture into the square: the long side fills it, the short side is centred.
  factory AskodoxAiLetterbox.fit(int w, int h) {
    if (w <= 0 || h <= 0) return stretch;
    if (w >= h) {
      final s = h / w;
      return AskodoxAiLetterbox(1, s, 0, (1 - s) / 2);
    }
    final s = w / h;
    return AskodoxAiLetterbox(s, 1, (1 - s) / 2, 0);
  }

  double x(double square) => ((square - padX) / scaleX).clamp(0.0, 1.0);
  double y(double square) => ((square - padY) / scaleY).clamp(0.0, 1.0);
}

/// Decodes the native rows into things, best first, overlapping boxes of the same label merged (IoU > [iou]).
List<AskodoxAiThing> askodoxAiDecode(List<Object?> rows,
    {double minScore = 0.3, double iou = 0.5, AskodoxAiLetterbox box = AskodoxAiLetterbox.stretch, int max = 1000}) {
  final anchors = askodoxAiAnchors();
  final found = <AskodoxAiThing>[];
  for (final raw in rows) {
    if (raw is! List || raw.length < 7) continue;
    final v = [for (final e in raw) e is num ? e.toDouble() : double.nan];
    if (v.any((e) => e.isNaN)) continue;
    final a = v[0].toInt(), label = askodoxAiLabel(v[1].toInt()), score = v[2];
    if (a < 0 || a >= anchors.length || label.isEmpty || score < minScore) continue;
    final an = anchors[a];
    final cy = v[3] * an.h + an.cy, cx = v[4] * an.w + an.cx;
    final h = math.exp(v[5].clamp(-8.0, 8.0)) * an.h, w = math.exp(v[6].clamp(-8.0, 8.0)) * an.w;
    final l = box.x(cx - w / 2), r = box.x(cx + w / 2), t = box.y(cy - h / 2), b = box.y(cy + h / 2);
    if (r - l <= 0.002 || b - t <= 0.002) continue; // all in the padding
    found.add(AskodoxAiThing(label, score, l, t, r, b));
  }
  found.sort((p, q) => q.score.compareTo(p.score));
  final kept = <AskodoxAiThing>[];
  for (final f in found) {
    if (kept.any((k) => k.label == f.label && k.iou(f) > iou)) continue;
    kept.add(f);
    if (kept.length >= max) break;
  }
  return kept;
}

// ------------------------------------------------------------------------------------------------ sound

/// YAMNet (AudioSet) class indexes the app listens for.
abstract final class AskodoxAiSound {
  static const screaming = 11;
  static const babyLaughter = 14;
  static const crying = 19;
  static const babyCry = 20;
  static const bark = 70;
  static const alarm = 382;
  static const smokeAlarm = 393;
  static const fireAlarm = 394;
  static const glass = 435;
  static const shatter = 437;

  static const all = [screaming, crying, babyCry, bark, alarm, smokeAlarm, fireAlarm, glass, shatter];
}
