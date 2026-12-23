import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/models/hypr_models.dart';
import 'package:hyprlink/screens/tabs/assistant_tab.dart';
import 'package:hyprlink/screens/tabs/control_tab.dart';
import 'package:hyprlink/screens/tabs/files_tab.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/vault_gate.dart';

import 'support/fake_api.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channels = [
    MethodChannel('dev.matjeschk.hyprlink/files'),
    MethodChannel('dev.matjeschk.hyprlink/media'),
    MethodChannel('dev.matjeschk.hyprlink/vault'),
    MethodChannel('dev.matjeschk.hyprlink/store'),
  ];

  late FakeApi api;
  late AppState state;

  setUp(() {
    for (final c in channels) {
      messenger.setMockMethodCallHandler(c, (_) async => null);
    }
    api = FakeApi();
    state = AppState(api, onSessionLost: () {})..connection = ConnectionStatus.connected;
  });

  tearDown(() {
    state.dispose();
    for (final c in channels) {
      messenger.setMockMethodCallHandler(c, null);
    }
  });

  group('FilesTab', () {
    testWidgets('Vault-protected files show the gate and never list the desktop', (tester) async {
      state.modules = {'clipboard': false, 'files': true};
      state.vaultModules = {'files': true};
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pump();

      expect(find.byType(VaultGate), findsOneWidget);
      expect(find.text('Send file'), findsNothing);
      expect(api.to('/api/v1/files'), isEmpty);
    });

    testWidgets('unlocked files list the desktop directory', (tester) async {
      state.modules = {'clipboard': false, 'files': true};
      api.responses['/api/v1/files'] = {
        'ok': true,
        'dir': '/home/u',
        'parent': '/home',
        'directories': [
          {'name': 'Projects', 'path': '/home/u/Projects'},
        ],
        'files': [
          {'name': 'notes.md', 'path': '/home/u/notes.md', 'size': 12},
        ],
      };
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pumpAndSettle();

      expect(api.to('/api/v1/files'), hasLength(1));
      expect(find.byType(VaultGate), findsNothing);
      expect(find.text('Send file'), findsOneWidget);
      expect(find.textContaining('Projects'), findsWidgets);
      expect(find.textContaining('notes.md'), findsWidgets);
    });

    testWidgets('the eye toggle asks the desktop for hidden files and remembers it', (tester) async {
      final stored = <String, String>{};
      messenger.setMockMethodCallHandler(const MethodChannel('dev.matjeschk.hyprlink/store'), (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (call.method == 'set') stored[args['key'] as String] = args['value'] as String;
        return call.method == 'get' ? stored[args['key']] : null;
      });
      state.modules = {'clipboard': false, 'files': true};
      api.responses['/api/v1/files'] = {'ok': true, 'dir': '/home/u', 'parent': '/home', 'directories': [], 'files': []};
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(api.to('/api/v1/files').last.query?['hidden'], isNull);

      await tester.tap(find.byTooltip('Show hidden files'));
      await tester.pumpAndSettle();

      expect(api.to('/api/v1/files').last.query?['hidden'], '1');
      expect(api.to('/api/v1/files').last.query?['dir'], '/home/u');
      expect(stored['files_show_hidden'], '1');
      expect(find.byTooltip('Hide hidden files'), findsOneWidget);
    });

    testWidgets('a Vault loss reported by the desktop locks the tab again', (tester) async {
      state.modules = {'clipboard': false, 'files': true};
      state.vaultModules = {'files': true};
      api.shellToken = 'hl_vlt_x';
      state.setVault(true, triggerRefresh: false);
      api.responses['/api/v1/files'] = {'ok': false, 'requires_vault': true, '_status': 403};
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pumpAndSettle();

      expect(state.vaultOpen, isFalse);
      expect(find.byType(VaultGate), findsOneWidget);
    });
  });

  group('ControlTab', () {
    testWidgets('typed text is sent to the desktop keyboard', (tester) async {
      state.modules = {'trackpad': false, 'macropad': false, 'workspaces': false, 'media': false, 'keyboard': true};
      await tester.pumpWidget(_wrap(ControlTab(state: state)));
      await tester.pump();

      await tester.enterText(find.widgetWithText(TextField, 'Type on the PC'), 'hello');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pump();

      final sent = api.to('/api/v1/input/keyboard').single.body!;
      expect(sent['text'], 'hello');
    });

    testWidgets('disabled or Vault-locked keyboard hides the input field', (tester) async {
      state.modules = {'trackpad': false, 'macropad': false, 'workspaces': false, 'media': false, 'keyboard': false};
      await tester.pumpWidget(_wrap(ControlTab(state: state)));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Type on the PC'), findsNothing);

      state.modules = {...state.modules, 'keyboard': true};
      state.vaultModules = {'keyboard': true};
      state.notifyListeners();
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Type on the PC'), findsNothing);
      expect(find.byType(VaultGate), findsOneWidget);
    });
  });

  group('Control sheet', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      state.modules = {for (final m in const ['trackpad', 'keyboard', 'macropad', 'workspaces', 'media']) m: true};
      state.activeWindowClass = 'kitty';
      await tester.pumpWidget(_wrap(ControlTab(state: state)));
      await tester.pumpAndSettle();
    }

    testWidgets('closed, the trackpad has the page; a shortcut pulls the sheet up', (tester) async {
      await open(tester);
      final before = tester.getSize(find.byType(Trackpad)).height;
      expect(before, greaterThan(500));

      await tester.tap(find.text('Keyboard'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Trackpad)).height, lessThan(before / 2));

      await tester.tap(find.byKey(const Key('sheet-handle')));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Trackpad)).height, before);
    });

    testWidgets('the handle also follows the finger', (tester) async {
      await open(tester);
      final before = tester.getSize(find.byType(Trackpad)).height;
      await tester.drag(find.byKey(const Key('sheet-handle')), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Trackpad)).height, lessThan(before / 2));
    });

    testWidgets('tapping, dragging and the strip reach the mouse of the PC', (tester) async {
      await open(tester);
      final mouse = api.to('/api/v1/input/mouse');

      await tester.tapAt(tester.getTopLeft(find.byType(Trackpad)) + const Offset(80, 80));
      await tester.pump(const Duration(milliseconds: 400));
      expect(mouse.last.body?['button'], 'left');

      await tester.dragFrom(tester.getTopLeft(find.byType(Trackpad)) + const Offset(60, 60), const Offset(80, 30));
      await tester.pumpAndSettle();
      expect(mouse.any((c) => (c.body?['dx'] as num? ?? 0) > 0), isTrue);

      await tester.drag(find.byKey(const Key('scroll-strip')), const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(mouse.any((c) => (c.body?['scroll_y'] as num? ?? 0) > 0), isTrue);

      await tester.tap(find.text('Right'));
      await tester.pumpAndSettle();
      expect(mouse.last.body?['button'], 'right');
    });

    testWidgets('workspaces switch and the current one is marked', (tester) async {
      await open(tester);
      await tester.tap(find.text('Spaces'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();

      expect(api.to('/api/v1/desktop/action').last.body?['action'], 'workspace_3');
      expect(state.activeWorkspace, 3);
    });

    testWidgets('macros fit the window in front', (tester) async {
      await open(tester);
      expect(find.text('Macros for kitty'), findsOneWidget);
      await tester.tap(find.text('Macros').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.to('/api/v1/input/keyboard').last.body, containsPair('key', 'c'));
    });
  });

  test('the offline page stays while the phone searches again', () {
    state.connection = ConnectionStatus.offline;
    expect(state.unreachable, isTrue);
    state.connection = ConnectionStatus.reconnecting;
    expect(state.unreachable, isTrue);
    state.connection = ConnectionStatus.connected;
    expect(state.unreachable, isFalse);
  });

  group('AssistantTab', () {
    PendingCommandConfirmation? pending() => PendingCommandConfirmation.fromJson({
          'id': 'c1',
          'command': 'rm -rf ~/tmp/cache',
          'sha256': 'a' * 64,
          'description': 'Clean cache',
          'expires_at': 9999999999.0,
        });

    testWidgets('AI behind the Vault shows only the gate', (tester) async {
      state.aiEnabled = true;
      state.vaultModules = {'ai': true};
      state.pendingConfirmation = pending();
      await tester.pumpWidget(_wrap(AssistantTab(state: state, onRunInShell: (_) {})));
      await tester.pump();

      expect(find.byType(VaultGate), findsOneWidget);
      expect(find.textContaining('rm -rf'), findsNothing);
    });

    testWidgets('a pending command shows the exact command and is approved by hash', (tester) async {
      state.aiEnabled = true;
      state.pendingConfirmation = pending();
      await tester.pumpWidget(_wrap(AssistantTab(state: state, onRunInShell: (_) {})));
      await tester.pump();

      expect(find.text('Clean cache'), findsOneWidget);
      expect(find.text('rm -rf ~/tmp/cache'), findsOneWidget);

      await tester.tap(find.text('Run'));
      await tester.pump();

      expect(state.pendingConfirmation, isNull);
      final call = api.calls.lastWhere((c) => c.body?['id'] == 'c1');
      expect(call.body?['sha256'], 'a' * 64);
      expect(call.body?['approved'], isTrue);
    });

    testWidgets('rejecting sends approved=false', (tester) async {
      state.aiEnabled = true;
      state.pendingConfirmation = pending();
      await tester.pumpWidget(_wrap(AssistantTab(state: state, onRunInShell: (_) {})));
      await tester.pump();
      await tester.tap(find.text('Reject'));
      await tester.pump();
      expect(api.calls.lastWhere((c) => c.body?['id'] == 'c1').body?['approved'], isFalse);
    });
  });
}
