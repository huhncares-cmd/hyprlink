import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/l10n/de.dart';
import 'package:hyprlink/l10n/l10n.dart';
import 'package:hyprlink/main.dart';
import 'package:hyprlink/screens/home_screen.dart';
import 'package:hyprlink/screens/login_screen.dart';
import 'package:hyprlink/services/app_update.dart';
import 'package:hyprlink/services/transfers.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/compat_sheet.dart';

import 'support/demo_pc.dart';

// Opens every page of the real app against [DemoPc], in every language: nothing may throw or run
// out of its box. With OUT=<folder> it also writes the pictures for the README and the stores, the
// German ones as <name>-de.png:
//   OUT=/tmp/shots flutter test test/screens_test.dart
//   ONLY=files   only scenes with this in their name
//   LIGHT=1      light colours
//   SCREEN, COVER  pictures for the screen of the PC and the album
final _out = Platform.environment['OUT'] ?? '';
final _only = Platform.environment['ONLY'] ?? '';
final _light = Platform.environment['LIGHT'] == '1';
const _ratio = 2.625;

void main() {
  late DemoPc pc;

  setUpAll(() async {
    Future<void> font(String family, String path) async {
      final bytes = File(path).readAsBytesSync();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }

    await font(HyprTheme.font, 'assets/fonts/GoogleSansFlex.ttf');
    await font(HyprTheme.monoFont, 'assets/fonts/JetBrainsMonoNerdFontMono-Regular.ttf');
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '';
    final icons = '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (File(icons).existsSync()) await font('MaterialIcons', icons);
  });

  Future<Uint8List> picture(String env, Color a, Color b) async {
    final path = Platform.environment[env] ?? '';
    if (path.isNotEmpty) return File(path).readAsBytesSync();
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 192, 108), Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(192, 108), [a, b]));
    final img = await rec.endRecording().toImage(192, 108);
    return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  }

  void shot(String name, Future<void> Function(WidgetTester tester) steps, {bool login = false}) {
    if (_only.isNotEmpty && !name.contains(_only)) return;
    for (final locale in L10n.supported) {
      final lang = locale.languageCode;
      final title = lang == 'en' ? name : '$name-$lang';
      testWidgets(title, (tester) async {
        L10n.update([locale]);
        addTearDown(() => L10n.update(const [Locale('en')]));
        tester.view.physicalSize = const Size(1080, 2410);
        tester.view.devicePixelRatio = _ratio;
        tester.view.padding = const FakeViewPadding(top: 100, bottom: 40);
        addTearDown(tester.view.reset);
        debugDisableShadows = false;
        AppUpdate.instance.reset();
        const update = MethodChannel('dev.matjeschk.hyprlink/update');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          update,
          (call) async => switch (call.method) {
            'status' => {'official': true, 'store': '', 'enabled': true, 'auto': true},
            'check' => {'version': '3.1.0', 'newer': true, 'size': 58074181, 'notes': '- Updates straight from GitHub\n- Sleeps while the PC is out of reach'},
            _ => null,
          },
        );
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(update, null));
        for (final c in const ['files', 'media', 'vault', 'store']) {
          final channel = MethodChannel('dev.matjeschk.hyprlink/$c');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async => switch (call.method) {
              'notificationMirrorStatus' => {'permission': true, 'enabled': true},
              'isEnabled' => true,
              'notificationApps' => [
                for (final (i, name) in const ['Bank', 'Calendar', 'Mail', 'Messages', 'Photos', 'Signal', 'Weather'].indexed) {'package': 'x.$i', 'name': name, 'blocked': i == 0},
              ],
              'pickFiles' => [
                for (final (i, name) in const ['beach.jpg', 'sunset-over-the-harbour-2026.jpg', 'trip.mp4'].indexed) {'uri': 'content://x/$i', 'name': name, 'size': 5400000 * (i * 40 + 1)},
              ],
              'getAppInfo' => {'version_name': '3.0.0', 'version_code': 12, 'device_model': 'Fairphone 5', 'android_release': '15', 'android_sdk': 35},
              'status' => {'available': true, 'paired': true, 'hasDeviceKey': true, 'hasVaultKey': true, 'deviceKeyHw': 'strongbox', 'vaultKeyHw': 'strongbox'},
              'createKeyPairSet' => {'device_public_key': 'a', 'vault_public_key': 'b'},
              'get' when (call.arguments as Map)['key'] == 'other_pcs' && name == 'my-pc' => jsonEncode([
                  {'base_url': 'https://192.168.1.44:8765', 'hostname': 'living-room', 'token': 't', 'cert_pin': 'BB', 'slot': '2'},
                ]),
              _ => null,
            },
          );
          addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
        }
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(Transfers.channel, (call) async {
          if (call.method != 'upload') return null;
          final progress = MethodCall('progress', {'id': (call.arguments as Map)['id'], 'done': 3400000, 'total': 5400000});
          await messenger.handlePlatformMessage(Transfers.channel.name, Transfers.channel.codec.encodeMethodCall(progress), (_) {});
          return Completer<Object?>().future;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(Transfers.channel, null));
        HyprTheme.paletteNotifier.value = HyprPalette(isDark: !_light);
        final (screen, cover) = (await tester.runAsync(() async => (await picture('SCREEN', Colors.indigo, Colors.teal), await picture('COVER', Colors.pink, Colors.orange))))!;
        pc = DemoPc(screen: screen, cover: cover);
        final frame = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
              builder: (context, child) => AnnotatedRegion(value: systemBars(!_light), child: child!),
              locale: locale,
              supportedLocales: L10n.supported,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: login ? LoginScreen(api: pc, onAuthenticated: () {}, autoScan: false) : HomeScreen(api: pc, onLogout: () {}),
            ),
          ),
        );
        await _settle(tester);
        await steps(tester);
        await tester.pump(const Duration(seconds: 2));
        await _settle(tester);
        if (_out.isNotEmpty) {
          await tester.runAsync(() async {
            final img = await (frame.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: _ratio);
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$_out/$title.png').writeAsBytesSync(png!.buffer.asUint8List());
          });
        }
        debugDisableShadows = true;
        expect(tester.takeException(), isNull);
        expect(_forgotten(tester), isEmpty, reason: 'still in English');
      expect(_cut(tester), isEmpty, reason: 'cut off');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
      });
    }
  }

  Future<void> go(WidgetTester t, String tab) async {
    await t.tap(find.text(tr(tab)).last);
    await _settle(t);
  }

  shot('control', (t) async {});
  shot('control-sheet', (t) async => t.tap(find.text(tr('Keyboard'))));
  shot('control-macros', (t) async => t.tap(find.text(tr('Macros'))));
  shot('control-spaces', (t) async => t.tap(find.text(tr('Spaces'))));
  shot('control-sound', (t) async => t.tap(find.text(tr('Sound'))));
  shot('settings', (t) async => t.tap(find.byTooltip(tr('Settings')).first));
  shot('settings-apps', (t) async {
    await t.tap(find.byTooltip(tr('Settings')).first);
    await _settle(t);
    final row = find.byKey(const Key('settings-notification-apps'));
    await t.ensureVisible(row);
    await _settle(t);
    await t.tap(row);
  });
  shot('offline', (t) async {
    pc.away = true;
    await t.pump(const Duration(seconds: 5));
  });
  shot('assistant-off', (t) async {
    await go(t, 'Assistant');
    final caps = Map<String, dynamic>.from(DemoPc.status['capabilities'] as Map);
    caps
      ..['ai'] = false
      ..['modules'] = {...caps['modules'] as Map, 'ai': false};
    pc.responses['/api/v1/status'] = {...DemoPc.status, 'capabilities': caps};
    pc.responses['/api/v1/live'] = {...DemoPc.live, 'capabilities': caps};
    await t.pump(const Duration(seconds: 5));
    await _settle(t);
    expect(find.text(tr('Assistant')), findsNothing);
    expect(find.text(tr('Files')), findsWidgets);
  });
  shot('files', (t) => go(t, 'Files'));
  Future<void> share(WidgetTester t) async {
    await go(t, 'Files');
    await t.tap(find.text(tr('Send files')));
    await _settle(t);
  }

  shot('files-share', share);
  shot('files-sending', (t) async {
    await share(t);
    await t.tap(find.byIcon(Icons.fingerprint_rounded).evaluate().isEmpty ? find.text(tr('Send')) : find.text(tr('Unlock and send')));
    await _settle(t);
  });
  shot('pc', (t) => go(t, 'PC'));
  shot('terminal', (t) async {
    await go(t, 'PC');
    await t.tap(find.text(tr('Terminal')));
    await _settle(t);
    pc.streams.last.add({'d': base64Encode(utf8.encode(_shell.replaceAll('\n', '\r\n'))), 'o': _shell.length});
  });
  shot('windows', (t) async {
    await go(t, 'PC');
    await t.tap(find.text(tr('Windows')));
  });
  shot('window-menu', (t) async {
    await go(t, 'PC');
    await t.tap(find.text(tr('Windows')));
    await _settle(t);
    await t.tap(find.byTooltip(tr('More options')).first);
  });
  shot('system', (t) async {
    await go(t, 'PC');
    await t.tap(find.text(tr('System')));
  });
  shot('assistant', (t) async {
    await t.pump(const Duration(seconds: 3));
    await go(t, 'Assistant');
  });
  shot('assistant-new', (t) async {
    const session = {'id': 's9', 'title': 'New Chat'};
    pc.responses['/api/v1/status'] = {...DemoPc.status, 'history': const [], 'session': session};
    pc.responses['/api/v1/live'] = {'ok': true, '_status': 200, 'busy': false};
    pc.responses['/api/v1/sessions'] = {'ok': true, '_status': 200, 'history': const [], 'session': session};
    await go(t, 'Assistant');
    await t.tap(find.byTooltip(tr('New chat')));
    await _settle(t);
    expect(find.text(tr('How can I help?')), findsOneWidget);
  });
  shot('chats', (t) async {
    await go(t, 'Assistant');
    await t.tap(find.text('Disk is full').first);
  });
  shot('models', (t) async {
    await go(t, 'Assistant');
    await t.tap(find.text('Disk is full').first);
    await _settle(t);
    await t.tap(find.text('Gemini 2.5 Flash').last);
  });
  shot('memory', (t) async {
    await go(t, 'Assistant');
    await t.tap(find.byTooltip(tr('Memory')));
  });
  shot('my-pc', (t) async => t.tap(find.text('arch-pc').first));
  shot('player', (t) async {
    await go(t, 'PC');
    await t.tap(find.text('Night Train North').last);
  });
  shot('about', (t) async {
    await t.tap(find.byTooltip(tr('Settings')).first);
    await _settle(t);
    await t.ensureVisible(find.text(tr('About HyprLink')));
    await t.tap(find.text(tr('About HyprLink')));
  });
  shot('update', (t) async {
    await t.tap(find.byTooltip(tr('Settings')).first);
    await _settle(t);
    await t.ensureVisible(find.text(tr('Check for updates')));
    await t.tap(find.text(tr('Check for updates')));
  });
  shot('new-macro', (t) async {
    await t.tap(find.text(tr('Macros')).last);
    await _settle(t);
    await t.tap(find.byTooltip(tr('Add macro')));
  });
  shot('locked', (t) async {
    final caps = Map<String, dynamic>.from(DemoPc.status['capabilities'] as Map)..['effective_vault_modules'] = {'files': true, 'clipboard': true};
    pc.responses['/api/v1/status'] = {...DemoPc.status, 'capabilities': caps};
    pc.responses['/api/v1/live'] = {...DemoPc.live, 'capabilities': caps};
    await t.pump(const Duration(seconds: 3));
    await go(t, 'Files');
  });
  shot('clipboard-picture', (t) async {
    final clip = {'id': 'p1', 'kind': 'image', 'media_id': 'ab12', 'filename': 'clipboard.png', 'text': 'clipboard.png', 'size': 482000};
    await go(t, 'Files');
    pc.responses['/api/v1/clipboard'] = {'ok': true, 'text': '', 'item': clip, 'history': [clip, ...DemoPc.clips]};
    pc.responses['/api/v1/live'] = {...DemoPc.live, 'clipboard': {'seq': 99, 'source': 'desktop', ...clip}};
    await t.pump(const Duration(seconds: 3));
    await _settle(t);
  });
  for (final (name, info) in [
    ('app-too-old', {'auth_protocol': 99}),
    ('pc-too-old', {'desktop_version': '1.0.0'}),
  ]) {
    shot(name, (t) async {
      expect(find.byType(CompatSheet), findsNothing);
      pc.responses['/api/v1/live'] = {...DemoPc.live, ...info};
      await t.pump(const Duration(seconds: 3));
      await _settle(t);
      expect(find.byType(CompatSheet), findsOneWidget);
    });
  }
  shot('live', (t) async {
    await go(t, 'PC');
    await t.tap(find.byTooltip(tr('Fullscreen')).first);
    await _settle(t);
    t.view.physicalSize = const Size(2410, 1080);
    t.view.padding = FakeViewPadding.zero;
  });
  shot('login', (t) async {}, login: true);
  shot('login-wait', (t) async {
    await t.tap(find.text(tr('Enter code manually')));
    await _settle(t);
    final pin = List.filled(32, 'AB').join();
    await t.enterText(find.byType(TextField), 'hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwx&h=arch-pc&fp=$pin&u=https://192.168.1.20:8765');
    await t.testTextInput.receiveAction(TextInputAction.done);
  }, login: true);
}

