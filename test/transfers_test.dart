import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/native.dart';
import 'package:hyprlink/services/transfers.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/share_sheet.dart';
import 'package:hyprlink/widgets/transfer_bar.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late FakeApi api;
  late AppState state;
  late List<MethodCall> calls;
  late Map<String, Completer<Object?>> running;
  late List<String> notices;

  Transfers t() => state.transfers;
  List<String> started() => [for (final c in calls) if (c.method != 'cancel') (c.arguments as Map)['name'] as String];
  const photos = [PhoneFile(uri: 'content://a/1', name: '1.jpg', size: 10), PhoneFile(uri: 'content://a/2', name: '2.jpg', size: 20)];

  Future<void> progress(String id, int done, int total) => messenger.handlePlatformMessage(
        Transfers.channel.name,
        Transfers.channel.codec.encodeMethodCall(MethodCall('progress', {'id': id, 'done': done, 'total': total})),
        (_) {},
      );

  Future<void> finish(String name, [Object? value]) async {
    final done = running.remove(name)!;
    value is PlatformException ? done.completeError(value) : done.complete(value ?? name);
    await pumpEventQueue();
  }

  setUp(() {
    calls = [];
    running = {};
    notices = [];
    for (final c in const ['files', 'media', 'vault', 'store']) {
      messenger.setMockMethodCallHandler(MethodChannel('dev.matjeschk.hyprlink/$c'), (_) async => null);
    }
    messenger.setMockMethodCallHandler(Transfers.channel, (call) {
      calls.add(call);
      if (call.method == 'cancel') return Future.value(true);
      return (running[(call.arguments as Map)['name'] as String] = Completer<Object?>()).future;
    });
    api = FakeApi();
    state = AppState(api, onSessionLost: () {})..connection = ConnectionStatus.connected;
    state.messages.listen(notices.add);
  });

  tearDown(() => state.dispose());

  test('several files go one after the other and are announced once', () async {
    t().pcTakesStreams = true;
    t().send(photos);
    await pumpEventQueue();
    expect(started(), ['1.jpg']);
    final args = calls.single.arguments as Map;
    expect((args['uri'], args['count'], args['stream'], args['token'], args['pin']), ('content://a/1', 0, true, 't', 'AA'));

    await progress(args['id'] as String, 5, 10);
    expect(t().items.first.progress, 0.5);
    await finish('1.jpg');
    expect(started(), ['1.jpg', '2.jpg']);
    expect((calls.last.arguments as Map)['count'], 2);
    expect(notices, isEmpty);
    await finish('2.jpg');
    expect(t().items, isEmpty);
    expect(notices, ['2 files sent to the PC']);
  });

  test('a failed file says why, does not stop the next one and can be repeated', () async {
    t().send(photos);
    await pumpEventQueue();
    await finish('1.jpg', PlatformException(code: 'TOO_LARGE'));
    final failed = t().items.first;
    expect((failed.state, failed.error), (TransferState.failed, 'HyprLink on the PC is too old for files over 32 MB'));
    await finish('2.jpg');
    expect(notices, ['Sent to the PC']);

    final id = (calls.first.arguments as Map)['id'];
    t().retry(failed);
    await pumpEventQueue();
    expect((calls.last.arguments as Map)['id'], id, reason: 'the PC continues the same upload');
    await finish('1.jpg', PlatformException(code: 'HTTP', message: 'Disk full', details: 507));
    expect(failed.error, 'Disk full');
    await t().cancel(failed);
    expect(t().items, isEmpty);
  });

  test('a locked PC locks the app too', () async {
    state.setVault(true, triggerRefresh: false);
    t().send([photos.first]);
    await pumpEventQueue();
    await finish('1.jpg', PlatformException(code: 'VAULT'));
    expect((state.vaultOpen, t().items.single.needsVault), (false, true));
  });

  test('cancel stops a running file and starts the next one', () async {
    t().send(photos);
    await pumpEventQueue();
    await t().cancel(t().items.first);
    expect(calls.last.method, 'cancel');
    await finish('1.jpg', PlatformException(code: 'CANCELLED'));
    expect(started(), ['1.jpg', '2.jpg']);
    expect(t().items.single.name, '2.jpg');
  });

  test('a file from the PC is fetched once, however often it is offered', () async {
    final saved = <String>[];
    state.savedFiles.listen((f) => saved.add(f.path));
    final first = t().receive('id 1', 'film.mkv', size: 100)!;
    expect(t().receive('id 1', 'film.mkv'), isNull);
    await pumpEventQueue();
    expect((calls.single.arguments as Map)['path'], '/api/v1/push/file?id=id+1');
    await finish('film.mkv', {'uri': 'content://m/9', 'path': 'Downloads/HyprLink/film.mkv'});
    expect((await first.finished)!.path, 'Downloads/HyprLink/film.mkv');
  });

  testWidgets('the share sheet names the files and hands them over', (tester) async {
    state.vaultModules = {'files': false};
    await tester.pumpWidget(MaterialApp(
      theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ShareToDesktopSheet.showFromPayload(context, state, {
              'files': [for (var i = 1; i <= 6; i++) {'uri': 'content://a/$i', 'name': '$i.jpg', 'size': i * 1024}],
            }),
            child: const Text('share'),
          ),
        ),
        bottomNavigationBar: TransferBar(state: state),
      ),
    ));
    await tester.tap(find.text('share'));
    await tester.pumpAndSettle();
    expect((find.text('3.jpg').evaluate().length, find.text('4.jpg').evaluate().length), (1, 0));
    expect(find.text('3 more files'), findsOneWidget);
    expect(find.text('Open on PC'), findsNothing);
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(t().items.length, 6);
    expect(find.byType(ShareToDesktopSheet), findsNothing);
    expect(find.textContaining('5 more'), findsOneWidget);

    running['1.jpg']!.completeError(PlatformException(code: 'OFFLINE'));
    await tester.pump();
    await tester.pump();
    expect(find.text("The PC isn't responding"), findsOneWidget);
    await tester.tap(find.byTooltip('Try again'));
    await tester.pump();
    expect(find.text("The PC isn't responding"), findsNothing);
    for (final file in t().items.toList()) {
      unawaited(t().cancel(file));
    }
    await tester.pumpWidget(const SizedBox());
  });
}
