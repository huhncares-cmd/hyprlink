import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';

/// Counts what the app asks for. No network.
class _FakeApi extends HyprApiClient {
  _FakeApi() : super(const StoredSession(baseUrl: 'https://192.168.1.20:8765', token: 't', certPin: 'AA'));

  int polls = 0;
  bool away = false;
  final scans = <bool>[];

  @override
  Future<Map<String, dynamic>> fetchLive([Map<String, String> phone = const {}]) async {
    polls++;
    if (away) throw const FormatException('away');
    return {'ok': true, '_status': 200};
  }

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (away) throw const FormatException('away');
    return {'ok': true, '_status': 200};
  }

  @override
  Future<DiscoveredHost?> findPinnedDesktop({bool deepScan = true}) async {
    scans.add(deepScan);
    return null;
  }
}

void main() {
  const media = MethodChannel('dev.matjeschk.hyprlink/media');
  const files = MethodChannel('dev.matjeschk.hyprlink/files');
  late bool appHasToAsk;
  late DateTime now;
  late _FakeApi api;
  late AppState state;

  setUp(() {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    appHasToAsk = false;
    now = DateTime(2026, 7, 1, 12);
    AppState.clock = () => now;
    messenger.setMockMethodCallHandler(media, (call) async => call.method == 'appHasToAsk' ? appHasToAsk : null);
    messenger.setMockMethodCallHandler(files, (_) async => null);
    api = _FakeApi();
    state = AppState(api, onSessionLost: () {});
  });
  tearDown(() => AppState.clock = DateTime.now);

  Future<int> pollsWithin(WidgetTester tester, int seconds) async {
    final before = api.polls;
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    return api.polls - before;
  }

  testWidgets('in the background only the service listens to the PC', (tester) async {
    state.start();
    expect(await pollsWithin(tester, 20), 10);
    state.onAppPaused();
    expect(await pollsWithin(tester, 600), 0);

    await state.onPushWaiting();
    expect(api.polls, 11);
    expect(await pollsWithin(tester, 60), 0);

    await state.onAppResumed();
    expect(await pollsWithin(tester, 20), 10);
    state.dispose();
  });

  testWidgets('without the service the app asks itself, but less often', (tester) async {
    appHasToAsk = true;
    state.start();
    state.onAppPaused();
    expect(await pollsWithin(tester, 60), 6);
    api.away = true;
    await pollsWithin(tester, 60);
    expect(await pollsWithin(tester, 600), 10);
    expect(api.scans, isEmpty, reason: 'nobody is waiting for a search');
    state.dispose();
  });

  testWidgets('a push is fetched later if the PC did not answer', (tester) async {
    state.start();
    await pollsWithin(tester, 2);
    state.onAppPaused();
    api.away = true;
    await state.onPushWaiting();
    expect(await pollsWithin(tester, 10), 1);
    api.away = false;
    expect(await pollsWithin(tester, 10), 1);
    expect(await pollsWithin(tester, 60), 0);
    state.dispose();
  });

  testWidgets('the search through the whole network becomes rare', (tester) async {
    api.away = true;
    state.start();
    await pollsWithin(tester, 3600);
    final deep = api.scans.where((d) => d).length;
    expect(deep, inInclusiveRange(12, 17)); // it was one every 25 s, so 144
    api.scans.clear();
    state.onAppPaused();
    await pollsWithin(tester, 600);
    expect(api.scans, isEmpty);
    await state.onAppResumed();
    await pollsWithin(tester, 4);
    expect(api.scans.first, isTrue, reason: 'whoever opens the app wants the PC now');
    state.dispose();
  });
}
