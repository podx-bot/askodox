import '../../core/i18n/app_words.dart';
// Note check (owner 2026-12-01): pure wording for the server's `note-check` answer. Never says genuine / fake.

/// The photos, in the order the person takes them. `uv` is optional (needs a UV torch).
const askodoxNoteCheckKinds = ['flat', 'tilt', 'light', 'uv'];

/// How to take each photo.
String askodoxNoteStepText(String kind, bool te) => switch (kind) {
      'flat' => askodoxWords(te, 'నోటు ముందు వైపు టేబుల్ మీద పెట్టి ఫోటో తీయండి.', 'Lay the note flat, front side up, and take a photo.'),
      'tilt' => askodoxWords(te, 'అదే నోటును కొంచెం వంచి (పక్కకి తిప్పి) ఫోటో తీయండి.', 'Tilt the same note a little and take a photo.'),
      'light' => askodoxWords(te, 'నోటును లైట్ / టార్చ్ ముందు పట్టుకుని (వెనకనుంచి వెలుగు) ఫోటో తీయండి.', 'Hold the currency note up against a light or torch (light from behind) and take a photo.'),
      'uv' => askodoxWords(te, '(కావాలంటే) UV టార్చ్ ఉంటే, చీకట్లో దాని వెలుగులో ఫోటో తీయండి.', '(Optional) If you have a UV torch, take a photo under it in the dark.'),
      _ => '',
    };

String askodoxNoteStepTitle(String kind, bool te) => switch (kind) {
      'flat' => askodoxWords(te, '1 · చదునుగా', '1 · Flat'),
      'tilt' => askodoxWords(te, '2 · వంచి', '2 · Tilted'),
      'light' => askodoxWords(te, '3 · లైట్ ముందు', '3 · Against light'),
      'uv' => askodoxWords(te, '4 · UV టార్చ్', '4 · UV torch'),
      _ => kind,
    };

/// One security feature's name.
String askodoxNoteCheckName(String id, bool te) => switch (id) {
      'thread_window' => askodoxWords(te, 'సెక్యూరిటీ దారం కనిపిస్తోంది', 'Security thread seen'),
      'numeral_shift' => askodoxWords(te, 'అంకె రంగు ఆకుపచ్చ → నీలం', 'Number turns green → blue'),
      'thread_shift' => askodoxWords(te, 'దారం రంగు ఆకుపచ్చ → నీలం', 'Thread turns green → blue'),
      'watermark' => askodoxWords(te, 'గాంధీ వాటర్‌మార్క్', 'Gandhi watermark'),
      'thread_line' => askodoxWords(te, 'లైట్‌లో దారం ఒకే గీత', 'Thread shows as one line against light'),
      'see_through' => askodoxWords(te, 'లోపలి అంకె పూర్తిగా కనిపిస్తోంది', 'See-through number shows fully'),
      'uv_glow' => askodoxWords(te, 'UV లో దారం / నంబర్లు మెరుస్తున్నాయి', 'Thread / numbers glow under UV'),
      _ => id,
    };

/// ✓ / ✗ / ? for one state.
String askodoxNoteStateMark(String state) => switch (state) {
      'pass' => '✓',
      'fail' => '✗',
      _ => '?',
    };

/// The answer's headline.
String askodoxNoteVerdictText(String verdict, bool te) => switch (verdict) {
      'looks_ok' => askodoxWords(te, 'చూసిన గుర్తులన్నీ సరిగా ఉన్నాయి. అయినా అసలు నోటేనని ఫోన్ ఖాయంగా చెప్పలేదు.', 'Every mark we checked looks right. A phone still cannot confirm a currency note is real.'),
      'doubt' => askodoxWords(te, 'ఒక గుర్తు సరిగా కనిపించలేదు — ఈ నోటు తీసుకోకండి / బ్యాంక్‌లో చెక్ చేయించండి.', 'One mark did not look right. Do not accept this note; get it checked at a bank.'),
      _ => askodoxWords(te, 'ఫోటోలు స్పష్టంగా లేవు. మంచి వెలుగులో మళ్ళీ తీయండి.', 'The photos were not clear enough. Take them again in good light.'),
    };
