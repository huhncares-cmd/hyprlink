// Every text of the app exists in English and German, and nothing is left over.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/l10n/de.dart';
import 'package:hyprlink/l10n/l10n.dart';
import 'package:hyprlink/main.dart';

final _placeholder = RegExp(r'\{\w+\}');
Set<String> _placeholders(String s) => _placeholder.allMatches(s).map((m) => m[0]!).toSet();

/// The strings of the Android part: name to text.
Map<String, String> _android(String folder) {
  final xml = File('android/app/src/main/res/$folder/strings.xml').readAsStringSync();
  return {for (final m in RegExp(r'<string name="(\w+)">(.*?)</string>').allMatches(xml)) m[1]!: m[2]!};
}

void main() {
  tearDown(() => L10n.update(const [Locale('en')]));

  final code = [
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart') && !f.path.endsWith('de.dart')) f.readAsStringSync(),
  ].join('\n').replaceAll(RegExp(r"'\n\s+'"), '');

  test('every text has its German version', () {
    final used = RegExp(r"""\btr\(\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""").allMatches(code).map((m) => (m[1] ?? m[2]!).replaceAll(r'\n', '\n')).toSet();
    expect(used.length, greaterThan(300));
    expect(used.where((s) => !de.containsKey(s)), isEmpty);
  });

  test('no German text without a place in the app', () {
    bool used(String s) {
      final raw = s.replaceAll('\n', r'\n');
      return code.contains("'$raw'") || code.contains('"$raw"');
    }

    expect(de.keys.where((s) => !used(s)), isEmpty);
  });

  test('both languages fill in the same values and use the same tone', () {
    for (final MapEntry(:key, :value) in de.entries) {
      expect(_placeholders(value), _placeholders(key), reason: key);
      expect('$key$value', isNot(contains('—')), reason: key);
      expect(value.trim(), isNotEmpty, reason: key);
    }
  });

  test('the Android part speaks the same languages', () {
    final en = _android('values'), german = _android('values-de');
    expect(german.keys, en.keys);
    final value = RegExp(r'%\d\$[sd]');
    for (final name in en.keys) {
      expect(value.allMatches(german[name]!).map((m) => m[0]), value.allMatches(en[name]!).map((m) => m[0]), reason: name);
    }
    final offered = File('android/app/src/main/res/xml/locales_config.xml').readAsStringSync();
    expect(RegExp('android:name="([a-z]+)"').allMatches(offered).map((m) => m[1]), L10n.supported.map((l) => l.languageCode));
  });

  test('texts, numbers and unknown languages', () {
    expect(L10n.update(const [Locale('fr'), Locale('de', 'AT')]), isTrue);
    expect(tr('Settings'), 'Einstellungen');
    expect(tr('Type on {host}', {'host': r'a{host}$1'}), r'Auf a{host}$1 tippen');
    expect((decimal(7.56, 1), percent(40)), ('7,6', '40\u00a0%'));
    expect(L10n.update(const [Locale('fr')]), isTrue);
    expect((tr('Settings'), decimal(7.56, 1), percent(40)), ('Settings', '7.6', '40%'));
    expect(L10n.update(const [Locale('en', 'GB')]), isFalse);
  });

  testWidgets('another language in the Android settings changes the open page and keeps its state', (t) async {
    for (final c in const ['files', 'media', 'vault', 'store', 'update']) {
      final channel = MethodChannel('dev.matjeschk.hyprlink/$c');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }
    t.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(t.platformDispatcher.clearLocalesTestValue);
    await t.pumpWidget(const HyprLinkApp());
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.text('Enter code manually'));
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byType(TextField), 'half a code');
    t.platformDispatcher.localesTestValue = const [Locale('de')];
    await t.pump();
    expect(find.text('Code manuell eingeben'), findsOneWidget);
    expect(find.text('Enter code manually'), findsNothing);
    expect(find.text('half a code'), findsOneWidget);
  });
}
