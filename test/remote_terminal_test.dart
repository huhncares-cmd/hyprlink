import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/remote_terminal.dart';

import 'support/fake_api.dart';

String _screen(RemoteTerminal t) {
  final buf = t.terminal.buffer;
  return [for (var i = 0; i < buf.lines.length; i++) buf.lines[i].toString()].join('\n');
}

void main() {
  late FakeApi api;
  late int vaultLost;
  late RemoteTerminal term;

  setUp(() {
    api = FakeApi();
    vaultLost = 0;
    term = RemoteTerminal(api, onVaultLost: () => vaultLost++);
    api.responses['/api/v1/term/open'] = {'ok': true, 'id': 'sh1'};
  });

  tearDown(() => term.dispose());

  test('a locked Vault on open stops without streaming or retrying', () async {
    api.responses['/api/v1/term/open'] = {'ok': false, 'requires_vault': true};
    await term.connect();
    expect(vaultLost, 1);
    expect(api.streams, isEmpty);
    expect(term.connected, isFalse);
  });

  test('output is rendered and a reconnect resumes at the last offset', () async {
    await term.connect();
    expect(term.connected, isTrue);
    expect(api.streamOffsets, [0]);
    api.streams.single.add({'d': base64Encode(utf8.encode('hello from desktop')), 'o': 18});
    await pumpEventQueue();
    expect(_screen(term), contains('hello from desktop'));

    // Stream drops (network) -> retry re-attaches to the same shell at offset 18.
    await api.streams.single.close();
    await pumpEventQueue();
    expect(term.connected, isFalse);
    await term.connect();
    expect(api.streamOffsets, [0, 18]);
    expect(api.to('/api/v1/term/open').last.body?['id'], 'sh1');
  });

  test('a 403 on the stream reports Vault loss and stops reconnecting', () async {
    await term.connect();
    api.streams.single.add({'error': 403});
    await pumpEventQueue();
    expect(vaultLost, 1);
  });

  test('shell exit is shown and no input is sent afterwards', () async {
    await term.connect();
    api.streams.single.add({'exit': 0});
    await pumpEventQueue();
    expect(term.exited, isTrue);
    expect(term.status, startsWith('The session has ended'));
    term.send('ls\r');
    await pumpEventQueue();
    expect(api.to('/api/v1/term/input'), isEmpty);
  });

  test('keystrokes reach the PTY in order', () async {
    await term.connect();
    for (final k in ['e', 'c', 'h', 'o', '\r']) {
      term.send(k);
    }
    await pumpEventQueue();
    expect(api.to('/api/v1/term/input').map((c) => c.body?['data']).join(), 'echo\r');
    expect(api.to('/api/v1/term/input').every((c) => c.body?['id'] == 'sh1'), isTrue);
  });

  test('disconnect(clearScreen) forgets the shell; restart closes the old one', () async {
    await term.connect();
    await term.restart();
    expect(api.to('/api/v1/term/close').single.body?['id'], 'sh1');

    term.disconnect(clearScreen: true);
    expect(term.connected, isFalse);
    term.send('x');
    await pumpEventQueue();
    expect(api.to('/api/v1/term/input'), isEmpty);
  });
}
