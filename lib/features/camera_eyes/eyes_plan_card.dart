import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import 'eyes_logic.dart';
import 'eyes_plan.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import 'eyes_widgets.dart';

String askodoxEyesPlanName(String key, bool te) => switch (key) {
      'silver' => askodoxWords(te, 'సిల్వర్', 'Silver'),
      'gold' => askodoxWords(te, 'గోల్డ్', 'Gold'),
      'platinum' => askodoxWords(te, 'ప్లాటినం', 'Platinum'),
      'diamond' => askodoxWords(te, 'డైమండ్', 'Diamond'),
      _ => '',
    };

/// What one camera says under its picture.
String askodoxEyesPlanRowText(AskodoxEyesPlanRow r, Object? shopPlan, bool te) {
  if (r.private) return askodoxWords(te, 'ప్రైవేట్ గది: చూడను', 'Private room: not watched');
  final t = r.task;
  if (r.off) return askodoxWords(te, 'పని లేదు', 'No work');
  if (t == null) return askodoxWords(te, '? మీరు చెప్పండి', '? You choose');
  final name = te ? t.te : askodoxInWords(t.en);
  if (askodoxEyesPlanLocked(t, shopPlan)) {
    final plan = askodoxEyesPlanName(t.plan, te);
    return te ? '$name\nఈ పని $planలో ఉంది' : askodoxFill('{0}\nThis is in {1}', [name, plan]);
  }
  if (r.ready) {
    return t.runs == 'eyes' ? name : '$name\n${askodoxWords(te, 'దాని పేజీలో పెట్టాలి', 'Set on its own page')}';
  }
  return '? $name';
}

/// The marks of a row, drawn on its picture. A tap (when [onRow] is given) draws the mark its task needs.
Widget askodoxEyesPlanPicture(AskodoxEyesPlanRow r, List<int> jpeg, {ValueChanged<AskodoxEyesPlanRow>? onRow}) {
  final mark = r.task?.mark ?? '';
  final boxes = switch (mark) {
    'boxes' => r.boxes,
    'handover' => [if (r.handover != null) r.handover!],
    _ => const <AskodoxEyesBox>[],
  };
  return AskodoxEyesPicture(
    jpeg: jpeg,
    line: mark == 'line' ? r.line : null,
    display: mark == 'display' ? r.display : null,
    spots: [
      for (final (i, b) in boxes.indexed) AskodoxEyesSpot(id: '$i', place: r.task!.place, box: b, ref: const [0]),
    ],
    onLine: onRow == null || mark != 'line' ? null : (l) => onRow(r.copyWith(line: l, on: true)),
    onBox: onRow == null || mark.isEmpty || mark == 'line'
        ? null
        : (b) => onRow(switch (mark) {
              'display' => r.copyWith(display: b, on: true),
              'handover' => r.copyWith(handover: b, on: true),
              _ => r.copyWith(boxes: [b], on: true),
            }),
  );
}

/// "16 cameras seen, this is the plan" -> అవును / సరిచెయ్యి / కాదు. Nothing is saved before the yes.
class AskodoxEyesPlanCard extends StatelessWidget {
  const AskodoxEyesPlanCard({
    super.key,
    required this.rows,
    required this.pictures,
    required this.te,
    this.shopPlan,
    this.busy = false,
    this.onYes,
    this.onEdit,
    this.onNo,
    this.onTap,
    this.onAgain,
  });
  final List<AskodoxEyesPlanRow> rows;
  final Map<int, List<int>> pictures;
  final Object? shopPlan;
  final bool te, busy;
  final VoidCallback? onYes, onEdit, onNo, onAgain;
  final ValueChanged<int>? onTap;

  static String title(int n, bool te) => n == 1
      ? askodoxWords(te, 'కెమెరా చూశాను, ఇదీ ప్లాన్', 'I looked at the camera. This is the plan')
      : (te ? '$n కెమెరాలు చూశాను, ఇదీ ప్లాన్' : askodoxFill('I looked at {0} cameras. This is the plan', [n]));

