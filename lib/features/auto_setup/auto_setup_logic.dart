import '../../core/i18n/app_words.dart';
// Shop auto-setup (owner 2026-12-04): pure state of the one-preview setup. The server guesses (`shop_autosetup.py`);
// the app shows it, lets any line be changed by voice, and sends only what the person said yes to.

enum AskodoxAutoSetupStage { name, filling, preview, done }

/// What ASKODOX fills, shown ticking one by one while it works (en, te).
const askodoxAutoSetupSteps = <(String, String)>[
  ('Location from GPS', 'లొకేషన్ — GPS నుంచి'),
  ('Kind of business from the name', 'షాప్ రకం — పేరు చూసి'),
  ('Description written', 'వివరణ రాశాం'),
  ('Opening hours', 'తెరిచే సమయం'),
  ('Phone from your sign-in', 'ఫోన్ — మీ సైన్-ఇన్ నంబర్'),
  ('Pages and tools for this kind', 'ఈ రకానికి పేజీలు, టూల్స్'),
  ('Agents ready', 'ఏజెంట్లు రెడీ'),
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
    this.placeSaid = false,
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

  /// The person told the place in their own words: the map adds only its point.
  final bool placeSaid;

  String description({required bool te}) => te ? descriptionTe : askodoxInWords(descriptionEn);

  String kindLabel({required bool te}) {
    for (final c in choices) {
      if (c.key == subcategory) return te ? c.te : askodoxInWords(c.en);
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
        placeSaid: placeSaid,
      );

  /// The shop's point on the map (null = none). [label] = the map's words for it, taken where the person said none; an
  /// empty one means the map knows no name, and the words of the place before are not this place.
  AskodoxAutoSetupDraft withPin(double? lat, double? lng, {String? label, bool? said}) {
    final words = label?.trim();
    return AskodoxAutoSetupDraft(
      name: name,
      subcategory: subcategory,
      category: category,
      choices: choices,
      descriptionEn: descriptionEn,
      descriptionTe: descriptionTe,
      hours: hours,
      place: words == null || placeSaid ? place : (words.length > 200 ? words.substring(0, 200) : words), // the server takes 200
      stateCode: stateCode,
      lat: lat,
      lng: lng,
      placeSaid: said ?? placeSaid,
    );
  }

  /// "My shop is not here": the phone's words for that place go with its point; words the person said stay.
  AskodoxAutoSetupDraft notHere() => withPin(null, null, label: '');

  /// A chip tapped: the main kind (and its category) change; the pages follow it on the server.
  AskodoxAutoSetupDraft withKind(String key) {
    for (final c in choices) {
      if (c.key == key) return _copy(subcategory: c.key, category: c.parent);
    }
    return this;
  }

  AskodoxAutoSetupDraft withState(String code) => _copy(stateCode: code);

  /// The person said a new value for one line (their own words replace ours; empty words change nothing). [marked] = the
  /// point is the person's own answer: words said where the map had none only name it.
  AskodoxAutoSetupDraft withSaid(String field, String said, {required bool te, bool marked = false}) {
    final text = said.trim();
    if (text.isEmpty) return this;
    return switch (field) {
      'description' => _copy(descriptionEn: text, descriptionTe: text),
      'hours' => _copy(hours: text),
      // Another place in words: the phone's own point is not that place any more.
      'place' => marked && place.isEmpty
          ? _copy(place: text).withPin(lat, lng, said: true)
          : _copy(place: text).withPin(null, null, said: true),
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
