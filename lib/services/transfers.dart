import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'hypr_api_client.dart';
import 'native.dart';

enum TransferState { waiting, running, done, failed }

/// One file on its way between phone and PC.
class Transfer {
  final String id;
  final String name;
  final bool toPc;

  /// What Android needs besides the login.
  final Map<String, Object> _job;
  TransferState state = TransferState.waiting;
  int done = 0;
  int total;
  String error = '';

  /// It failed because the PC was locked.
  bool needsVault = false;
  final _finished = Completer<SavedFile?>();

  Transfer._(this.id, this.name, {required this.toPc, required this.total, required Map<String, Object> job}) : _job = job;

  /// The file on this phone; null after a cancel, and for files sent to the PC.
  Future<SavedFile?> get finished => _finished.future;

  bool get active => state == TransferState.waiting || state == TransferState.running;

  /// 0 to 1, or null while the size is unknown.
  double? get progress => total > 0 ? (done / total).clamp(0, 1) : null;
}

/// A file that was saved on this phone.
class SavedFile {
  final String name;
  final String uri;

  /// Where the user finds it.
  final String path;
  const SavedFile(this.name, this.uri, this.path);

  Future<bool> open() async {
    try {
      return await Transfers.channel.invokeMethod<bool>('open', {'uri': uri, 'name': name}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Files between phone and PC, one after the other in each direction. Android moves them piece by piece
/// and goes on after a broken connection; see FileTransfer.kt.
class Transfers extends ChangeNotifier {
  static const channel = MethodChannel('dev.matjeschk.hyprlink/transfer');

  final HyprApiClient _api;

  /// The PC takes files of any size, since 3.4. Older ones get one piece of at most 32 MB.
  bool pcTakesStreams = false;

  /// All files that were on their way to the PC have arrived.
  void Function(int count)? onSent;

  /// The PC refused a file because it is locked.
  void Function()? onLocked;

  final List<Transfer> _items = [];
  final Set<Transfer> _uploads = {}; // sent, but others of the same share are still on their way
  bool _disposed = false;

  Transfers(this._api) {
    channel.setMethodCallHandler((call) async {
      if (call.method != 'progress' || call.arguments is! Map) return;
      final args = call.arguments as Map;
      final t = _items.where((t) => t.id == args['id'] && t.state == TransferState.running).firstOrNull;
      if (t == null) return;
      t.done = (args['done'] as num).toInt();
      if ((args['total'] as num) >= 0) t.total = (args['total'] as num).toInt();
      _changed();
    });
  }

  /// Waiting, running and failed ones. What arrived is gone from the list.
  List<Transfer> get items => UnmodifiableListView(_items);

  static final _random = math.Random.secure();
  static String _newId() => [for (var i = 0; i < 24; i++) _random.nextInt(16).toRadixString(16)].join();

  void send(List<PhoneFile> files, {bool open = false}) {
    for (final (i, f) in files.indexed) {
      _add(Transfer._(_newId(), f.name, toPc: true, total: f.size, job: {
        'uri': f.uri,
        'open': open,
        // The PC announces them once, with the last one.
        'count': i == files.length - 1 ? files.length : 0,
      }));
    }
  }

  /// Saves a file of the PC in the downloads of this phone.
  Transfer save(String remotePath, String name, {int size = -1}) => _add(_fromPc('/api/v1/files/download?path=${Uri.encodeQueryComponent(remotePath)}', name, size));

  /// Loads a file of the PC only to look at it.
  Transfer preview(String remotePath, String name, {int size = -1}) => _add(_fromPc('/api/v1/files/download?path=${Uri.encodeQueryComponent(remotePath)}', name, size, preview: true));

  /// A file the PC sends. It offers it again until it was fetched, so a known one is ignored.
  Transfer? receive(String pushId, String name, {int size = -1}) {
    final path = '/api/v1/push/file?id=${Uri.encodeQueryComponent(pushId)}';
    if (_items.any((t) => t._job['path'] == path)) return null;
    return _add(_fromPc(path, name, size));
  }

  Transfer _fromPc(String path, String name, int size, {bool preview = false}) =>
      Transfer._(_newId(), name, toPc: false, total: size, job: {'path': path, 'preview': preview});

  Transfer _add(Transfer t) {
    _items.add(t);
    _changed();
    _next(t.toPc);
    return t;
  }

  void retry(Transfer t) {
    if (t.state != TransferState.failed) return;
    t
      ..state = TransferState.waiting
      ..error = ''
      ..needsVault = false;
    _changed();
    _next(t.toPc);
  }

  /// Stops it if it is running, and removes it from the list.
  Future<void> cancel(Transfer t) async {
    final running = t.state == TransferState.running;
    _remove(t);
    if (running) {
      try {
        await channel.invokeMethod<bool>('cancel', {'id': t.id});
      } on PlatformException {
        // It is not running any more.
      } on MissingPluginException {
        // Only in tests.
      }
    }
  }

  void _remove(Transfer t) {
    _items.remove(t);
    if (!t._finished.isCompleted) t._finished.complete(null);
    _tellSent();
    _changed();
  }

  void _tellSent() {
    if (_uploads.isEmpty || _items.any((t) => t.toPc && t.active)) return;
    onSent?.call(_uploads.length);
    _uploads.clear();
  }

  Future<void> _next(bool toPc) async {
    if (_disposed || _items.any((t) => t.toPc == toPc && t.state == TransferState.running)) return;
    final t = _items.where((t) => t.toPc == toPc && t.state == TransferState.waiting).firstOrNull;
    if (t == null) return;
    t.state = TransferState.running;
    _changed();
    try {
      final res = await channel.invokeMethod<dynamic>(toPc ? 'upload' : 'download', {
        ...t._job,
        'id': t.id,
        'name': t.name,
        'stream': pcTakesStreams,
        'base_url': _api.baseUrl,
        'token': _api.token,
        'pin': _api.session.certPin,
        'shell_token': _api.shellToken,
        'language': L10n.language,
      });
      if (_items.contains(t)) _arrived(t, res);
    } on PlatformException catch (e) {
      if (_items.contains(t)) _failed(t, e);
    } on MissingPluginException {
      if (_items.contains(t)) _failed(t, PlatformException(code: 'FAILED'));
    }
    if (!_disposed) unawaited(_next(toPc));
  }

  void _arrived(Transfer t, Object? res) {
    t.state = TransferState.done;
    _items.remove(t);
    if (t.toPc) _uploads.add(t);
    _tellSent();
    t._finished.complete(res is Map ? SavedFile(t.name, (res['uri'] ?? '').toString(), (res['path'] ?? '').toString()) : null);
    _changed();
  }

  void _failed(Transfer t, PlatformException e) {
    t
      ..state = TransferState.failed
      ..needsVault = e.code == 'VAULT'
      ..error = switch (e.code) {
        'VAULT' => tr('The PC is locked'),
        'OFFLINE' => tr("The PC isn't responding"),
        'TOO_LARGE' => tr('HyprLink on the PC is too old for files over 32 MB'),
        'STORAGE' => t.toPc ? tr("Can't read this file any more") : tr("Couldn't save the file on this phone"),
        _ => (e.message ?? '').isEmpty ? tr('Something went wrong') : e.message!,
      };
    _tellSent();
    if (t.needsVault) onLocked?.call();
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    for (final t in _items) {
      if (!t._finished.isCompleted) t._finished.complete(null);
    }
    super.dispose();
  }
}
