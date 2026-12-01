# ASKODOX release R8 rules (owner 2026-12-01: make the app hard to reverse engineer).
# Classes named in the manifest (activities, services, receivers) are kept by R8 itself.
# Method channels are called by name strings, so their handlers need no keep rule.

# Readable crash lines (file + line), names stay renamed.
-keepattributes SourceFile,LineNumberTable,*Annotation*,Signature,InnerClasses,EnclosingMethod
-renamesourcefileattribute SourceFile

# Flutter embedding + plugin registrant (looked up by name).
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-dontwarn io.flutter.embedding.**

# Flutter's deferred-components hook names Play Core classes the app does not ship.
-dontwarn com.google.android.play.core.**

# Firebase Messaging: our service subclasses the FlutterFire one (named in the manifest).
-keep class io.flutter.plugins.firebase.messaging.** { *; }
-keep class com.google.firebase.messaging.** { *; }

# Google Play services ML Kit (face check, document scanner) load parts by name.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-dontwarn com.google.mlkit.**

# Our payment-alert listener / receivers / player keep their members (callbacks from Android by name).
-keepclassmembers class com.askodox.askodox.** {
    public void on*(...);
}

# ASKODOX calls (flutter_webrtc): libwebrtc calls these Java classes from native code by name (JNI).
-keep class org.webrtc.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }
-dontwarn org.webrtc.**
