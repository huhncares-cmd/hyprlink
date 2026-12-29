import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/main.dart';
import 'package:hyprlink/screens/home_screen.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/widgets/pc_pill.dart';

StoredSession _pc(String name, String slot) =>
    StoredSession(baseUrl: 'https://192.168.1.2$slot:8765', hostname: name, token: 'token-$name', certPin: 'pin-$name', slot: slot);

/// No PC answers.
class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoClient();
}

class _NoClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => throw const SocketException('unreachable');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final store = <String, String>{};
  final media = <MethodCall>[];
  final vault = <MethodCall>[];

  /// Fails from this write on, like a phone that is switched off.
  int? diesAt;
  var writes = 0;

  setUp(() {
    store.clear();
    media.clear();
    vault.clear();
    diesAt = null;
    writes = 0;
    HttpOverrides.global = _NoNetwork();
    void mock(String channel, Object? Function(MethodCall) answer) =>
        messenger.setMockMethodCallHandler(MethodChannel('dev.matjeschk.hyprlink/$channel'), (call) async => answer(call));
    mock('store', (call) {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (call.method == 'get') return store[args['key']];
      if (diesAt != null && ++writes >= diesAt!) throw PlatformException(code: 'OFF');
      args['value'] == null ? store.remove(args['key']) : store['${args['key']}'] = '${args['value']}';
      return null;
    });
    mock('media', (call) {
      media.add(call);
      return call.method == 'consumeOpenMedia' ? false : null;
    });
    mock('vault', (call) {
      vault.add(call);
      return call.method == 'deviceId' ? 'dev' : null;
    });
    mock('files', (_) => null);
    mock('update', (_) => null);
  });

  Future<List<String>> names() async => [(await SessionStore.load()).hostname, for (final pc in await SessionStore.others()) pc.hostname];

  test('switching keeps the login of every PC', () async {
    await SessionStore.save(_pc('a', ''));
    expect(await SessionStore.freeSlot(), '2');
    await SessionStore.switchTo(_pc('b', '2'), previous: _pc('a', ''));
    expect(await names(), ['b', 'a']);
    expect(await SessionStore.freeSlot(), '3');
    await SessionStore.switchTo(_pc('c', '3'), previous: _pc('b', '2'));
    await SessionStore.switchTo((await SessionStore.others()).last, previous: _pc('c', '3'));
    expect(await names(), ['a', 'c', 'b']);
    expect((await SessionStore.load()).token, 'token-a');
    expect([for (final pc in await SessionStore.others()) (pc.token, pc.certPin, pc.slot)], [('token-c', 'pin-c', '3'), ('token-b', 'pin-b', '2')]);
  });

  test('a PC that was signed out is not kept, and its place is free again', () async {
    await SessionStore.save(_pc('a', ''));
    await SessionStore.switchTo(_pc('b', '2'), previous: const StoredSession(hostname: 'a'));
    expect(await names(), ['b']);
    expect(await SessionStore.freeSlot(), '');
    expect(store.keys, ['session']);
  });

  test('no PC is lost when the phone goes off in between', () async {
    for (final step in [1, 2, 3]) {
      store.clear();
      diesAt = null;
      await SessionStore.save(_pc('a', ''));
      await SessionStore.switchTo(_pc('b', '2'), previous: _pc('a', ''));
      diesAt = step;
      writes = 0;
      expect(await SessionStore.switchTo(_pc('a', ''), previous: _pc('b', '2')), step == 3, reason: 'step $step');
      expect((await names()).toSet(), {'a', 'b'}, reason: 'step $step');
      expect((await names()).length, 2, reason: 'step $step');
    }
  });

  test('a session of an older version is the first PC', () async {
    store['session'] = jsonEncode({'base_url': 'https://10.0.0.2:8765', 'token': 't', 'cert_pin': 'p'});
    expect((await SessionStore.load()).slot, '');
    expect(await SessionStore.others(), isEmpty);
    store['other_pcs'] = 'damaged';
    expect(await SessionStore.others(), isEmpty);
  });

  test('a late answer of the PC before does not bring it back', () async {
    await SessionStore.save(_pc('b', '2'));
    final old = HyprApiClient(_pc('a', ''), saves: false);
    expect(await old.learnServerIps(['192.168.1.77'], 8765), isTrue);
    expect((await SessionStore.load()).hostname, 'b');
  });

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await SessionStore.save(_pc('a', ''));
    await SessionStore.switchTo(_pc('b', '2'), previous: _pc('a', ''));
    await t.pumpWidget(const HyprLinkApp());
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  }

  Map<dynamic, dynamic> service() => media.lastWhere((c) => c.method == 'start').arguments as Map;

  testWidgets('a tap on the other PC uses it, in the background too', (t) async {
    await start(t);
    expect((service()['token'], service()['pin'], service()['slot']), ('token-b', 'pin-b', '2'));
    await t.tap(find.byType(PcPill).first);
    await settle(t);
    expect(find.text('Pair another PC'), findsOneWidget);
    media.clear();
    await t.tap(find.text('a'));
    await settle(t);
    expect(await names(), ['a', 'b']);
    // The old login is forgotten before the new one arrives, and nothing of the old PC follows.
    expect([for (final c in media) if (c.method == 'stop' || c.method == 'start') c.method], ['stop', 'start']);
    expect((service()['token'], service()['pin'], service()['slot']), ('token-a', 'pin-a', ''));
    expect(vault.where((c) => c.method == 'clear'), isEmpty);
    await stop(t);
  });

  testWidgets('the other PC can be removed with its keys', (t) async {
    await start(t);
    await t.tap(find.byType(PcPill).first);
    await settle(t);
    await t.tap(find.byTooltip('Remove a'));
    await settle(t);
    await t.tap(find.text('Remove'));
    await settle(t);
    expect(await names(), ['b']);
    expect((vault.singleWhere((c) => c.method == 'clear').arguments as Map)['slot'], '');
    await stop(t);
  });

  testWidgets('nothing changes if pairing another PC is given up', (t) async {
    await start(t);
    await t.tap(find.byType(PcPill).first);
    await settle(t);
    await t.tap(find.text('Pair another PC'));
    await settle(t);
    expect(find.text('Scan QR code'), findsOneWidget);
    await t.tap(find.text('Back'));
    await settle(t);
    expect(find.byType(PcPill), findsWidgets);
    expect(await names(), ['b', 'a']);
    expect(media.where((c) => c.method == 'stop'), isEmpty);
    expect(vault.where((c) => c.method == 'clear'), isEmpty);
    await stop(t);
  });

  testWidgets('a PC that is paired once more is only listed once', (t) async {
    await start(t);
    final again = HyprApiClient(_pc('b', '2').copyWith(token: 'newer'), saves: false);
    again.session = StoredSession.fromJson({...again.session.toJson(), 'slot': '3'});
    t.widget<HomeScreen>(find.byType(HomeScreen)).onSwitchPc!(again);
    await settle(t);
    expect(await names(), ['b', 'a']);
    expect(((await SessionStore.load()).token, again.saves), ('newer', true));
    expect([for (final c in vault) if (c.method == 'clear') (c.arguments as Map)['slot']], ['2']);
    await stop(t);
  });

  testWidgets('after signing out the next PC takes over', (t) async {
    await start(t);
    await t.tap(find.byType(PcPill).first);
    await settle(t);
    await t.ensureVisible(find.text('Sign out'));
    await t.tap(find.text('Sign out'));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await settle(t);
    expect(await names(), ['a']);
    expect(service()['pin'], 'pin-a');
    expect(find.text('Signed out of b. Now using a.'), findsOneWidget);
    expect((vault.singleWhere((c) => c.method == 'clear').arguments as Map)['slot'], '2');
    await stop(t);
  });
}