const _shell =
    '\x1b[34m~\x1b[0m git -C dotfiles status -s\n'
    '\x1b[31m M\x1b[0m quickshell/Bar.qml\n'
    '\x1b[31m??\x1b[0m hypr/monitors.lua\n\n'
    '\x1b[34m~\x1b[0m df -h /\n'
    'Size  Used Avail Use%\n436G   73G  361G  17%\n\n'
    '\x1b[34m~\x1b[0m systemctl --user status hyprlink\n'
    'hyprlink.service - HyprLink bridge\n  Active: \x1b[32mactive (running)\x1b[0m\n  Memory: 61.2M\n\n'
    '\x1b[34m~\x1b[0m ';

/// Texts on the screen that have a German version but are shown in English.
Iterable<String> _forgotten(WidgetTester tester) =>
    L10n.language == 'en' ? const [] : tester.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').where((s) => (de[s] ?? s) != s && !de.containsValue(s) && !_names.contains(s));

/// Texts of the app that do not fit where they stand. Names and messages from the PC may be cut.
Iterable<String> _cut(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .where((w) => de.containsKey(w.data) || de.containsValue(w.data))
    .where((w) => tester.renderObject<RenderParagraph>(find.descendant(of: find.byWidget(w), matching: find.byType(RichText)).first).didExceedMaxLines)
    .map((w) => w.data!);

/// Folders on the PC, their names are not translated.
const _names = {'Documents', 'Pictures'};

/// Spinners never stop, so waiting for "settled" would hang: a fixed second is enough here.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 6)));
    await tester.pump(const Duration(milliseconds: 90));
  }
}
