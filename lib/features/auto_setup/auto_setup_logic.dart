import '../../core/i18n/app_words.dart';
// Shop auto-setup (owner 2026-12-04): pure state of the one-preview setup. The server guesses (`shop_autosetup.py`);
// the app shows it, lets any line be changed by voice, and sends only what the person said yes to.

enum AskodoxAutoSetupStage { name, filling, preview, done }

/// What ASKODOX fills, shown ticking one by one while it works (en, te).
const askodoxAutoSetupSteps = <(String, String)>[
  ('Location from GPS', 'Location — GPS నుంచి'),
  ('Kind of business from the name', 'షాప్ రకం — పేరు చూసి'),
  ('Description written', 'వివరణ రాశాం'),
  ('Opening hours', 'తెరిచే సమయం'),
  ('Phone from your sign-in', 'ఫోన్ — మీ sign-in నంబర్'),
  ('Pages and tools for this kind', 'ఈ రకానికి పేజీలు, టూల్స్'),
  ('Agents ready', 'Agents రెడీ'),
];

class AskodoxAutoSetupChoice {
  const AskodoxAutoSetupChoice(this.key, this.parent, this.en, this.te);
  final String key, parent, en, te;
}

class AskodoxAutoSetupDraft {
  const AskodoxAutoSetupDraft({
    required this.name,
    required this.subcategory,
    required this.category,
    required this.choices,
    required this.descriptionEn,
    required this.descriptionTe,
    required this.hours,
    required this.place,
    required this.stateCode,
    this.lat,
    this.lng,
  });

  factory AskodoxAutoSetupDraft.fromGuess(Map<String, Object?> g, {double? lat, double? lng}) {
    final raw = g['choices'];
    final choices = <AskodoxAutoSetupChoice>[
      if (raw is List)
        for (final c in raw)
          if (c is Map) AskodoxAutoSetupChoice('${c['key'] ?? ''}', '${c['parent'] ?? ''}', '${c['en'] ?? ''}', '${c['te'] ?? ''}'),
    ];
    return AskodoxAutoSetupDraft(
      name: '${g['name'] ?? ''}',
      subcategory: '${g['subcategory'] ?? ''}',
      category: '${g['category'] ?? ''}',
      choices: choices,
      descriptionEn: '${g['description_en'] ?? ''}',
      descriptionTe: '${g['description_te'] ?? ''}',
      hours: '${g['hours'] ?? ''}',
      place: '${g['place'] ?? ''}',
      stateCode: '${g['state_code'] ?? ''}',
      lat: lat,
      lng: lng,
    );
  }

  final String name, subcategory, category, descriptionEn, descriptionTe, hours, place, stateCode;
  final List<AskodoxAutoSetupChoice> choices;
  final double? lat, lng;

  String description({required bool te}) => te ? descriptionTe : descriptionEn;

  String kindLabel({required bool te}) {
    for (final c in choices) {
      if (c.key == subcategory) return te ? c.te : c.en;
    }
    return askodoxWords(te, 'షాప్', 'Shop');
  }

  AskodoxAutoSetupDraft _copy({
    String? subcategory,
    String? category,
    String? descriptionEn,
    String? descriptionTe,
    String? hours,
    String? place,
    String? stateCode,
  }) =>
      AskodoxAutoSetupDraft(
        name: name,
        subcategory: subcategory ?? this.subcategory,
        category: category ?? this.category,
        choices: choices,
        descriptionEn: descriptionEn ?? this.descriptionEn,
        descriptionTe: descriptionTe ?? this.descriptionTe,
        hours: hours ?? this.hours,
        place: place ?? this.place,
        stateCode: stateCode ?? this.stateCode,
        lat: lat,
        lng: lng,
      );

  /// A chip tapped: the main kind (and its category) change; the pages follow it on the server.
  AskodoxAutoSetupDraft withKind(String key) {
    for (final c in choices) {
      if (c.key == key) return _copy(subcategory: c.key, category: c.parent);
    }
    return this;
  }

  AskodoxAutoSetupDraft withState(String code) => _copy(stateCode: code);

  /// The person said a new value for one line (their own words replace ours; empty words change nothing).
  AskodoxAutoSetupDraft withSaid(String field, String said, {required bool te}) {
    final text = said.trim();
    if (text.isEmpty) return this;
    return switch (field) {
      'description' => _copy(descriptionEn: text, descriptionTe: text),
      'hours' => _copy(hours: text),
      'place' => _copy(place: text),
      _ => this,
    };
  }

  /// `POST /api/pos/auto-setup/create`.
  Map<String, Object?> toCreate({required bool te}) => {
        'name': name,
        'subcategory': subcategory,
        'category': category,
        'state_code': stateCode,
        'description': description(te: te),
        'hours': hours,
        'place': place,
        'lat': lat == null ? '' : lat!.toStringAsFixed(6),
        'lng': lng == null ? '' : lng!.toStringAsFixed(6),
      };

  /// `PUT /api/shops/{id}/profile` with the lines the person undid left empty.
  Map<String, Object?> toProfile({required bool te, Set<String> without = const {}}) => {
        'category': category,
        'subcategory': subcategory,
        if (!without.contains('description')) 'description': description(te: te),
        if (!without.contains('hours')) 'hours': hours,
        if (!without.contains('address')) 'address': place,
        if (!without.contains('address') && lat != null) 'lat': lat!.toStringAsFixed(6),
        if (!without.contains('address') && lng != null) 'lng': lng!.toStringAsFixed(6),
      };
}
