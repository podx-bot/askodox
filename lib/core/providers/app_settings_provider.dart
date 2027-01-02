import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/localization/askodox_language_catalog.dart';
import '../../config/theme/askodox_font_loader.dart';

enum VoicePreference { automatic, male, female }

extension VoicePreferenceStorage on VoicePreference {
  String get storageValue => name;

  static VoicePreference fromStorage(String? value) =>
      VoicePreference.values.where((item) => item.name == value).firstOrNull ??
      VoicePreference.automatic;
}

@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.locale,
    this.voicePreference = VoicePreference.automatic,
    this.said = false,
  });

  final ThemeMode themeMode;
  final Locale? locale;

  /// The person asked for this language of the buttons (in the talk or in the menu): the chat's own buttons follow it too, not the
  /// language they happen to speak (owner's phone 2027-01-02: "buttons in English", and the box stayed in Telugu).
  final bool said;
  final VoicePreference voicePreference;

  AppSettings copyWith({
    ThemeMode? themeMode,
    Locale? locale,
    VoicePreference? voicePreference,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        locale: locale ?? this.locale,
        voicePreference: voicePreference ?? this.voicePreference,
        said: said,
      );
}

class AppSettingsNotifier extends Notifier<AppSettings> {
  static const _localeKey = 'askodox.locale';
  static const _saidKey = 'askodox.locale.said';
  static const _voicePreferenceKey = 'askodox.voice.preference';
  bool _localeChangedInSession = false;
  bool _voiceChangedInSession = false;

  @override
  AppSettings build() {
    Future.microtask(_restorePersistedSettings);
    return const AppSettings();
  }

  Future<void> _restorePersistedSettings() async {
    final preferences = await SharedPreferences.getInstance();

    var nextLocale = state.locale;
    var nextVoicePreference = state.voicePreference;
    final said = _localeChangedInSession ? state.said : preferences.getBool(_saidKey) ?? false;

    if (!_localeChangedInSession) {
      final languageCode = preferences.getString(_localeKey);
      if (AskodoxLanguageCatalog.supports(languageCode)) {
        nextLocale = Locale(AskodoxLanguageCatalog.normalize(languageCode));
      }
    }

    // Owner 2026-11-23: ONE app voice (female, every language) -- the Profile Automatic / Male / Female choice is
    // gone, so a choice saved by an older build is dropped and never restored.
    if (!_voiceChangedInSession) {
      nextVoicePreference = VoicePreference.automatic;
      if (preferences.containsKey(_voicePreferenceKey)) {
        unawaited(preferences.remove(_voicePreferenceKey));
      }
    }

    state = AppSettings(
      themeMode: state.themeMode,
      locale: nextLocale,
      voicePreference: nextVoicePreference,
      said: said,
    );
  }

  void setThemeMode(ThemeMode mode) => state = state.copyWith(themeMode: mode);

  void setLocale(Locale locale, {bool said = false}) {
    final normalizedCode = AskodoxLanguageCatalog.normalize(locale.languageCode);
    final normalizedLocale = Locale(normalizedCode);
    _localeChangedInSession = true;
    state = AppSettings(
      themeMode: state.themeMode,
      locale: normalizedLocale,
      voicePreference: state.voicePreference,
      said: said,
    );
    unawaited(_persistLocale(normalizedCode, said));
    // Speed fix 7: the new language's letters, fetched once if they are not inside the app.
    unawaited(AskodoxFontLoader.instance.ensureForLanguage(normalizedCode));
  }

  Future<void> _persistLocale(String languageCode, bool said) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_localeKey, languageCode);
    await (said ? preferences.setBool(_saidKey, true) : preferences.remove(_saidKey));
  }

  void useSystemLocale() {
    _localeChangedInSession = true;
    state = AppSettings(
      themeMode: state.themeMode,
      locale: null,
      voicePreference: state.voicePreference,
    );
    unawaited(_clearPersistedLocale());
  }

  Future<void> _clearPersistedLocale() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_localeKey);
    await preferences.remove(_saidKey);
  }

  void setVoicePreference(VoicePreference preference) {
    _voiceChangedInSession = true;
    state = state.copyWith(voicePreference: preference);
    unawaited(_persistVoicePreference(preference));
  }

  Future<void> _persistVoicePreference(VoicePreference preference) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_voicePreferenceKey, preference.storageValue);
  }
}

final appSettingsProvider =
    NotifierProvider<AppSettingsNotifier, AppSettings>(AppSettingsNotifier.new);