  static String line(List<AskodoxEyesPlanRow> rows, bool te) {
    final ready = rows.where((r) => r.ready).length, unsure = rows.where((r) => r.unsure).length;
    if (ready == 0) {
      return askodoxWords(te, 'ఏ పని సరిపోతుందో నాకు ఖచ్చితంగా తెలియలేదు. మీరు చెప్తారా?', 'I am not sure which work fits. Will you tell me?');
    }
    if (unsure == 0) return askodoxWords(te, 'ఇలాగే పెట్టనా?', 'Shall I set it like this?');
    return te
        ? '$ready కెమెరాలకు పని పెట్టాను. "?" ఉన్న $unsure మీరు చెప్పాకే చూస్తాను. ఇలాగే పెట్టనా?'
        : askodoxFill('Work given to {0}. The {1} marked "?" wait until you choose. Shall I set it like this?', [ready, unsure]);
  }

  @override
  Widget build(BuildContext context) {
    final ready = rows.any((r) => r.ready), missing = rows.any((r) => !r.asked);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesPlan'),
        te: te,
        busy: busy,
        title: title(rows.length, te),
        line: line(rows, te),
        yes: ready ? onYes : null,
        // no guess at all = a question of fact, not a plan to approve
        editLabel: ready ? null : askodoxWords(te, 'నేను చెప్తాను', 'I will tell you'),
        noLabel: ready ? null : askodoxWords(te, 'వద్దు', 'No'),
        edit: onEdit,
        no: onNo,
        chips: [
          if (missing && onAgain != null)
            ActionChip(
                key: const ValueKey('askodoxEyesPlanAgain'),
                label: Text(askodoxWords(te, 'మిగిలినవి మళ్ళీ చూడు', 'Look at the rest again')),
                onPressed: onAgain),
        ],
        child: SizedBox(
          height: 188,
          child: ListView.separated(
            key: const ValueKey('askodoxEyesPlanRows'),
            scrollDirection: Axis.horizontal,
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final r = rows[i];
              final pic = pictures[r.no];
              final good = r.ready;
              return InkWell(
                key: ValueKey('askodoxEyesPlanCam-${r.no}'),
                onTap: onTap == null || r.private ? null : () => onTap!(i),
                child: Container(
                  width: 168,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: good ? AskodoxLook.good : AskodoxLook.warnStrong, width: 2),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (pic != null && !r.private)
                      askodoxEyesPlanPicture(r, pic)
                    else
                      const SizedBox(height: 86),
                    const SizedBox(height: 4),
                    Text(AskodoxEyesCam(no: r.no).label(te),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
                    Expanded(
                      child: Text(askodoxEyesPlanRowText(r, shopPlan, te),
                          key: ValueKey('askodoxEyesPlanText-${r.no}'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, height: 1.2)),
                    ),
                  ]),
                ),
              );
            },
          ),
        ),
      ),
      Text(
          askodoxWords(te, 'ముఖాలు ఈ ఫోన్‌లోనే మసక చేశాను. ఒక్కో కెమెరా నుండి ఒక్క ఫోటోనే ఏఐకి వెళ్తుంది, దాచను. మీ అవును లేకుండా ఏ బిల్లూ పడదు.',
              'Faces were blurred on this phone. Only one picture of each camera goes to the AI and it is not kept. No bill is made without your yes.'),
          key: const ValueKey('askodoxEyesPlanPrivacy'),
          style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
    ]);
  }
}

/// One camera of the plan, opened to change it: the picture with its marks, every choice as a chip.
class AskodoxEyesPlanEdit extends StatelessWidget {
  const AskodoxEyesPlanEdit({
    super.key,
    required this.row,
    required this.at,
    required this.count,
    required this.options,
    required this.te,
    required this.onRow,
    required this.onDone,
    this.shopPlan,
    this.picture,
  });
  final AskodoxEyesPlanRow row;
  final int at, count;
  final List<AskodoxEyesPlanOption> options;
  final Object? shopPlan;
  final List<int>? picture;
  final bool te;
  final ValueChanged<AskodoxEyesPlanRow> onRow;

  /// This camera is settled (yes, or off): the row to keep.
  final ValueChanged<AskodoxEyesPlanRow> onDone;

