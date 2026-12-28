/// A number with its word, the way people say it in Telugu: "1 బిల్లు",
/// "2 బిల్లులు" (never "1 బిల్లులు"). Pure Dart, so domain files can use it.
String askodoxHowMany(Object? n, String one, String many) => '$n' == '1' ? '1 $one' : '$n $many';
