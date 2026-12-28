import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'de.dart';

/// The language of the app. Android decides it: the language of the phone, or the one chosen for
/// HyprLink under Settings, Apps, Language. Everything that is not translated appears in English.
class L10n {
  L10n._();

  static const supported = [Locale('en'), Locale('de')];

  static String _language = _pick(PlatformDispatcher.instance.locales);
  static String get language => _language;
  static bool get _german => _language == 'de';

  static String _pick(List<Locale> wanted) => basicLocaleListResolution(wanted, supported).languageCode;

  /// Takes over the languages Android reports. Returns true if the app now speaks another one.
  static bool update([List<Locale>? wanted]) {
    final next = _pick(wanted ?? PlatformDispatcher.instance.locales);
    if (next == _language) return false;
    _language = next;
    return true;
  }
}

/// [english] in the language of the app, with {name} replaced from [values].
/// test/l10n_test.dart makes sure that every text has its translation.
String tr(String english, [Map<String, Object?> values = const {}]) {
  assert(de.containsKey(english), 'No German for "$english" in de.dart');
  final text = L10n._german ? de[english] ?? english : english;
  if (values.isEmpty) return text;
  return text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values.containsKey(m[1]) ? '${values[m[1]]}' : m[0]!);
}

/// "7.6" or "7,6".
String decimal(num value, int digits) {
  final text = value.toStringAsFixed(digits);
  return L10n._german ? text.replaceFirst('.', ',') : text;
}

/// "50%" or "50 %", with a space that does not break.
String percent(Object? value) => L10n._german ? '${'$value'.replaceFirst('.', ',')}\u00a0%' : '$value%';

/// The PC calls a chat "New Chat" until it has a title.
String chatTitle(String title) => title == 'New Chat' ? tr('New chat') : title;
