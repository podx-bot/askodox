// The few browser things the iPhone web app needs (owner 2026-12-14): which phone this is, keeping the screen on
// while the payment voice page is open, and playing ASKODOX's own voice after the person's first tap.
//
// Phones (Android) get [web_bridge_stub.dart]: every call is a no-op, so nothing here reaches the Android app.
export 'web_bridge_stub.dart' if (dart.library.js_interop) 'web_bridge_web.dart';
