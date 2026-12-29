import 'dart:typed_data';

/// Not a browser: never an iPhone web app.
bool askodoxWebIsIos() => false;

/// Not a browser: never opened from the Home Screen.
bool askodoxWebIsStandalone() => false;

/// Not a browser: no screen wake lock here.
bool askodoxWebCanKeepScreenOn() => false;

Future<bool> askodoxWebKeepScreenOn() async => false;

Future<void> askodoxWebLetScreenSleep() async {}

/// Not a browser: the phone plays sound itself.
Future<bool> askodoxWebUnlockSound() async => false;

Future<bool> askodoxWebPlay(Uint8List audio, {String mime = 'audio/mpeg'}) async => false;

/// Not a browser: no Notification permission to read.
String askodoxWebNotificationPermission() => 'unsupported';
