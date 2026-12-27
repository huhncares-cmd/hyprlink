// Updates from GitHub: off for apps from a store until the user agrees, never without asking,
// and the state of a download survives closing the sheet.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_update.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/settings_sheet.dart';

const _channel = MethodChannel('dev.matjeschk.hyprlink/update');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final u = AppUpdate.instance;
  late Map<String, dynamic> status;
  late List<String> calls;
  Object? Function()? onCheck;

  setUp(() {
    u.reset();
    calls = [];
    status = {'official': true, 'store': '', 'enabled': true, 'auto': false};
    onCheck = () => {'version': '3.1.0', 'newer': true, 'size': 58074181, 'notes': '- New things'};
  });

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'setEnabled':
          status['enabled'] = (call.arguments as Map)['enabled'];
        case 'setAuto':
          status['auto'] = (call.arguments as Map)['enabled'];
        case 'check':
          return onCheck!();
        case 'install' || 'cancel':
          return null;
      }
      return status;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
    await t.pumpWidget(MaterialApp(theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value), home: const Scaffold(body: SettingsSheet())));
    await t.pumpAndSettle();
  }

  Future<void> progress(WidgetTester t, Map<String, dynamic> args) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name, const StandardMethodCodec().encodeMethodCall(MethodCall('progress', args)), (_) {});
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('opening the settings asks GitHub nothing', (t) async {
    await open(t);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(calls, ['status']);
  });

  testWidgets('from a store it is off and only goes on after the warning', (t) async {
    status = {'official': true, 'store': 'F-Droid', 'enabled': false, 'auto': false};
    await open(t);
    expect(find.text('Off, updates come from F-Droid'), findsOneWidget);
    expect(find.text('Check for updates'), findsNothing);

    await t.tap(find.byKey(const Key('settings-updates')));
    await t.pumpAndSettle();
    expect(find.textContaining('skip the checks F-Droid makes'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(calls, ['status']);

    await t.tap(find.byKey(const Key('settings-updates')));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn on'));
    await t.pumpAndSettle();
    expect(calls, ['status', 'setEnabled']);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(u.auto, isFalse);
  });

  testWidgets('a build with another signature cannot turn it on', (t) async {
    status = {'official': false, 'store': '', 'enabled': true, 'auto': false};
    await open(t);
    expect(find.textContaining('Only works in the official app'), findsOneWidget);
    expect(find.byKey(const Key('settings-updates')), findsNothing);
    expect(find.text('Check for updates'), findsNothing);
  });

  testWidgets('checks, downloads, asks and can be cancelled', (t) async {
    await open(t);
    await t.tap(find.text('Check for updates'));
    await t.pumpAndSettle();
    expect(find.text('Version 3.1.0'), findsOneWidget);
    expect(find.textContaining('New things', findRichText: true), findsOneWidget);
    expect(calls, isNot(contains('install')));

    await t.tap(find.text('Download and install'));
    await t.pump(const Duration(milliseconds: 400));
    await progress(t, {'phase': 'download', 'percent': 42});
    expect(find.text('Cancel, 42 % loaded'), findsOneWidget);
    await t.tap(find.text('Cancel, 42 % loaded'));
    await progress(t, {'phase': 'cancelled'});
    expect(calls.last, 'cancel');
    expect(find.text('Download and install'), findsOneWidget);

    await t.tap(find.text('Download and install'));
    await progress(t, {'phase': 'confirm'});
    expect(find.text('Install'), findsOneWidget);
    expect(find.textContaining('Android asks'), findsOneWidget);
    await progress(t, {'phase': 'error', 'message': 'No space'});
    expect(find.text('No space'), findsWidgets);
    expect(u.step, UpdateStep.idle);
  });

  testWidgets('says when there is nothing newer or no connection', (t) async {
    onCheck = () => throw PlatformException(code: 'UPDATE', message: 'The connection to GitHub failed');
    await open(t);
    await t.tap(find.text('Check for updates'));
    await t.pumpAndSettle();
    expect(find.text('The connection to GitHub failed'), findsOneWidget);

    onCheck = () => {'version': '3.0.0', 'newer': false, 'size': 1, 'notes': ''};
    await t.tap(find.text('Check for updates'));
    await t.pumpAndSettle();
    expect(find.text('You have the newest version'), findsOneWidget);
    expect(find.text('The connection to GitHub failed'), findsNothing);
  });
}
