import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import '../l10n/l10n.dart';
import 'hypr_api_client.dart';

/// The desktop's login shell running in a PTY, mirrored into an xterm [Terminal].
///
/// Output arrives as a live event stream (with offsets, so a reconnect continues exactly
/// where it stopped); every key typed in the terminal is sent straight to the PTY. The shell
/// keeps running on the desktop while the app is away and is re-attached by its id.
class RemoteTerminal extends ChangeNotifier {
  final HyprApiClient api;
  final void Function() onVaultLost;

  RemoteTerminal(this.api, {required this.onVaultLost}) {
    terminal.onOutput = send;
    terminal.onResize = (cols, rows, _, _) {
      _cols = cols;
      _rows = rows;
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 250), () {
        if (_id.isNotEmpty && !exited) {
          api.terminalResize(_id, cols, rows).catchError((_) => <String, dynamic>{});
        }
      });
    };
    _bytes.stream.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(terminal.write);
  }

  final terminal = Terminal(maxLines: 5000);
  final _bytes = StreamController<List<int>>();
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _resizeTimer;
  Timer? _retry;
  Future<void> _sendChain = Future.value();

  String _id = '';
  int _offset = 0;
  int _cols = 80;
  int _rows = 24;
  bool _wanted = false;

  bool connected = false;
  bool connecting = false;
  bool exited = false;
  String error = '';

  String get status => exited
      ? tr('The session has ended. Start a new one with the arrow above.')
      : connected
          ? tr('Connected')
          : connecting
              ? tr('Connecting…')
              : (error.isNotEmpty ? error : tr('Not connected'));

  /// Opens (or re-attaches to) the shell and starts streaming. Safe to call repeatedly.
  Future<void> connect() async {
    _wanted = true;
    if (connected || connecting) return;
    connecting = true;
    error = '';
    notifyListeners();
    try {
      final res = await api.terminalOpen(_cols, _rows, _id);
      if (res['requires_vault'] == true || res['requires_2fa'] == true || res['_status'] == 401) {
        _wanted = false;
        onVaultLost();
        return;
      }
      if (res['ok'] != true) {
        error = (res['error'] ?? tr('The terminal is not available')).toString();
        return;
      }
      final id = res['id'].toString();
      if (id != _id) {
        // a new shell: start from a clean screen
        if (_id.isNotEmpty) terminal.write('\x1bc');
        _id = id;
        _offset = 0;
      }
      exited = false;
      _listen();
    } catch (e) {
      error = tr("The PC isn't responding");
      _scheduleRetry();
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  void _listen() {
    _sub?.cancel();
    connected = true;
    _sub = api.terminalStream(_id, _offset).listen(
      (ev) {
        if (ev['d'] != null) {
          _bytes.add(base64Decode(ev['d'] as String));
          _offset = (ev['o'] as num).toInt();
        } else if (ev['exit'] != null) {
          exited = true;
          terminal.write('\r\n\x1b[2m[${tr('Session ended')}]\x1b[0m\r\n');
        } else if (ev['error'] == 403 || ev['error'] == 401) {
          _wanted = false;
          onVaultLost();
        } else if (ev['error'] == 404) {
          exited = true; // the desktop no longer knows this shell (bridge restarted)
        }
      },
      onDone: _closed,
      onError: (_) => _closed(),
      cancelOnError: true,
    );
  }

  void _closed() {
    connected = false;
    notifyListeners();
    if (exited && _wanted) {
      // shell gone: next connect() starts a new one
      _id = '';
    } else {
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    _retry?.cancel();
    if (!_wanted || exited) return;
    _retry = Timer(const Duration(seconds: 2), connect);
  }

  /// Sends keystrokes / text to the shell, in order.
  void send(String data) {
    if (_id.isEmpty || exited || data.isEmpty) return;
    final id = _id;
    _sendChain = _sendChain.then((_) => api.terminalInput(id, data)).catchError((_) => <String, dynamic>{});
  }

  /// Types a command line into the shell and presses Enter.
  Future<void> runCommand(String command) async {
    await connect();
    send('$command\r');
  }

  /// Ends the current shell and opens a fresh one.
  Future<void> restart() async {
    final old = _id;
    _sub?.cancel();
    connected = false;
    exited = false;
    _id = '';
    _offset = 0;
    terminal.write('\x1bc');
    if (old.isNotEmpty) {
      try {
        await api.terminalClose(old);
      } catch (_) {}
    }
    await connect();
  }

  /// Stops streaming (vault locked); clears local scrollback when [clearScreen] is true.
  void disconnect({bool clearScreen = false}) {
    _wanted = false;
    _retry?.cancel();
    _sub?.cancel();
    connected = false;
    connecting = false;
    if (clearScreen) {
      _id = '';
      _offset = 0;
      exited = false;
      terminal.write('\x1bc');
    }
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    _resizeTimer?.cancel();
    _bytes.close();
    super.dispose();
  }
}
