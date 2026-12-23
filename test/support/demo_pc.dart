import 'dart:typed_data';

import 'package:hyprlink/models/hypr_models.dart';

import 'fake_api.dart';

/// A PC with invented content for the store pictures: no real names, files or addresses.
class DemoPc extends FakeApi {
  final Uint8List screen;
  final Uint8List cover;

  /// While true, every request fails like it does with the PC switched off.
  bool away = false;

  DemoPc({required this.screen, required this.cover}) {
    session = session.copyWith(
      hostname: 'arch-pc',
      certPin: [for (var i = 1; i <= 32; i++) (i * 7 % 256).toRadixString(16).padLeft(2, '0').toUpperCase()].join(':'),
    );
    responses.addAll({
      '/api/v1/status': {...status, '_status': 200},
      '/api/v1/live': live,
      '/api/v1/macros': {'ok': true, 'macros': const []},
      '/api/v1/display': {'ok': true, 'brightness': 27},
      '/api/v1/clipboard': {
        'ok': true,
        'text': clips.first['text'],
        'item': clips.first,
        'history': clips,
      },
      '/api/v1/files': {
        'ok': true,
        'dir': '/home/robin',
        'parent': '/home',
        'directories': [
          for (final d in const ['Documents', 'Downloads', 'Pictures', 'Projects']) {'name': d, 'path': '/home/robin/$d'},
        ],
        'files': [
          {'name': 'packing-list.md', 'path': '/home/robin/packing-list.md', 'size': 1830},
          {'name': 'timetable.pdf', 'path': '/home/robin/timetable.pdf', 'size': 284000},
        ],
      },
      '/api/v1/system': {
        'ok': true,
        ...system,
        'windows': [
          for (final (ws, title, cls) in const [
            (1, 'Hyprland Wiki', 'firefox'),
            (2, 'notes.md', 'code'),
            (4, 'robin@arch-pc: ~', 'kitty'),
            (4, 'Pictures', 'org.gnome.Nautilus'),
          ])
            {'address': '0x$ws${title.length}', 'title': title, 'class': cls, 'workspace': ws},
        ],
        'processes': [
          for (final (pid, name, cpu, mb) in const [(812, 'firefox', 6.2, 940), (1290, 'code', 3.1, 610), (77, 'Hyprland', 1.8, 210), (940, 'quickshell', 0.9, 180)])
            {'pid': pid, 'name': name, 'cpu': cpu, 'rss_mb': mb},
        ],
      },
      '/api/v1/memory': {
        'ok': true,
        'memories': [
          {'title': 'Editor', 'filename': 'editor.md', 'content': 'I use Helix, not Vim.'},
          {'title': 'Backups', 'filename': 'backups.md', 'content': 'Every Sunday to the drive called tank.'},
        ],
      },
    });
  }

  static const system = {
    'hostname': 'arch-pc',
    'memory': '7790 / 15770 MB (49%)',
    'disk_root': '73G / 436G (17%)',
    'uptime': '3h 12m',
    'kernel': '6.18.2-arch1-1',
  };

  static const clips = [
    {'id': 'a', 'kind': 'text', 'text': 'rsync -avz ./build/ deploy@staging:/srv/www/'},
    {'id': 'b', 'kind': 'text', 'text': 'Garden Street 14, 3rd floor'},
    {'id': 'c', 'kind': 'text', 'text': 'wiki.hypr.land/Configuring/Binds', 'pinned': true},
    {'id': 'd', 'kind': 'text', 'text': 'Milk, eggs, basil'},
  ];

  static const media = {
    'title': 'Night Train North',
    'artist': 'Paper Harbour',
    'album': 'Low Tide',
    'player': 'Rhythmbox',
    'playing': false,
    'volume': 30,
    'muted': false,
    'art_url': 'cover',
    'position_sec': 74,
    'length_sec': 221,
  };

  static Map<String, dynamic> get status => {
        'ok': true,
        'capabilities': {
          'ai': true,
          'strict_vault': false,
          'has_theme_toggle': true,
          'modules': {
            for (final m in const ['trackpad', 'keyboard', 'macropad', 'workspaces', 'media', 'clipboard', 'files', 'terminal', 'quick_actions', 'screen', 'windows', 'scrcpy', 'notifications', 'ai']) m: true,
          },
          'effective_vault_modules': const <String, bool>{},
        },
        'config': const {'provider': 'gemini_api', 'model': 'gemini-2.5-flash', 'screen_context': true, 'attach_screenshot': true, 'system_actions': true, 'memory_writes': false},
        'models': const {
          'gemini_api': [
            {'id': 'gemini-2.5-flash', 'label': 'Gemini 2.5 Flash'},
            {'id': 'gemini-2.5-pro', 'label': 'Gemini 2.5 Pro'},
          ],
        },
        'session': const {'id': 's1', 'title': 'Disk is full'},
        'sessions': const [
          {'id': 's1', 'title': 'Disk is full', 'preview': 'Your package cache takes 18 GB.', 'updated': 3},
          {'id': 's2', 'title': 'Rename holiday pictures', 'preview': 'All 214 pictures now start with the date.', 'updated': 2},
          {'id': 's3', 'title': 'Wi-Fi after sleep', 'preview': 'The driver needs a moment, the network is back after 4 s.', 'updated': 1},
        ],
        'history': const [
          {'role': 'user', 'text': 'What is eating my disk?'},
          {
            'role': 'assistant',
            'text': 'Your package cache takes 18 GB. I can delete old versions and keep the last two of each package.',
            'actions': [
              {'command': 'du -sh /var/cache/pacman/pkg', 'output': '18G\t/var/cache/pacman/pkg'},
            ],
          },
        ],
        'media': media,
      };

  static const live = {
    'ok': true,
    '_status': 200,
    'media': media,
    'active_window': {'class': 'kitty', 'title': 'robin@arch-pc: ~', 'workspace': 4},
    'busy': true,
    'live': {
      'session_id': 's1',
      'pending_confirmation': {'id': 'c1', 'command': 'paccache -rk2', 'sha256': 'ab', 'description': '', 'expires_at': 9999999999},
    },
  };

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, Map<String, String>? query, Map<String, String>? extraHeaders, Duration timeout = const Duration(seconds: 15)}) {
    if (away) throw const FormatException('switched off');
    return super.request(method, path, body: body, query: query, extraHeaders: extraHeaders, timeout: timeout);
  }

  @override
  Future<Uint8List?> getBytes(String path, {Map<String, String>? query, Duration timeout = const Duration(seconds: 60)}) async =>
      path.contains('art') ? cover : screen;

  @override
  Stream<Uint8List> screenStream({String? output, int quality = 55, double scale = 0.75, int fps = 15}) async* {
    yield screen;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    yield screen;
  }

  @override
  Future<Map<String, dynamic>> submitQrPairing({
    required QrPairingPayload qr,
    required String deviceName,
    required String devicePublicKey,
    required String vaultPublicKey,
    String deviceKeyHw = 'unknown',
    String vaultKeyHw = 'unknown',
  }) async =>
      {'ok': true, 'request_id': 'r1', 'poll_secret': 's', 'code': '482913'};

  @override
  Future<Map<String, dynamic>> pollQrPairing(String requestId, String pollSecret) async => {'status': 'pending'};
}
