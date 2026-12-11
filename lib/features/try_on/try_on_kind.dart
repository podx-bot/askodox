/// Which result cards get the "ట్రై చేసి చూడు" (try it) button (tester 2026-12-11: the hanger showed on every card with
/// a photo, even on a fever tablet; "బట్టలు, కలర్లు, బూట్లు, బెల్ట్లు ... వేసుకుంటే ఎలా ఉంటుంది"). Only things a person
/// WEARS ('on_me') or puts in a HOME ('in_home'); '' = no try-on. The words are the card's own title / line, in any of
/// English, Telugu or Hindi. The try-on page still lets the person switch between the two.
String askodoxTryOnMode(String words) {
  final low = ' ${words.toLowerCase()} ';
  if (_notToTry.hasMatch(low) || _notToTryIndic.any(low.contains)) return '';
  if (_onMe.hasMatch(low) || _onMeIndic.any(low.contains)) return 'on_me';
  if (_inHome.hasMatch(low) || _inHomeIndic.any(low.contains)) return 'in_home';
  return '';
}

// Medicines, food, services and jobs are never tried on, whatever else the title says ("Paracip-650 Tablet").
final _notToTry = RegExp(
    r'\b(tablets?|capsules?|syrup|medicine|ointment|injection|\d+\s?mg|food|recipe|biryani|repair|service|course|'
    r'job|salary|vacancy|insurance|loan|recharge|ticket|rice|atta|dal|oil|flour|sugar|masala|tea|coffee|grocery|'
    r'vegetables?|fruits?|milk|\d+\s?(kg|kgs|gm|grams?|ml|litres?|liters?))\b');
const _notToTryIndic = [
  'మాత్ర', 'టాబ్లెట్', 'మందు', 'సిరప్', 'బియ్యం', 'కిలో', 'गोली', 'टैबलेट', 'दवा', 'सिरप', 'चावल', 'किलो',
];

final _onMe = RegExp(r'\b(sarees?|saris?|dress(es)?|shirts?|t-?shirts?|kurt[ai]s?|lehengas?|chudidars?|salwars?|'
    r'churidars?|jeans|trousers?|pants?|shorts|skirts?|frocks?|blouses?|jackets?|hoodies?|sweaters?|blazers?|'
    r'sherwanis?|dhotis?|lungis?|nighty|nighties|leggings|dupattas?|kurta sets?|ethnic wear|kids wear|'
    r'shoes?|sneakers?|sandals?|slippers?|chappals?|heels|boots|footwear|flip ?flops?|'
    r'belts?|watch(es)?|smart ?watch(es)?|rings?|necklaces?|chains?|earrings?|jhumkas?|bangles?|bracelets?|'
    r'jewell?e?ry|anklets?|pendants?|nose ?pins?|mangalsutra|sunglasses|spectacles|eye ?glasses|eyewear|'
    r'caps?|hats?|handbags?|bags?|backpacks?|purses?|clutch|scarf|scarves|stoles?|ties?|helmets?)\b');
const _onMeIndic = [
  'చీర', 'డ్రెస్', 'షర్ట్', 'చొక్కా', 'కుర్తా', 'కుర్తీ', 'లంగా', 'ఓణీ', 'జీన్స్', 'ప్యాంట్', 'పంచె',
  'చెప్పులు', 'బూట్లు', 'షూ', 'బెల్ట్', 'వాచ్', 'ఉంగరం', 'నెక్లెస్', 'గొలుసు', 'కమ్మలు', 'జుంకా',
  'గాజులు', 'కళ్లద్దాలు', 'కళ్ళద్దాలు', 'బ్యాగ్', 'టోపీ', 'నగలు', 'హారం',
  'साड़ी', 'कुर्ता', 'कुर्ती', 'कमीज', 'शर्ट', 'लहंगा', 'जूते', 'चप्पल', 'घड़ी', 'अंगूठी', 'चूड़ी',
  'चश्मा', 'बैग', 'बेल्ट', 'गहने', 'झुमके', 'टोपी',
];

final _inHome = RegExp(r'\b(sofas?|couch|chairs?|tables?|dining set|beds?|cots?|mattress(es)?|wardrobes?|almirahs?|'
    r'cupboards?|curtains?|carpets?|rugs?|lamps?|chandeliers?|wall ?art|paintings?|wall ?clocks?|mirrors?|shelf|'
    r'shelves|tv units?|bookcases?|recliners?|wallpapers?|tiles|flooring|planters?|plant pots?|vases?|'
    r'showcases?|shoe racks?|study tables?|office chairs?|swing|jhoola|bean ?bags?|cushions?|bedsheets?|'
    r'tvs?|televisions?|smart tv|refrigerators?|fridges?|washing machines?)\b');
const _inHomeIndic = [
  'సోఫా', 'కుర్చీ', 'టేబుల్', 'మంచం', 'పరుపు', 'బీరువా', 'కర్టెన్', 'తివాచీ', 'కార్పెట్', 'దీపం',
  'అద్దం', 'ఉయ్యాల', 'టైల్స్',
  'सोफा', 'कुर्सी', 'मेज', 'पलंग', 'गद्दा', 'अलमारी', 'पर्दा', 'कालीन', 'झूला', 'शीशा',
];
