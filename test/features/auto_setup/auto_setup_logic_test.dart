import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/auto_setup/auto_setup_logic.dart';

void main() {
  final guess = <String, Object?>{
    'name': 'Lakshmi Chicken Centre',
    'subcategory': 'chicken',
    'category': 'meat_fish',
    'choices': [
      {'key': 'chicken', 'parent': 'meat_fish', 'en': 'Chicken', 'te': 'చికెన్'},
      {'key': 'mutton', 'parent': 'meat_fish', 'en': 'Mutton', 'te': 'మటన్'},
    ],
    'description_en': 'Lakshmi Chicken Centre -- Chicken in Vuyyuru.',
    'description_te': 'Lakshmi Chicken Centre -- Vuyyuru లో చికెన్.',
    'hours': '6:00 AM - 1:00 PM',
    'place': 'Vuyyuru, Andhra Pradesh',
    'state_code': '37',
  };

  test('the guess becomes a full preview in the person\'s language', () {
    final d = AskodoxAutoSetupDraft.fromGuess(guess, lat: 16.36, lng: 80.84);
    expect(d.kindLabel(te: true), 'చికెన్');
    expect(d.description(te: true), contains('Vuyyuru లో'));
    expect(d.toCreate(te: false)['lat'], '16.360000');
    expect(d.toCreate(te: false)['state_code'], '37');
  });

  test('a chip changes the kind; spoken words replace one line only', () {
    final d = AskodoxAutoSetupDraft.fromGuess(guess).withKind('mutton').withSaid('hours', ' 5 AM - 12 PM ', te: true);
    expect(d.subcategory, 'mutton');
    expect(d.hours, '5 AM - 12 PM');
    expect(d.description(te: true), contains('చికెన్'));
    expect(d.withSaid('hours', '   ', te: true).hours, '5 AM - 12 PM', reason: 'empty words change nothing');
    expect(d.withKind('not-a-choice').subcategory, 'mutton');
  });

  test('the place on the map: words said anew drop it, the map never writes over said words', () {
    final d = AskodoxAutoSetupDraft.fromGuess(guess, lat: 16.36, lng: 80.84);
    final marked = d.withPin(16.4, 80.9, label: 'Bus stand, Gudivada');
    expect((marked.lat, marked.lng, marked.place), (16.4, 80.9, 'Bus stand, Gudivada'));
    final said = marked.withSaid('place', 'Temple street', te: true);
    expect((said.lat, said.lng, said.place), (null, null, 'Temple street'));
    expect(said.toCreate(te: true)['lat'], '');
    final again = said.withPin(16.4, 80.9, label: 'Bus stand, Gudivada');
    expect((again.lat, again.place), (16.4, 'Temple street'));
    expect(again.withKind('mutton').withSaid('hours', '6 AM', te: true).lat, 16.4, reason: 'another line changes nothing here');
    expect(d.withPin(null, null).toProfile(te: true).containsKey('lat'), isFalse);
  });

  test('"not here" takes the phone\'s words too, never the person\'s own; a street named later keeps a marked place', () {
    final d = AskodoxAutoSetupDraft.fromGuess(guess, lat: 16.36, lng: 80.84);
    expect(d.place, isNotEmpty);
    expect((d.notHere().lat, d.notHere().place), (null, ''));
    final said = d.withSaid('place', 'Temple street', te: true).withPin(16.4, 80.9, label: 'Bus stand');
    expect(said.notHere().place, 'Temple street');
    final nameless = d.withPin(16.4, 80.9, label: '');
    expect(nameless.place, '', reason: "the phone's words are not this place");
    final named = nameless.withSaid('place', 'Canal road, Gudivada', te: true, marked: true);
    expect((named.lat, named.lng, named.place), (16.4, 80.9, 'Canal road, Gudivada'));
    expect(nameless.withSaid('place', 'Canal road', te: true).lat, isNull, reason: 'a guess nobody answered is dropped as before');
  });

  test('undo leaves that line out of the saved details', () {
    final d = AskodoxAutoSetupDraft.fromGuess(guess, lat: 1, lng: 2);
    final p = d.toProfile(te: true, without: {'hours', 'address'});
    expect(p.containsKey('hours'), isFalse);
    expect(p.containsKey('address'), isFalse);
    expect(p.containsKey('lat'), isFalse);
    expect(p['description'], isNotEmpty);
    expect(p['subcategory'], 'chicken');
  });

  test('every step shown while filling has words in both languages', () {
    expect(askodoxAutoSetupSteps, isNotEmpty);
    for (final (en, te) in askodoxAutoSetupSteps) {
      expect(en, isNotEmpty);
      expect(te, isNotEmpty);
    }
  });
}
