// All settings live on one sheet: they are read, changed and kept there, and nowhere else.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/app_update.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/pc_pill.dart';
import 'package:hyprlink/services/native.dart';
import 'package:hyprlink/widgets/notification_apps_sheet.dart';
import 'package:hyprlink/widgets/settings_sheet.dart';
import 'package:hyprlink/widgets/ui.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const names = ['files', 'media', 'vault', 'store', 'update'];
  late Map<String, String> store;
  late List<String> calls;
  late bool allowed;
  late AppState state;

  setUp(() {
    store = {};
    calls = [];
    allowed = true;
    AppUpdate.instance.reset();
    for (final n in names) {
      messenger.setMockMethodCallHandler(MethodChannel('dev.matjeschk.hyprlink/$n'), (call) async {
        final args = call.arguments is Map ? call.arguments as Map : const {};
        switch (call.method) {
          case 'get':
            return store[args['key']];
          case 'set':
            store['${args['key']}'] = '${args['value']}';
          case 'isEnabled':
            return true;
          case 'isAlwaysRun':
            return false;
          case 'notificationMirrorStatus':
            return {'permission': allowed, 'enabled': true};
          default:
            calls.add('${call.method} ${args['enabled'] ?? ''}'.trim());
        }
        return null;
      });
    }
    state = AppState(FakeApi(), onSessionLost: () {})..connection = ConnectionStatus.connected;
  });

  tearDown(() {
    state.dispose();
    for (final n in names) {
      messenger.setMockMethodCallHandler(MethodChannel('dev.matjeschk.hyprlink/$n'), null);
    }
  });

  Future<void> open(WidgetTester t, {AppState? s, Size size = const Size(411, 2000)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value), home: Scaffold(body: SettingsSheet(state: s, api: s?.api))));
    await t.pumpAndSettle();
  }

  testWidgets('one app can be kept from the PC', (t) async {
    messenger.setMockMethodCallHandler(Native.files, (call) async {
      if (call.method == 'notificationApps') {
        return [
          for (final (name, blocked) in const [('Zebra', true), ('mail', false), ('Bank', false)]) {'package': 'x.$name', 'name': name, 'blocked': blocked},
        ];
      }
      calls.add('${call.method} ${call.arguments}');
      return null;
    });
    t.view.physicalSize = const Size(411, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value), home: const Scaffold(body: NotificationAppsSheet())));
    await t.pumpAndSettle();
    expect([for (final row in t.widgetList<ToggleRow>(find.byType(ToggleRow))) (row.title, row.value)], [('Zebra', false), ('Bank', true), ('mail', true)]);
    await t.enterText(find.byType(TextField), 'BAN');
    await t.pumpAndSettle();
    await t.tap(find.text('Bank'));
    await t.pumpAndSettle();
    expect(calls, ['setNotificationAppBlocked {package: x.Bank, blocked: true}']);
    expect(t.widget<ToggleRow>(find.byType(ToggleRow)).value, isFalse);
  });

  testWidgets('what is changed here is kept and reaches Android', (t) async {
    await open(t, s: state);
    await t.tap(find.text('Press Enter after sending'));
    await t.pumpAndSettle();
    expect(state.sendEnter, isFalse);
    expect(store['send_enter'], '0');

    final slider = find.byType(LevelSlider);
    await t.tapAt(t.getTopRight(slider) + const Offset(-4, 20));
    await t.pumpAndSettle();
    expect(state.pointerSpeed, closeTo(AppState.maxPointerSpeed, 0.2));
    expect(double.parse(store['pointer_speed']!), closeTo(state.pointerSpeed, 0.01));

    // Two separate things: switching one leaves the other alone.
    await t.tap(find.byKey(const Key('settings-copy-files')));
    await t.pumpAndSettle();
    expect((store['auto_clip_media_sync'], store['auto_clip_sync']), ('1', null));
    await t.tap(find.byKey(const Key('settings-copy-text')));
    await t.pumpAndSettle();
    expect((store['auto_clip_media_sync'], store['auto_clip_sync']), ('1', '0'));

    expect(find.text('Only on Wi-Fi. Saves battery.'), findsOneWidget);
    await t.tap(find.byKey(const Key('settings-always')));
    await t.pumpAndSettle();
    expect(calls.last, 'setAlwaysRun true');
    expect(find.text('Also on mobile data. Uses more battery.'), findsOneWidget);

    await t.tap(find.byKey(const Key('settings-background')));
    await t.pumpAndSettle();
    expect(calls.last, 'setEnabled false');
    expect(find.byKey(const Key('settings-always')), findsOneWidget, reason: 'notifications still use it');
    await t.tap(find.text('Show on the PC'));
    await t.pumpAndSettle();
    expect(calls.last, 'setNotificationMirror false');
    expect(find.byKey(const Key('settings-always')), findsNothing);
  });

  testWidgets('stored values are back after a restart', (t) async {
    store = {'pointer_speed': '3.10', 'send_enter': '0'};
    state.start();
    await t.pump(const Duration(milliseconds: 100));
    expect(state.pointerSpeed, 3.1);
    expect(state.sendEnter, isFalse);
    state.dispose();
    state = AppState(FakeApi(), onSessionLost: () {});
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('notifications ask Android first, and coming back shows the switch', (t) async {
    allowed = false;
    await open(t, s: state);
    expect(find.text('Tap to allow access in the Android settings'), findsOneWidget);
    await t.tap(find.text('Show on the PC'));
    expect(calls.last, 'openNotificationSettings');

    allowed = true;
    for (final step in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(step);
    }
    await t.pumpAndSettle();
    expect(find.text('Read and reply to messages there. Includes sign-in codes.'), findsOneWidget);
  });

  testWidgets('before pairing only what needs no PC, on a small phone too', (t) async {
    await open(t, size: const Size(320, 480));
    expect(find.text('Allow screenshots'), findsOneWidget);
    expect(find.text('About HyprLink'), findsOneWidget);
    expect(find.text('Stay connected'), findsNothing);
    expect(find.text('Press Enter after sending'), findsNothing);
    await open(t, s: state, size: const Size(320, 480));
    expect(t.takeException(), isNull);
  });

  testWidgets('the longest page title fits next to the buttons, even with a long PC name', (t) async {
    await t.runAsync(() => (FontLoader(HyprTheme.font)..addFont(Future.value(ByteData.sublistView(File('assets/fonts/GoogleSansFlex.ttf').readAsBytesSync())))).load());
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    state.api.session = state.api.session.copyWith(hostname: 'workstation-in-the-attic');
    await t.pumpWidget(MaterialApp(theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value), home: Scaffold(body: PageTop('Assistant', trailing: topActions(state)))));
    expect(t.renderObject<RenderParagraph>(find.text('Assistant')).didExceedMaxLines, isFalse);
  });

  test('no other page has a switch for a setting', () {
    final others = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') && f.readAsStringSync().contains(' ToggleRow('));
    // ui.dart defines the row, the share sheet asks about the one file that is being sent.
    expect(others.map((f) => f.uri.pathSegments.last).toSet(), {'ui.dart', 'settings_sheet.dart', 'notification_apps_sheet.dart', 'share_sheet.dart'});
  });
}
