import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/models/hypr_models.dart';
import 'package:hyprlink/screens/tabs/assistant_tab.dart';
import 'package:hyprlink/screens/tabs/control_tab.dart';
import 'package:hyprlink/screens/tabs/files_tab.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/key_grid.dart';
import 'package:hyprlink/widgets/media_player.dart';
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

  group('PC clipboard', () {
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    const media = '/api/v1/clipboard/media';

    void copyOnPc(int seq, Map<String, dynamic> item) {
      api.responses['/api/v1/clipboard'] = {
        'ok': true,
        'item': item,
        'history': [{'id': 'c$seq', ...item}],
      };
      state.handleRemoteClipboardForTest({'seq': seq, 'source': 'desktop', ...item});
      state.setPointerSpeed(state.pointerSpeed); // tells its listeners, like every answer of the PC
    }

    Future<void> open(WidgetTester tester, {bool active = true}) async {
      state.modules = {'clipboard': true, 'files': false};
      await tester.pumpWidget(_wrap(FilesTab(state: state, active: active)));
      await tester.pumpAndSettle();
    }

    const picture = {'kind': 'image', 'media_id': 'ab12', 'filename': 'clipboard.png', 'text': 'clipboard.png', 'size': 70};

    testWidgets('a picture copied on the PC appears by itself, and a tap shows it', (tester) async {
      copyOnPc(1, {'kind': 'text', 'text': 'before'});
      await open(tester);
      expect(find.text('before'), findsOneWidget);

      api.pictures['ab12'] = png;
      copyOnPc(2, picture);
      await tester.pumpAndSettle();
      expect(find.text('before'), findsNothing);
      expect(find.byType(Image), findsOneWidget);

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    testWidgets('a picture that failed to load is tried again', (tester) async {
      copyOnPc(1, picture);
      await open(tester);
      expect(find.byType(Image), findsNothing);
      api.pictures['ab12'] = png;
      copyOnPc(2, picture);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(api.to(media).length, 2);
      copyOnPc(3, picture); // loaded pictures are kept
      await tester.pumpAndSettle();
      expect(api.to(media).length, 2);
    });

    testWidgets('nothing is loaded while another page is on the screen', (tester) async {
      copyOnPc(1, {'kind': 'text', 'text': 'before'});
      await open(tester, active: false);
      api.pictures['ab12'] = png;
      copyOnPc(2, picture);
      await tester.pumpAndSettle();
      expect(api.to(media), isEmpty);
      await open(tester);
      expect(find.byType(Image), findsOneWidget);
    });

    test('after a restart of the PC, which counts from the beginning, new copies arrive again', () async {
      final written = <Object?>[];
      messenger.setMockMethodCallHandler(channels.first, (call) async {
        if (call.method == 'setClipboardText') written.add((call.arguments as Map)['text']);
        return true;
      });
      for (final (seq, text) in [(40, 'a'), (41, 'b'), (1, 'after the restart'), (2, 'c')]) {
        state.handleRemoteClipboardForTest({'seq': seq, 'kind': 'text', 'text': text, 'source': 'desktop'});
      }
      await Future<void>.delayed(Duration.zero);
      expect(written, ['b', 'c']);
    });
  });

  group('FilesTab', () {
    testWidgets('Vault-protected files show the gate and never list the desktop', (tester) async {
      state.modules = {'clipboard': false, 'files': true};
      state.vaultModules = {'files': true};
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pump();

      expect(find.byType(VaultGate), findsOneWidget);
      expect(find.text('Send files'), findsNothing);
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
      expect(find.text('Send files'), findsOneWidget);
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

    testWidgets('files are loaded once the PC answers', (tester) async {
      state.modules = {'clipboard': false, 'files': true};
      api.failing = true;
      await tester.pumpWidget(_wrap(FilesTab(state: state)));
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('notes.md'), findsNothing);

      api.failing = false;
      api.responses['/api/v1/files'] = {
        'ok': true,
        'dir': '/home/u',
        'directories': const [],
        'files': [
          {'name': 'notes.md', 'path': '/home/u/notes.md', 'size': 3},
        ],
      };
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('notes.md'), findsOneWidget);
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

    testWidgets('Ctrl, Shift, Alt and Super stay on for the next key', (tester) async {
      state.modules = {'trackpad': false, 'macropad': false, 'workspaces': false, 'media': false, 'keyboard': true};
      await tester.pumpWidget(_wrap(ControlTab(state: state)));
      await tester.pump();
      final field = find.byType(TextField);
      Map<String, dynamic> last() => api.to('/api/v1/input/keyboard').last.body!;

      await tester.enterText(field, 'half');
      await tester.tap(find.text('Ctrl'));
      await tester.pump();
      expect(find.text('half'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
      // The phone writes a capital letter at the start; that is not Shift.
      await tester.enterText(field, 'halfS');
      await tester.pump();
      expect(last(), {'key': 's', 'mods': ['ctrl']});
      expect(find.text('half'), findsOneWidget);

      // Used up: the next letter is text again.
      await tester.enterText(field, 'half a');
      await tester.pump();
      expect(api.to('/api/v1/input/keyboard'), hasLength(1));

      await tester.tap(find.text('Shift'));
      await tester.tap(find.text('Ctrl'));
      await tester.tap(find.text('Esc'));
      await tester.pump();
      expect(last(), {'key': 'esc', 'mods': ['ctrl', 'shift']});

      await tester.tap(find.text('Super'));
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(last(), {'key': 'enter', 'mods': ['super']});

      await tester.tap(find.text('Super'));
      await tester.tap(find.text('Super'));
      await tester.pump();
      expect(last(), {'key': 'super', 'mods': ['super']});

      final before = api.to('/api/v1/input/keyboard').length;
      await tester.tap(find.text('Alt'));
      await tester.tap(find.text('Alt'));
      await tester.pump();
      expect(api.to('/api/v1/input/keyboard'), hasLength(before));
      expect(find.text('half a'), findsOneWidget);
    });

    test('the letter of a shortcut is found wherever the cursor is', () {
      expect([insertedText('', 'q'), insertedText('abc', 'abxc'), insertedText('aa', 'aaa'), insertedText('abc', 'ab'), insertedText('', 'ü')], ['q', 'x', 'a', '', 'ü']);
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

  group('Control panels', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      state.modules = {for (final m in const ['trackpad', 'keyboard', 'macropad', 'workspaces', 'media']) m: true};
      state.activeWindowClass = 'kitty';
      await tester.pumpWidget(_wrap(ControlTab(state: state)));
      await tester.pumpAndSettle();
    }

    double pad(WidgetTester tester) => tester.getSize(find.byType(Trackpad)).height;

    testWidgets('one tap opens, one tap switches, a second tap closes', (tester) async {
      await open(tester);
      final before = pad(tester);
      expect(before, greaterThan(550));
      expect(find.text('Esc'), findsNothing);
      final places = {for (final name in const ['Keyboard', 'Macros', 'Spaces', 'Sound']) name: tester.getCenter(find.text(name))};

      await tester.tap(find.text('Keyboard'));
      await tester.pumpAndSettle();
      final small = pad(tester);
      expect(small, inInclusiveRange(250, before - 200));
      expect(find.text('Esc'), findsOneWidget);

      await tester.tap(find.text('Sound'));
      await tester.pumpAndSettle();
      expect(find.text('Esc'), findsNothing);
      expect(find.byType(VolumeSlider), findsOneWidget);
      expect(pad(tester), small, reason: 'switching must not move anything');
      for (final p in places.entries) {
        expect(tester.getCenter(find.text(p.key)), p.value, reason: '${p.key} stays where it was');
      }

      await tester.tap(find.text('Sound'));
      await tester.pumpAndSettle();
      expect(pad(tester), before);
      expect(find.byType(VolumeSlider), findsNothing);
    });

    testWidgets('quick taps during the animation end where the last one says', (tester) async {
      await open(tester);
      for (final name in const ['Keyboard', 'Macros', 'Sound', 'Spaces']) {
        await tester.tap(find.text(name).last);
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(find.text('10'), findsOneWidget);
      expect(find.text('Esc'), findsNothing);
    });

    testWidgets('a finger that moves a little still counts as a tap', (tester) async {
      await open(tester);
      final finger = await tester.startGesture(tester.getCenter(find.text('Keyboard')));
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(7, 0));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('Esc'), findsOneWidget);

      // Sliding off the button takes it back.
      final off = await tester.startGesture(tester.getCenter(find.text('Sound')));
      await off.moveBy(const Offset(0, -200));
      await off.up();
      await tester.pumpAndSettle();
      expect(find.text('Esc'), findsOneWidget);
    });

    testWidgets('going back closes the panel first', (tester) async {
      await open(tester);
      final before = pad(tester);
      await tester.tap(find.text('Spaces'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(pad(tester), before);
    });

    testWidgets('half-typed text survives a look at another panel', (tester) async {
      await open(tester);
      await tester.tap(find.text('Keyboard'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'half');
      await tester.tap(find.text('Sound'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keyboard'));
      await tester.pumpAndSettle();
      expect(find.text('half'), findsOneWidget);
    });

    testWidgets('every panel fits small phones, landscape and an open phone keyboard', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      state.modules = {for (final m in const ['trackpad', 'keyboard', 'macropad', 'workspaces', 'media']) m: true};
      for (final (size, keyboard) in const [(Size(320, 480), 0.0), (Size(780, 300), 0.0), (Size(412, 800), 330.0), (Size(320, 560), 290.0), (Size(1000, 700), 0.0)]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpWidget(_wrap(ControlTab(key: ValueKey(size), state: state)));
        await tester.pumpAndSettle();
        for (final name in const ['Keyboard', 'Macros', 'Spaces', 'Sound', 'Sound']) {
          await tester.tap(find.text(name).last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$name on $size');
        }
      }
    });

    testWidgets('a locked part keeps its place and asks for the fingerprint', (tester) async {
      await open(tester);
      state.vaultModules = {'keyboard': true};
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byType(VaultGate), findsNothing);
      await tester.tap(find.text('Keyboard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(VaultGate), findsOneWidget);
      expect(find.byType(Trackpad), findsOneWidget);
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
      await tester.tap(find.text('8'));
      await tester.pumpAndSettle();

      expect(api.to('/api/v1/desktop/action').last.body?['action'], 'workspace_8');
      expect(state.activeWorkspace, 8);
    });

    testWidgets('macros fit the window in front', (tester) async {
      await open(tester);
      await tester.tap(find.text('Macros'));
      await tester.pumpAndSettle();
      expect(find.text('Macros for kitty'), findsOneWidget);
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
      await tester.tap(find.text('Deny'));
      await tester.pump();
      expect(api.calls.lastWhere((c) => c.body?['id'] == 'c1').body?['approved'], isFalse);
    });
  });
}