  String get _line {
    final t = row.task;
    if (t == null) return askodoxWords(te, 'ఈ కెమెరా ఏ పని చూడాలి? కింద ఒకటి నొక్కండి.', 'What should this camera watch? Tap one below.');
    final name = te ? t.te : askodoxInWords(t.en);
    if (!row.marked) {
      final what = switch (t.mark) {
        'line' => askodoxWords(te, 'దాటే దారికి అడ్డంగా ఫోటో మీద రెండు చోట్ల నొక్కండి (గీత).', 'Tap two points on the picture across the path (a line).'),
        'display' => askodoxWords(te, 'కాటా అంకెల చుట్టూ రెండు మూలలు నొక్కండి.', 'Tap two corners around the scale digits.'),
        _ => askodoxWords(te, 'ఆ చోటు చుట్టూ రెండు మూలలు నొక్కండి.', 'Tap two corners around that place.'),
      };
      return '$name: $what';
    }
    return te ? 'ఇది "$name" అనుకుంటున్నాను. సరేనా?' : askodoxFill('I think this is "{0}". OK?', [name]);
  }

  @override
  Widget build(BuildContext context) {
    final locked = askodoxEyesPlanLocked(row.task, shopPlan);
    final chosen = row.copyWith(on: !locked);
    return AskodoxEyesAsk(
      key: ValueKey('askodoxEyesPlanEdit-${row.no}'),
      te: te,
      title: '${AskodoxEyesCam(no: row.no).label(te)} (${at + 1}/$count)',
      line: _line,
      yes: chosen.ready ? () => onDone(chosen) : null,
      // no guess = nothing to change: the work is picked from the chips
      edit: row.task == null ? null : () => onRow(askodoxEyesPlanNext(row, options, shopPlan)),
      noLabel: askodoxWords(te, 'ఈ కెమెరా వద్దు', 'Not this camera'),
      no: () => onDone(row.switchedOff()),
      chips: [
        for (final o in askodoxEyesPlanChoices(options, row.no))
          if (!askodoxEyesPlanLocked(o, shopPlan))
            ChoiceChip(
                key: ValueKey('askodoxEyesPlanPick-${o.key}'),
                label: Text(te ? o.te : askodoxInWords(o.en)),
                selected: o.key == row.task?.key,
                onSelected: (_) => onRow(askodoxEyesPlanPick(row, o))),
        if (row.task?.mark == 'line' && row.line != null)
          ActionChip(
              key: const ValueKey('askodoxEyesPlanInside'),
              label: Text(askodoxWords(te, 'లోపల వైపు మార్చు', 'Swap inside / outside')),
              onPressed: () {
                final l = row.line!;
                onRow(row.copyWith(line: AskodoxEyesLine(l.x1, l.y1, l.x2, l.y2, inside: l.inside == 'a' ? 'b' : 'a')));
              }),
      ],
      child: picture == null ? null : askodoxEyesPlanPicture(row, picture!, onRow: onRow),
    );
  }
}

/// Shops with trial / treatment rooms: the owner ticks the cameras that may be looked at. Nothing is ticked before.
class AskodoxEyesPlanPick extends StatelessWidget {
  const AskodoxEyesPlanPick(
      {super.key, required this.nos, required this.picked, required this.pictures, required this.te, required this.onPick, this.onYes, this.onNo});
  final List<int> nos;
  final Set<int> picked;
  final Map<int, List<int>> pictures;
  final bool te;
  final ValueChanged<int> onPick;
  final VoidCallback? onYes, onNo;

  @override
  Widget build(BuildContext context) => AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesPlanPick'),
        te: te,
        title: askodoxWords(te, 'ఏ కెమెరాలు నేను చూడవచ్చు?', 'Which cameras may I look at?'),
        line: askodoxWords(te, 'హాల్, కౌంటర్, తలుపు కెమెరాలు మాత్రమే నొక్కండి. లోపలి గదులు, ట్రయల్ రూమ్ వద్దు: అవి ఏఐకి వెళ్ళవు.',
            'Tap only the hall, counter and door cameras. Not inner rooms or trial rooms: those never go to the AI.'),
        yesLabel: askodoxWords(te, 'వీటిని చూడు', 'Look at these'),
        noLabel: askodoxWords(te, 'ఏదీ చూడొద్దు, నేనే చెప్తాను', 'Look at none, I will tell you'),
        yes: picked.isEmpty ? null : onYes,
        no: onNo,
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final no in nos)
            InkWell(
              key: ValueKey('askodoxEyesPlanMay-$no'),
              onTap: () => onPick(no),
              child: Container(
                width: 140,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: picked.contains(no) ? AskodoxLook.good : AskodoxLook.line, width: 3),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (pictures[no] != null) AskodoxEyesPicture(jpeg: pictures[no]!),
                  Text('${picked.contains(no) ? '✓ ' : ''}${AskodoxEyesCam(no: no).label(te)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ),
        ]),
      );
}
