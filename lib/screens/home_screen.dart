import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/biometric_vault.dart';
import '../services/desktop_media.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import '../widgets/markdown_message_view.dart';

class HomeScreen extends StatefulWidget {
  final HyprApiClient apiClient;
  final VoidCallback onLogout;

  const HomeScreen({
    super.key,
    required this.apiClient,
    required this.onLogout,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const MethodChannel _fileChannel =
      MethodChannel('dev.matjeschk.hyprlink/files');

  int _tabIndex = 0;

  HyprAiState _aiState = const HyprAiState();
  bool _loadingStatus = true;
  bool _sendingPrompt = false;
  final bool _kdeNotifyOnReply = false;
  String _liveStatusText = '';
  String _liveThinkingText = '';
  List<AgentStepEntry> _liveSteps = const [];

  final TextEditingController _promptController = TextEditingController();
  final ScrollController _chatScrollController = ScrollController();

  // Tab 0: Trackpad & Keyboard state
  double _mouseSensitivity = 1.8;
  bool _sendingMouse = false;
  bool _touchingTrackpad = false;
  double _accumDx = 0.0;
  double _accumDy = 0.0;
  double _accumScrollY = 0.0;
  final TextEditingController _kbTextController = TextEditingController();
  bool _kbSendEnter = true;

  // Tab 1: Files & Clipboard state
  String _currentRemoteDir = '';
  String _parentRemoteDir = '';
  List<Map<String, dynamic>> _remoteDirs = const [];
  List<Map<String, dynamic>> _remoteFiles = const [];
  bool _loadingFiles = false;
  bool _uploadingFile = false;
  String _desktopClipboardPreview = '';
  List<Map<String, dynamic>> _clipboardHistory = const [];

  // Tab 2: 2FA Shell Vault & Persistent Prompt Shell state
  bool _shellUnlocked = false;
  String _shellCwd = '~';
  String _shellShortCwd = '~';
  String _shellGitBranch = '';
  List<Map<String, dynamic>> _shellEntries = const [];
  final List<String> _cmdHistory = [];
  int _cmdHistoryIndex = -1;
  final ScrollController _shellScrollController = ScrollController();
  final TextEditingController _shellPamPasswordController =
      TextEditingController();
  final TextEditingController _shellSshKeyController = TextEditingController();
  final TextEditingController _cmdController = TextEditingController();
  bool _runningCmd = false;
  bool _unlockingShell = false;
  bool _bioAvailable = false;
  bool _bioEnrolled = false;
  bool _mediaNotifyEnabled = true;
  Uint8List? _screenshotBytes;
  bool _loadingScreenshot = false;
  bool _autoStreamScreenshot = false;
  Offset? _lastScreenshotTapNorm;
  bool _syncingModels = false;

  // System, Media & Calendar state
  Map<String, dynamic> _systemInfo = {};
  bool _loadingSystem = false;
  Map<String, dynamic> _mediaState = {
    'volume': 0,
    'muted': false,
    'playing': false,
    'status': 'Stopped',
    'player': '',
    'title': '',
    'artist': '',
  };
  double? _draggingVolume;

  Timer? _pollTimer;
  int _lastHistoryLen = 0;

  @override
  void initState() {
    super.initState();
    _restoreSavedSshKey();
    _refreshBiometricVaultStatus();
    _startMediaNotification();
    _initAndroidShareSheet();
    _refreshAll();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollLiveAndHistory(),
    );
  }

  Future<void> _initAndroidShareSheet() async {
    _fileChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedIntent' && call.arguments is Map) {
        _handleIncomingSharePayload(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    try {
      final initial = await _fileChannel.invokeMethod<dynamic>('consumeSharedIntent');
      if (initial is Map && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _handleIncomingSharePayload(Map<dynamic, dynamic>.from(initial));
          }
        });
      }
    } catch (_) {}
  }

  void _handleIncomingSharePayload(Map<dynamic, dynamic> payload) {
    final text = (payload['text'] ?? '').toString().trim();
    final subject = (payload['subject'] ?? '').toString().trim();
    final filename = payload['filename']?.toString();
    final rawBytes = payload['bytes'];
    Uint8List? bytes;
    if (rawBytes is Uint8List) {
      bytes = rawBytes;
    } else if (rawBytes is List) {
      bytes = Uint8List.fromList(rawBytes.cast<int>());
    }
    if (text.isEmpty && bytes == null) return;

    final hasUrl = RegExp(r'https?://\S+').hasMatch(text);
    bool openOnDesktop = hasUrl;
    bool sending = false;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: HyprTheme.bgSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.share_rounded,
                        color: HyprTheme.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Share to HyprLink PC (${widget.apiClient.hostname})',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (subject.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        subject,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: HyprTheme.textPrimary,
                        ),
                      ),
                    ),
                  if (text.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: HyprTheme.bgElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HyprTheme.borderSubtle),
                      ),
                      child: Text(
                        text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          color: HyprTheme.textSecondary,
                        ),
                      ),
                    ),
                  if (bytes != null) ...[
                    if (text.isNotEmpty) const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: HyprTheme.bgElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HyprTheme.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.insert_drive_file_rounded,
                            color: HyprTheme.accent,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${filename ?? "shared_file"} (${_formatBytes(bytes.length)})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: HyprTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      hasUrl
                          ? 'Open URL directly in Desktop Browser'
                          : 'Open file on Desktop after saving',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                    value: openOnDesktop,
                    activeThumbColor: HyprTheme.accent,
                    onChanged: (v) => setModalState(() => openOnDesktop = v),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: sending
                        ? null
                        : () async {
                            setModalState(() => sending = true);
                            try {
                              final res = await widget.apiClient.shareToDesktop(
                                text: text,
                                subject: subject,
                                filename: filename,
                                bytes: bytes,
                                openOnDesktop: openOnDesktop,
                              );
                              if (!mounted) return;
                              Navigator.of(ctx).pop();
                              if (res['ok'] == true) {
                                if (text.isNotEmpty) {
                                  setState(() {
                                    _desktopClipboardPreview = text;
                                  });
                                }
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      openOnDesktop && res['opened'] != null
                                          ? 'Shared & opened on desktop: ${res['opened']}'
                                          : 'Shared to Arch desktop!',
                                    ),
                                  ),
                                );
                              } else {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Share failed: ${res['error'] ?? 'Unknown error'}',
                                    ),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (!mounted) return;
                              setModalState(() => sending = false);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Share error: $e')),
                              );
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: HyprTheme.accent,
                      foregroundColor: HyprTheme.bgBase,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: sending
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: HyprTheme.bgBase,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 17),
                    label: Text(
                      sending
                          ? 'Sending to PC...'
                          : (openOnDesktop
                              ? 'Send & Open on PC'
                              : 'Send to PC'),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _restoreSavedSshKey() async {
    var key = widget.apiClient.savedSshKey.trim();
    if (key.isEmpty) {
      key = await HyprSessionStore.loadSshKey();
    }
    if (!mounted || key.isEmpty) return;
    widget.apiClient.savedSshKey = key;
    if (_shellSshKeyController.text.trim().isEmpty) {
      setState(() {
        _shellSshKeyController.text = key;
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _promptController.dispose();
    _chatScrollController.dispose();
    _kbTextController.dispose();
    _shellPamPasswordController.dispose();
    _shellSshKeyController.dispose();
    _cmdController.dispose();
    _shellScrollController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await _loadAiStatus(scrollToBottom: false);
    await _loadShellSessionState();
    _loadMediaState();
    _loadClipboardHistory();
    if (_tabIndex == 1 && _shellUnlocked) {
      await _loadRemoteFiles(_currentRemoteDir.isEmpty ? null : _currentRemoteDir);
    } else if (_tabIndex == 2) {
      await _loadSystemAndCalendar();
      if (_screenshotBytes == null) {
        _captureScreenshot();
      }
    }
  }

  Future<void> _loadAiStatus({bool scrollToBottom = false}) async {
    try {
      final st = await widget.apiClient.fetchStatus();
      if (!mounted) return;
      final prevLen = _lastHistoryLen;
      setState(() {
        _aiState = st;
        _loadingStatus = false;
        _lastHistoryLen = st.history.length;
        if (!st.busy && !_sendingPrompt) {
          _liveStatusText = st.liveStatus;
          if (_liveStatusText.isEmpty) {
            _liveThinkingText = '';
            _liveSteps = const [];
          }
        }
      });
      if (scrollToBottom || st.history.length > prevLen) {
        _scrollToBottom();
      }
    } on HttpException catch (e) {
      if (e.message == 'UNAUTHORIZED' && mounted) {
        widget.onLogout();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingStatus = false;
        });
      }
    }
  }

  Future<void> _pollLiveAndHistory() async {
    if (!mounted) return;
    try {
      int? phoneBat;
      bool? phoneChg;
      String? phoneMdl;
      try {
        final pstat = await _fileChannel.invokeMethod<dynamic>('getPhoneStatus');
        if (pstat is Map) {
          final b = pstat['battery'];
          if (b is int && b >= 0) phoneBat = b;
          if (pstat['charging'] is bool) phoneChg = pstat['charging'] as bool;
          if (pstat['model'] != null) phoneMdl = pstat['model'].toString();
        }
      } catch (_) {}

      final liveRes = await widget.apiClient.fetchLive(
        battery: phoneBat,
        charging: phoneChg,
        model: phoneMdl,
      );
      if (!mounted) return;
      if (liveRes['desktop_push'] is Map) {
        final push = Map<String, dynamic>.from(liveRes['desktop_push'] as Map);
        final pushedClip = (push['pending_clipboard'] ?? '').toString();
        if (pushedClip.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: pushedClip));
          if (mounted) {
            setState(() {
              _desktopClipboardPreview = pushedClip;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Clipboard vom Desktop empfangen (${pushedClip.length} Zeichen)',
                ),
              ),
            );
          }
        }
        if (push['pending_ping'] != null) {
          HapticFeedback.heavyImpact();
          try {
            await _fileChannel.invokeMethod<dynamic>('ringFindMyPhone');
          } catch (_) {}
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('󰄜 Find My Phone — Ping von deinem Arch Desktop!'),
                duration: Duration(seconds: 4),
              ),
            );
          }
        }
        if (push['pending_file'] is Map) {
          final fobj = Map<String, dynamic>.from(push['pending_file'] as Map);
          final fname = (fobj['name'] ?? '').toString();
          final fpath = (fobj['path'] ?? '').toString();
          if (fname.isNotEmpty && fpath.isNotEmpty) {
            _saveRemoteFileToDevice(fpath, fname);
          }
        }
      }
      if (liveRes['media'] is Map) {
        setState(() {
          _mediaState = Map<String, dynamic>.from(liveRes['media'] as Map);
        });
      }
      if (_autoStreamScreenshot && _tabIndex == 2 && !_loadingScreenshot) {
        _captureScreenshot();
      }
      final busy = liveRes['busy'] == true;
      final liveObj = liveRes['live'];
      String nextStatus = '';
      String nextThinking = '';
      List<AgentStepEntry> nextSteps = const [];
      if (liveObj is Map) {
        nextStatus = (liveObj['status'] ?? '').toString();
        nextThinking =
            (liveObj['thinking'] ?? liveObj['reply'] ?? '').toString();
        if (liveObj['steps'] is List) {
          nextSteps = (liveObj['steps'] as List)
              .whereType<Map>()
              .map((e) => AgentStepEntry.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      }

      final wasBusy = _aiState.busy || _sendingPrompt;
      if (busy || nextStatus.isNotEmpty) {
        setState(() {
          _liveStatusText = nextStatus.isNotEmpty
              ? nextStatus
              : 'Processing request on desktop...';
          _liveThinkingText = nextThinking;
          if (nextSteps.isNotEmpty) {
            _liveSteps = nextSteps;
          }
        });
      }

      if (busy || wasBusy) {
        await _loadAiStatus(scrollToBottom: true);
      }
      if (!busy && wasBusy && mounted) {
        setState(() {
          _sendingPrompt = false;
          _liveStatusText = '';
          _liveThinkingText = '';
          _liveSteps = const [];
        });
      }
    } catch (_) {}
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent + 140,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  // ===========================================================================
  // TRACKPAD & KEYBOARD METHODS
  // ===========================================================================
  void _onTrackpadPointerMove(PointerMoveEvent event) {
    _accumDx += event.delta.dx * _mouseSensitivity * 1.9;
    _accumDy += event.delta.dy * _mouseSensitivity * 1.9;
    _flushMouseQueue();
  }

  void _onScrollStripPointerMove(PointerMoveEvent event) {
    _accumScrollY += -event.delta.dy * 0.45;
    _flushMouseQueue();
  }

  Future<void> _flushMouseQueue() async {
    if (_sendingMouse) return;
    _sendingMouse = true;
    try {
      while (_accumDx.abs() >= 0.8 ||
          _accumDy.abs() >= 0.8 ||
          _accumScrollY.abs() >= 0.8) {
        final sendDx = _accumDx;
        final sendDy = _accumDy;
        final sendSy = _accumScrollY;
        _accumDx = 0.0;
        _accumDy = 0.0;
        _accumScrollY = 0.0;

        if (sendDx.abs() >= 0.5 || sendDy.abs() >= 0.5) {
          await widget.apiClient.sendMouse(
            action: 'move',
            dx: sendDx,
            dy: sendDy,
          );
        }
        if (sendSy.abs() >= 0.5) {
          await widget.apiClient.sendMouse(
            action: 'scroll',
            scrollY: sendSy,
          );
        }
      }
    } catch (_) {
    } finally {
      _sendingMouse = false;
    }
  }

  Future<void> _sendMouseClick(String action, {String button = 'left'}) async {
    HapticFeedback.lightImpact();
    try {
      await widget.apiClient.sendMouse(action: action, button: button);
    } catch (_) {}
  }

  Future<void> _sendKeyCombo({
    String? key,
    List<String> mods = const [],
    String? text,
    bool enter = false,
  }) async {
    HapticFeedback.selectionClick();
    try {
      await widget.apiClient.sendKeyboard(
        key: key,
        mods: mods,
        text: text,
        enter: enter,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Input error: $e')),
      );
    }
  }

  // ===========================================================================
  // FILES & CLIPBOARD METHODS
  // ===========================================================================
  Future<void> _loadRemoteFiles([String? dir]) async {
    if (_loadingFiles) return;
    setState(() {
      _loadingFiles = true;
    });
    try {
      final res = await widget.apiClient.listFiles(dir: dir);
      if (!mounted) return;
      if (res['requires_2fa'] == true || res['shell_locked'] == true) {
        setState(() {
          _loadingFiles = false;
          _shellUnlocked = false;
        });
        return;
      }
      final dirs = <Map<String, dynamic>>[];
      final files = <Map<String, dynamic>>[];
      if (res['directories'] is List) {
        for (final d in res['directories'] as List) {
          if (d is Map) dirs.add(Map<String, dynamic>.from(d));
        }
      }
      if (res['files'] is List) {
        for (final f in res['files'] as List) {
          if (f is Map) files.add(Map<String, dynamic>.from(f));
        }
      }
      setState(() {
        _loadingFiles = false;
        _currentRemoteDir = (res['dir'] ?? '').toString();
        _parentRemoteDir = (res['parent'] ?? '').toString();
        _remoteDirs = dirs;
        _remoteFiles = files;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingFiles = false;
      });
    }
  }

  Future<void> _pickAndUploadPhoneFile({bool openOnDesktop = false}) async {
    if (_uploadingFile) return;
    try {
      final picked = await _fileChannel.invokeMethod<dynamic>('pickFile');
      if (picked == null || picked is! Map) return;
      final filename = (picked['filename'] ?? 'shared_file').toString();
      final rawBytes = picked['bytes'];
      if (rawBytes is! Uint8List) return;

      setState(() {
        _uploadingFile = true;
      });
      final res = await widget.apiClient.uploadFile(
        filename: filename,
        bytes: rawBytes,
        openAfterUpload: openOnDesktop,
      );
      if (!mounted) return;
      setState(() {
        _uploadingFile = false;
      });
      if (res['ok'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sent "$filename" to ~/Downloads/HyprLink'),
          ),
        );
        _loadRemoteFiles(_currentRemoteDir.isEmpty ? null : _currentRemoteDir);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: ${res['error']}')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploadingFile = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('File upload error: $e')),
      );
    }
  }

  Future<void> _downloadRemoteFileToPhone(Map<String, dynamic> fileItem) async {
    final remotePath = (fileItem['path'] ?? '').toString();
    final name = (fileItem['name'] ?? 'download').toString();
    if (remotePath.isEmpty) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Downloading "$name"...'),
        duration: const Duration(seconds: 1),
      ),
    );
    try {
      final bytes = await widget.apiClient.downloadFileBytes(remotePath);
      if (!mounted) return;
      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Download failed from desktop')),
        );
        return;
      }
      String? savedLocation;
      try {
        savedLocation = await _fileChannel.invokeMethod<String>(
          'saveToDownloads',
          {'filename': name, 'bytes': Uint8List.fromList(bytes)},
        );
      } catch (_) {
        savedLocation = await widget.apiClient.downloadFileToDevice(
          remotePath,
          name,
        );
      }
      savedLocation ??= await widget.apiClient.downloadFileToDevice(
        remotePath,
        name,
      );
      if (!mounted) return;
      if (savedLocation != null && savedLocation.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved to $savedLocation')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save file to phone storage')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save error: $e')),
      );
    }
  }

  Future<void> _saveRemoteFileToDevice(String remotePath, String name) {
    return _downloadRemoteFileToPhone({'path': remotePath, 'name': name});
  }

  Future<void> _loadClipboardHistory() async {
    try {
      final res = await widget.apiClient.fetchClipboardData();
      if (!mounted || res['ok'] != true) return;
      final rawHist = res['history'];
      setState(() {
        if ((res['text'] ?? '').toString().isNotEmpty) {
          _desktopClipboardPreview = res['text'].toString();
        }
        if (rawHist is List) {
          _clipboardHistory = rawHist
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      });
    } catch (_) {}
  }

  Future<void> _manageClipboardItem({
    required String action,
    String? id,
  }) async {
    try {
      final res = await widget.apiClient.manageClipboardEntry(
        action: action,
        id: id,
      );
      if (!mounted || res['ok'] != true) return;
      final rawHist = res['history'];
      if (rawHist is List) {
        setState(() {
          _clipboardHistory = rawHist
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _pullDesktopClipboard() async {
    try {
      final res = await widget.apiClient.fetchClipboardData();
      if (!mounted) return;
      final text = (res['text'] ?? '').toString();
      final rawHist = res['history'];
      setState(() {
        _desktopClipboardPreview = text;
        if (rawHist is List) {
          _clipboardHistory = rawHist
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      });
      if (text.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Desktop clipboard copied to phone (${text.length} chars)',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Desktop clipboard is currently empty'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Clipboard pull error: $e')),
      );
    }
  }

  Future<void> _pushPhoneClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Phone clipboard is empty')),
      );
      return;
    }
    final ok = await widget.apiClient.sendDesktopClipboard(text);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _desktopClipboardPreview = text;
      });
      _loadClipboardHistory();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Phone clipboard sent to Arch desktop'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  // ===========================================================================
  // 2FA SHELL VAULT & PERSISTENT PROMPT SHELL METHODS
  // ===========================================================================
  void _applyShellPromptPayload(Map<String, dynamic> data) {
    if (data['cwd'] != null && data['cwd'].toString().isNotEmpty) {
      _shellCwd = data['cwd'].toString();
    }
    if (data['short_cwd'] != null && data['short_cwd'].toString().isNotEmpty) {
      _shellShortCwd = data['short_cwd'].toString();
    } else if (_shellCwd.isNotEmpty) {
      _shellShortCwd = _shellCwd;
    }
    if (data['git_branch'] != null) {
      _shellGitBranch = data['git_branch'].toString();
    }
    if (data['history'] is List) {
      final parsed = <Map<String, dynamic>>[];
      for (final item in data['history'] as List) {
        if (item is Map) {
          parsed.add(Map<String, dynamic>.from(item));
        }
      }
      _shellEntries = parsed;
    }
  }

  void _scrollShellToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_shellScrollController.hasClients) {
        _shellScrollController.animateTo(
          _shellScrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _loadShellSessionState() async {
    if (widget.apiClient.shellToken.isEmpty) {
      setState(() {
        _shellUnlocked = false;
      });
      return;
    }
    try {
      final res = await widget.apiClient.fetchShellSessionState();
      if (!mounted) return;
      final unlocked = res['unlocked'] == true;
      setState(() {
        _shellUnlocked = unlocked;
        if (unlocked) {
          _applyShellPromptPayload(res);
        }
      });
      if (unlocked) {
        _scrollShellToBottom();
      }
    } catch (_) {}
  }

  Future<void> _pickSshKeyFile() async {
    try {
      final picked = await _fileChannel.invokeMethod<dynamic>('pickFile');
      if (picked == null || picked is! Map) return;
      final rawBytes = picked['bytes'];
      if (rawBytes is! Uint8List) return;
      final keyText = String.fromCharCodes(rawBytes).trim();
      if (!mounted || keyText.isEmpty) return;
      await widget.apiClient.persistSshKey(keyText);
      if (!mounted) return;
      setState(() {
        _shellSshKeyController.text = keyText;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('SSH key loaded & saved to phone storage'),
          duration: Duration(seconds: 1),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not read SSH key file: $e')),
      );
    }
  }

  Future<void> _unlockShellVault() async {
    if (_unlockingShell) return;
    final pw = _shellPamPasswordController.text;
    final sshKey = _shellSshKeyController.text.trim();
    if (pw.isEmpty || sshKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Both Linux PAM password and SSH key are required.'),
        ),
      );
      return;
    }
    setState(() {
      _unlockingShell = true;
    });
    try {
      await widget.apiClient.persistSshKey(sshKey);
      final res = await widget.apiClient.unlockShellVault(
        linuxPassword: pw,
        sshKey: sshKey,
      );
      if (!mounted) return;
      setState(() {
        _unlockingShell = false;
      });
      if (res['ok'] == true) {
        _shellPamPasswordController.clear();
        setState(() {
          _shellUnlocked = true;
          _applyShellPromptPayload(res);
        });
        _scrollShellToBottom();
        _loadRemoteFiles(_currentRemoteDir.isEmpty ? null : _currentRemoteDir);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vault entsperrt')),
        );
        if (_bioAvailable && !_bioEnrolled) {
          _offerBiometricEnrollment();
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((res['error'] ?? 'Unlock failed').toString()),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _unlockingShell = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Vault error: $e')),
      );
    }
  }

  Future<void> _startMediaNotification() async {
    final enabled = await DesktopMediaNotification.isEnabled();
    if (mounted) setState(() => _mediaNotifyEnabled = enabled);
    await DesktopMediaNotification.start(
      baseUrl: widget.apiClient.baseUrl,
      token: widget.apiClient.token,
      host: widget.apiClient.hostname,
    );
  }

  Future<void> _toggleMediaNotification(bool enabled) async {
    setState(() => _mediaNotifyEnabled = enabled);
    await DesktopMediaNotification.setEnabled(enabled);
  }

  Future<void> _refreshBiometricVaultStatus() async {
    final st = await BiometricVault.status();
    if (!mounted) return;
    setState(() {
      _bioAvailable = st.available;
      _bioEnrolled = st.enrolled;
    });
  }

  void _onVaultUnlocked(Map<String, dynamic> res) {
    setState(() {
      _shellUnlocked = true;
      _applyShellPromptPayload(res);
    });
    _scrollShellToBottom();
    _loadRemoteFiles(_currentRemoteDir.isEmpty ? null : _currentRemoteDir);
  }

  Future<void> _unlockWithBiometrics() async {
    if (_unlockingShell) return;
    setState(() => _unlockingShell = true);
    try {
      final cred = await BiometricVault.unlock();
      if (cred == null) {
        if (mounted) setState(() => _unlockingShell = false);
        return;
      }
      final res = await widget.apiClient.unlockShellVaultWithDevice(
        deviceId: cred.deviceId,
        deviceSecret: cred.secret,
      );
      if (!mounted) return;
      setState(() => _unlockingShell = false);
      if (res['ok'] == true) {
        _onVaultUnlocked(res);
      } else {
        if (res['device_unknown'] == true) {
          await BiometricVault.clear();
          await _refreshBiometricVaultStatus();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text((res['error'] ?? 'Entsperren fehlgeschlagen').toString())),
        );
      }
    } on BiometricVaultException catch (e) {
      if (!mounted) return;
      setState(() => _unlockingShell = false);
      if (e.invalidated) {
        await _refreshBiometricVaultStatus();
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _unlockingShell = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Vault-Fehler: $e')),
      );
    }
  }

  Future<void> _offerBiometricEnrollment() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HyprTheme.bgSurface,
        title: const Text('Schnell-Entsperrung'),
        content: const Text(
          'Vault künftig per Fingerabdruck entsperren? Auf dem Handy wird dafür '
          'ein eigener Geräteschlüssel im Android-Keystore abgelegt – '
          'Passwort und SSH-Key werden nicht gespeichert.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Nicht jetzt'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Aktivieren'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final res = await widget.apiClient.enrollVaultDevice();
      if (res['ok'] != true) {
        throw BiometricVaultException((res['error'] ?? 'Registrierung fehlgeschlagen').toString());
      }
      await BiometricVault.store(
        deviceId: res['device_id'].toString(),
        secret: res['device_secret'].toString(),
      );
      await _refreshBiometricVaultStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Schnell-Entsperrung aktiviert')),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e is BiometricVaultException ? e.message : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _disableBiometricUnlock() async {
    final cred = await BiometricVault.storedDeviceId();
    if (cred.isNotEmpty) {
      await widget.apiClient.revokeVaultDevice(cred);
    }
    await BiometricVault.clear();
    await _refreshBiometricVaultStatus();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Schnell-Entsperrung entfernt')),
    );
  }

  Widget _buildBiometricUnlockButton() {
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: _unlockingShell ? null : _unlockWithBiometrics,
            style: FilledButton.styleFrom(
              backgroundColor: HyprTheme.accent,
              foregroundColor: HyprTheme.bgBase,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            icon: const Icon(Icons.fingerprint_rounded, size: 20),
            label: const Text(
              'Mit Fingerabdruck entsperren',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Schnell-Entsperrung entfernen',
          onPressed: _disableBiometricUnlock,
          icon: Icon(Icons.link_off_rounded, size: 19, color: HyprTheme.textMuted),
        ),
      ],
    );
  }

  Future<void> _lockShellVault() async {
    await widget.apiClient.lockShellVault();
    if (!mounted) return;
    setState(() {
      _shellUnlocked = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Shell Vault locked')),
    );
  }

  void _recallShellHistory(int delta) {
    if (_cmdHistory.isEmpty) return;
    setState(() {
      if (_cmdHistoryIndex == -1) {
        _cmdHistoryIndex = _cmdHistory.length - 1;
      } else {
        _cmdHistoryIndex =
            (_cmdHistoryIndex + delta).clamp(0, _cmdHistory.length - 1);
      }
      _cmdController.text = _cmdHistory[_cmdHistoryIndex];
      _cmdController.selection = TextSelection.fromPosition(
        TextPosition(offset: _cmdController.text.length),
      );
    });
  }

  Future<void> _executeDesktopCommand(
    String cmd, {
    String? toastLabel,
    bool switchToShellTab = false,
  }) async {
    final trimmed = cmd.trim();
    if (trimmed.isEmpty) return;

    if (switchToShellTab && _tabIndex != 2) {
      setState(() {
        _tabIndex = 2;
      });
    }
    if (!_shellUnlocked && widget.apiClient.shellToken.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unlock the 2FA Shell Vault (PAM + SSH Key) in the Shell tab first.',
          ),
        ),
      );
      return;
    }

    if (_cmdHistory.isEmpty || _cmdHistory.last != trimmed) {
      _cmdHistory.add(trimmed);
    }
    _cmdHistoryIndex = -1;
    _cmdController.clear();

    setState(() {
      _runningCmd = true;
    });
    try {
      final res = await widget.apiClient.runCommand(trimmed, cwd: _shellCwd);
      if (!mounted) return;
      if (res['requires_2fa'] == true) {
        setState(() {
          _runningCmd = false;
          _shellUnlocked = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((res['error'] ?? '2FA required').toString()),
          ),
        );
        return;
      }

      setState(() {
        _runningCmd = false;
        _applyShellPromptPayload(res);
      });
      _scrollShellToBottom();

      if (toastLabel != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$toastLabel executed'),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _runningCmd = false;
        _shellEntries = [
          ..._shellEntries,
          {
            'user': widget.apiClient.username,
            'hostname': widget.apiClient.hostname,
            'short_cwd': _shellShortCwd,
            'git_branch': _shellGitBranch,
            'command': trimmed,
            'stdout': '',
            'stderr': 'Error: $e',
            'exit_code': 1,
          },
        ];
      });
      _scrollShellToBottom();
    }
  }

  Future<void> _runSafeAction(String action, [String? label]) async {
    HapticFeedback.lightImpact();
    try {
      final res = await widget.apiClient.runSafeDesktopAction(action);
      if (!mounted) return;
      if (res['ok'] == true && label != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(label),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _captureScreenshot() async {
    if (_loadingScreenshot) return;
    setState(() {
      _loadingScreenshot = true;
    });
    final bytes = await widget.apiClient.fetchScreenshotBytes();
    if (!mounted) return;
    setState(() {
      _loadingScreenshot = false;
      if (bytes != null) {
        _screenshotBytes = bytes;
      }
    });
  }

  Future<void> _loadSystemAndCalendar() async {
    if (_loadingSystem) return;
    setState(() {
      _loadingSystem = true;
    });
    try {
      final sys = await widget.apiClient.fetchSystemInfo();
      if (!mounted) return;
      setState(() {
        _systemInfo = sys;
        _loadingSystem = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingSystem = false;
        });
      }
    }
  }

  // ===========================================================================
  // ASSISTANT & AI MEMORY METHODS
  // ===========================================================================
  Future<void> _sendPrompt([String? presetText]) async {
    final text = (presetText ?? _promptController.text).trim();
    if (text.isEmpty || _sendingPrompt) return;

    if (presetText == null) {
      _promptController.clear();
    }

    final optimisticHistory = List<ChatMessageItem>.from(_aiState.history)
      ..add(
        ChatMessageItem(
          role: 'user',
          text: text,
          time: TimeOfDay.now().format(context),
        ),
      );

    setState(() {
      _sendingPrompt = true;
      _liveStatusText = 'Dispatching to desktop assistant...';
      _liveThinkingText = '';
      _liveSteps = [
        AgentStepEntry(
          type: 'status',
          title: 'Request dispatched from HyprLink mobile',
          time: TimeOfDay.now().format(context),
        ),
      ];
      _aiState = HyprAiState(
        provider: _aiState.provider,
        model: _aiState.model,
        baseUrl: _aiState.baseUrl,
        apiKey: _aiState.apiKey,
        apiKeys: _aiState.apiKeys,
        providerModels: _aiState.providerModels,
        screenContext: _aiState.screenContext,
        attachScreenshot: _aiState.attachScreenshot,
        systemActions: _aiState.systemActions,
        oauthConnected: _aiState.oauthConnected,
        oauthEmail: _aiState.oauthEmail,
        oauthPlan: _aiState.oauthPlan,
        busy: true,
        liveStatus: _liveStatusText,
        history: optimisticHistory,
        models: _aiState.models,
        user: _aiState.user,
        kdeDevices: _aiState.kdeDevices,
        sessionId: _aiState.sessionId,
        sessionTitle: _aiState.sessionTitle,
        sessions: _aiState.sessions,
      );
    });
    _scrollToBottom();

    try {
      await widget.apiClient.sendChatAsync(
        prompt: text,
        sessionId: _aiState.sessionId,
        kdeNotify: _kdeNotifyOnReply,
      );
      await _pollLiveAndHistory();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sendingPrompt = false;
        _liveStatusText = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send prompt: $e')),
      );
    }
  }

  Future<void> _toggleQuickConfig(String key, bool nextVal) async {
    try {
      final st = await widget.apiClient.updateConfig({key: nextVal});
      if (!mounted) return;
      setState(() {
        _aiState = st;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update setting: $e')),
      );
    }
  }

  Future<void> _selectProviderAndModel({
    required String provider,
    required String model,
  }) async {
    final nextProvModels = Map<String, String>.from(_aiState.providerModels);
    nextProvModels[provider] = model;
    try {
      final st = await widget.apiClient.updateConfig({
        'provider': provider,
        'model': model,
        'provider_models': nextProvModels,
      });
      if (!mounted) return;
      setState(() {
        _aiState = st;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to switch model: $e')),
      );
    }
  }

  void _showMemorySheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: HyprTheme.bgSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        List<Map<String, dynamic>> memories = [];
        bool loading = true;
        bool initialized = false;
        final titleCtrl = TextEditingController();
        final contentCtrl = TextEditingController();

        Future<void> load(StateSetter setModalState) async {
          setModalState(() => loading = true);
          final res = await widget.apiClient.fetchMemories();
          final parsed = <Map<String, dynamic>>[];
          final rawList = res['files'] ?? res['memories'];
          if (rawList is List) {
            for (final item in rawList) {
              if (item is Map) {
                parsed.add(Map<String, dynamic>.from(item));
              }
            }
          }
          setModalState(() {
            memories = parsed;
            loading = false;
          });
        }

        return StatefulBuilder(
          builder: (ctx, setModalState) {
            if (!initialized) {
              initialized = true;
              load(setModalState);
            }
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              maxChildSize: 0.92,
              minChildSize: 0.45,
              builder: (_, scrollCtrl) {
                return Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 16,
                    bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.menu_book_rounded,
                            color: HyprTheme.accent,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Agent Memory (~/ai-memory/*.md)',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: HyprTheme.textPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => load(setModalState),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            color: HyprTheme.textSecondary,
                          ),
                        ],
                      ),
                      Text(
                        'Markdown notes stored in ~/ai-memory are automatically loaded into the assistant context.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: HyprTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Add memory quick form
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: HyprTheme.bgElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: HyprTheme.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: titleCtrl,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: HyprTheme.textPrimary,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'File / Topic Name (e.g. preferences.md)',
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: contentCtrl,
                              maxLines: 2,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: HyprTheme.textPrimary,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Markdown Memory Content',
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: () async {
                                final name = titleCtrl.text.trim();
                                final body = contentCtrl.text.trim();
                                if (name.isEmpty || body.isEmpty) return;
                                await widget.apiClient.saveMemory(
                                  title: name,
                                  content: body,
                                );
                                titleCtrl.clear();
                                contentCtrl.clear();
                                await load(setModalState);
                              },
                              icon: const Icon(Icons.save_outlined, size: 16),
                              label: const Text('Save Markdown Memory'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: loading
                            ? Center(
                                child: CircularProgressIndicator(
                                  color: HyprTheme.accent,
                                ),
                              )
                            : (memories.isEmpty
                                ? Center(
                                    child: Text(
                                      'No memory files in ~/ai-memory yet.',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: HyprTheme.textMuted,
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    controller: scrollCtrl,
                                    itemCount: memories.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 8),
                                    itemBuilder: (_, idx) {
                                      final m = memories[idx];
                                      final fname =
                                          (m['filename'] ?? '').toString();
                                      final content =
                                          (m['content'] ?? '').toString();
                                      return Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: HyprTheme.bgElevated,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: HyprTheme.borderSubtle,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.description_outlined,
                                                  size: 16,
                                                  color: HyprTheme.accent,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    fname,
                                                    style: TextStyle(
                                                      fontFamily: 'monospace',
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          HyprTheme.textPrimary,
                                                    ),
                                                  ),
                                                ),
                                                IconButton(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  icon: Icon(
                                                    Icons.delete_outline,
                                                    size: 17,
                                                    color: HyprTheme.danger,
                                                  ),
                                                  onPressed: () async {
                                                    await widget.apiClient
                                                        .deleteMemory(fname);
                                                    await load(setModalState);
                                                  },
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              content,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: HyprTheme.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  )),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _runSessionAction(String action, {String? id}) async {
    try {
      final st = await widget.apiClient.sessionAction(action, id: id);
      if (!mounted) return;
      setState(() {
        _aiState = st;
        _lastHistoryLen = st.history.length;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Chat-Aktion fehlgeschlagen: $e')),
      );
    }
  }

  static String _formatAgo(double ts) {
    if (ts <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'jetzt';
    if (diff.inHours < 1) return '${diff.inMinutes} min';
    if (diff.inDays < 1) return '${diff.inHours} h';
    if (diff.inDays < 7) return '${diff.inDays} d';
    return '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year % 100}';
  }

  void _showSessionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: HyprTheme.bgSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        String query = '';
        List<ChatSessionInfo> results = const [];
        Timer? debounce;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final items = query.isEmpty ? _aiState.sessions : results;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.7,
              maxChildSize: 0.92,
              minChildSize: 0.4,
              builder: (_, scrollCtrl) {
                return Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 16,
                    bottom: MediaQuery.of(ctx).viewInsets.bottom + 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              style: TextStyle(
                                fontSize: 13.5,
                                color: HyprTheme.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Chats durchsuchen',
                                isDense: true,
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: HyprTheme.textMuted,
                                ),
                              ),
                              onChanged: (v) {
                                debounce?.cancel();
                                debounce = Timer(
                                  const Duration(milliseconds: 280),
                                  () async {
                                    final q = v.trim();
                                    final found = q.isEmpty
                                        ? const <ChatSessionInfo>[]
                                        : await widget.apiClient
                                            .searchSessions(q);
                                    setModalState(() {
                                      query = q;
                                      results = found;
                                    });
                                  },
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _runSessionAction('new');
                            },
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Neu'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: items.isEmpty
                            ? Center(
                                child: Text(
                                  query.isEmpty
                                      ? 'Noch keine gespeicherten Chats'
                                      : 'Keine Treffer',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: HyprTheme.textMuted,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollCtrl,
                                itemCount: items.length,
                                itemBuilder: (_, idx) {
                                  final sess = items[idx];
                                  final current = sess.id == _aiState.sessionId;
                                  final subtitle = sess.match.isNotEmpty
                                      ? sess.match
                                      : sess.preview;
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    selected: current,
                                    selectedTileColor: HyprTheme.bgElevated,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    title: Text(
                                      sess.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: current
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: HyprTheme.textPrimary,
                                      ),
                                    ),
                                    subtitle: subtitle.isEmpty
                                        ? null
                                        : Text(
                                            subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: HyprTheme.textMuted,
                                            ),
                                          ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _formatAgo(sess.updated),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: HyprTheme.textMuted,
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            size: 18,
                                            color: HyprTheme.textMuted,
                                          ),
                                          onPressed: () async {
                                            await _runSessionAction(
                                              'delete',
                                              id: sess.id,
                                            );
                                            setModalState(() {
                                              results = results
                                                  .where((e) => e.id != sess.id)
                                                  .toList();
                                            });
                                          },
                                        ),
                                      ],
                                    ),
                                    onTap: () {
                                      Navigator.of(ctx).pop();
                                      if (!current) {
                                        _runSessionAction('switch', id: sess.id);
                                      }
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showModelPickerSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: HyprTheme.bgSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        String activeProv = _aiState.provider;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final models = _aiState.modelsForProvider(activeProv);
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.62,
              maxChildSize: 0.88,
              minChildSize: 0.4,
              builder: (_, scrollCtrl) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.tune_rounded,
                            color: HyprTheme.accent,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Provider & Model Selection',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: HyprTheme.textPrimary,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _syncingModels
                                ? null
                                : () async {
                                    setState(() => _syncingModels = true);
                                    setModalState(() {});
                                    try {
                                      final st =
                                          await widget.apiClient.syncModels();
                                      if (mounted) {
                                        setState(() {
                                          _aiState = st;
                                          _syncingModels = false;
                                        });
                                        setModalState(() {});
                                      }
                                    } catch (_) {
                                      if (mounted) {
                                        setState(() => _syncingModels = false);
                                        setModalState(() {});
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.sync_rounded, size: 16),
                            label: Text(
                              _syncingModels ? 'Syncing...' : 'Sync API',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final p in HyprTheme.providers)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(p['label']!),
                                  selected: activeProv == p['id'],
                                  selectedColor: HyprTheme.accent,
                                  backgroundColor: HyprTheme.bgElevated,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: activeProv == p['id']
                                        ? HyprTheme.bgBase
                                        : HyprTheme.textPrimary,
                                  ),
                                  onSelected: (_) {
                                    setModalState(() {
                                      activeProv = p['id']!;
                                    });
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView.separated(
                          controller: scrollCtrl,
                          itemCount: models.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final m = models[idx];
                            final id = m['id'] ?? '';
                            final label = m['label'] ?? id;
                            final isCurrent = _aiState.provider == activeProv &&
                                _aiState.model == id;
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _selectProviderAndModel(
                                  provider: activeProv,
                                  model: id,
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? HyprTheme.accentSoft
                                      : HyprTheme.bgElevated,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isCurrent
                                        ? HyprTheme.accent
                                        : HyprTheme.borderSubtle,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isCurrent
                                          ? Icons.check_circle_rounded
                                          : Icons.memory_rounded,
                                      size: 18,
                                      color: isCurrent
                                          ? HyprTheme.accent
                                          : HyprTheme.textMuted,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            label,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: HyprTheme.textPrimary,
                                            ),
                                          ),
                                          Text(
                                            id,
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                              color: HyprTheme.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isBusy = _aiState.busy || _sendingPrompt;

    return Scaffold(
      backgroundColor: HyprTheme.bgBase,
      appBar: AppBar(
        backgroundColor: HyprTheme.bgSurface,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 14,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: HyprTheme.accentSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HyprTheme.accent),
              ),
              child: Icon(
                Icons.devices_rounded,
                color: HyprTheme.accent,
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'HyprLink',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: HyprTheme.textPrimary,
                    ),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isBusy ? HyprTheme.accent : HyprTheme.success,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '${widget.apiClient.hostname} · ${widget.apiClient.username}',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_tabIndex == 3) ...[
            IconButton(
              tooltip: 'Chats',
              onPressed: _showSessionsSheet,
              icon: Icon(
                Icons.history_rounded,
                color: HyprTheme.textSecondary,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: 'Neuer Chat',
              onPressed: () => _runSessionAction('new'),
              icon: Icon(
                Icons.add_comment_outlined,
                color: HyprTheme.textSecondary,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: 'Markdown Memory (~/ai-memory)',
              onPressed: _showMemorySheet,
              icon: Icon(
                Icons.menu_book_rounded,
                color: HyprTheme.accent,
                size: 20,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: _showModelPickerSheet,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 135),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: HyprTheme.borderFocus),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _aiState.model,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 15,
                        color: HyprTheme.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Clear Chat History',
              onPressed: () async {
                final st = await widget.apiClient.clearChat();
                if (!mounted) return;
                setState(() {
                  _aiState = st;
                });
              },
              icon: Icon(
                Icons.delete_sweep_outlined,
                color: HyprTheme.textSecondary,
                size: 20,
              ),
            ),
          ] else ...[
            IconButton(
              tooltip: 'Refresh',
              onPressed: _refreshAll,
              icon: Icon(
                Icons.refresh_rounded,
                color: HyprTheme.textSecondary,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: 'Disconnect',
              onPressed: () async {
                await DesktopMediaNotification.stop(forgetToken: true);
                await widget.apiClient.logout();
                if (!mounted) return;
                widget.onLogout();
              },
              icon: Icon(
                Icons.logout_rounded,
                color: HyprTheme.textSecondary,
                size: 19,
              ),
            ),
          ],
          const SizedBox(width: 4),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildInputTab(),
          _buildFilesTab(),
          _buildShellAndPcTab(),
          _buildAssistantTab(isBusy),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: HyprTheme.bgSurface,
          border: Border(
            top: BorderSide(color: HyprTheme.borderSubtle, width: 1),
          ),
        ),
        child: NavigationBar(
          height: 64,
          backgroundColor: HyprTheme.bgSurface,
          indicatorColor: HyprTheme.accentSoft,
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) {
            setState(() {
              _tabIndex = idx;
            });
            if (idx == 1) {
              _loadShellSessionState().then((_) {
                if (_shellUnlocked &&
                    _remoteFiles.isEmpty &&
                    _remoteDirs.isEmpty) {
                  _loadRemoteFiles();
                }
              });
            } else if (idx == 2) {
              _loadShellSessionState();
              _loadSystemAndCalendar();
              if (_screenshotBytes == null) {
                _captureScreenshot();
              }
            }
          },
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.touch_app_outlined),
              selectedIcon: Icon(
                Icons.touch_app_rounded,
                color: HyprTheme.accent,
              ),
              label: 'Input',
            ),
            NavigationDestination(
              icon: const Icon(Icons.folder_copy_outlined),
              selectedIcon: Icon(
                Icons.folder_copy_rounded,
                color: HyprTheme.accent,
              ),
              label: 'Files',
            ),
            NavigationDestination(
              icon: const Icon(Icons.terminal_outlined),
              selectedIcon: Icon(
                Icons.terminal_rounded,
                color: HyprTheme.accent,
              ),
              label: 'Shell & PC',
            ),
            NavigationDestination(
              icon: const Icon(Icons.forum_outlined),
              selectedIcon: Icon(
                Icons.forum_rounded,
                color: HyprTheme.accent,
              ),
              label: 'Assistant',
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 0: TRACKPAD & KEYBOARD CONTROL
  // ===========================================================================
  Widget _buildInputTab() {
    return ListView(
      physics: _touchingTrackpad
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      padding: const EdgeInsets.all(14),
      children: [
        // Trackpad Surface + Scroll Strip
        Container(
          height: 290,
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _touchingTrackpad
                  ? HyprTheme.accent
                  : HyprTheme.borderFocus,
              width: 1.2,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              // Main Multi-Touch Pad (Raw Listener + Tap/DoubleTap/LongPress)
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) {
                    if (!_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = true;
                      });
                    }
                  },
                  onPointerMove: _onTrackpadPointerMove,
                  onPointerUp: (_) {
                    if (_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = false;
                      });
                    }
                  },
                  onPointerCancel: (_) {
                    if (_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = false;
                      });
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _sendMouseClick('click', button: 'left'),
                    onDoubleTap: () =>
                        _sendMouseClick('double_click', button: 'left'),
                    onLongPress: () =>
                        _sendMouseClick('click', button: 'right'),
                    onSecondaryTap: () =>
                        _sendMouseClick('click', button: 'right'),
                    child: Stack(
                      children: [
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.mouse_outlined,
                                size: 34,
                                color: HyprTheme.accent.withValues(alpha: 0.45),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Hyprland Trackpad',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: HyprTheme.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Drag to move · Tap = Left · Long-press = Right · Double-tap = Open',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: HyprTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 12,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: HyprTheme.bgElevated,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Kernel /dev/uinput · ${_mouseSensitivity.toStringAsFixed(1)}x',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: HyprTheme.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Right-Edge Scroll Strip
              Container(
                width: 44,
                decoration: BoxDecoration(
                  color: HyprTheme.bgElevated,
                  border: Border(
                    left: BorderSide(color: HyprTheme.borderSubtle),
                  ),
                ),
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) {
                    if (!_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = true;
                      });
                    }
                  },
                  onPointerMove: _onScrollStripPointerMove,
                  onPointerUp: (_) {
                    if (_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = false;
                      });
                    }
                  },
                  onPointerCancel: (_) {
                    if (_touchingTrackpad) {
                      setState(() {
                        _touchingTrackpad = false;
                      });
                    }
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.keyboard_arrow_up_rounded,
                        size: 18,
                        color: HyprTheme.textMuted,
                      ),
                      const SizedBox(height: 6),
                      RotatedBox(
                        quarterTurns: 3,
                        child: Text(
                          'SCROLL',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: HyprTheme.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Hardware Mouse Buttons Row
        Row(
          children: [
            Expanded(
              flex: 4,
              child: FilledButton.tonal(
                onPressed: () => _sendMouseClick('click', button: 'left'),
                style: FilledButton.styleFrom(
                  backgroundColor: HyprTheme.bgSurface,
                  foregroundColor: HyprTheme.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: HyprTheme.borderSubtle),
                  ),
                ),
                child: const Text(
                  'Left Click',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.tonal(
                onPressed: () => _sendMouseClick('click', button: 'middle'),
                style: FilledButton.styleFrom(
                  backgroundColor: HyprTheme.bgSurface,
                  foregroundColor: HyprTheme.textSecondary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: HyprTheme.borderSubtle),
                  ),
                ),
                child: const Text(
                  'Mid',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: FilledButton.tonal(
                onPressed: () => _sendMouseClick('click', button: 'right'),
                style: FilledButton.styleFrom(
                  backgroundColor: HyprTheme.bgSurface,
                  foregroundColor: HyprTheme.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: HyprTheme.borderSubtle),
                  ),
                ),
                child: const Text(
                  'Right Click',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Sensitivity Slider
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(Icons.speed_rounded, size: 17, color: HyprTheme.accent),
              const SizedBox(width: 8),
              Text(
                'Pointer Speed',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: HyprTheme.textSecondary,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _mouseSensitivity,
                  min: 0.5,
                  max: 3.5,
                  divisions: 12,
                  activeColor: HyprTheme.accent,
                  onChanged: (v) {
                    setState(() {
                      _mouseSensitivity = v;
                    });
                  },
                ),
              ),
              Text(
                '${_mouseSensitivity.toStringAsFixed(1)}x',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: HyprTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Remote Keyboard Input Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.keyboard_alt_outlined,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Remote Keyboard & Shortcuts',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                  ),
                  FilterChip(
                    label: const Text(
                      'Send Enter',
                      style: TextStyle(fontSize: 11),
                    ),
                    selected: _kbSendEnter,
                    onSelected: (v) => setState(() => _kbSendEnter = v),
                    selectedColor: HyprTheme.accentSoft,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _kbTextController,
                      style: TextStyle(
                        fontSize: 13,
                        color: HyprTheme.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Type text to send to desktop...',
                        isDense: true,
                      ),
                      onSubmitted: (val) {
                        if (val.isEmpty) return;
                        _sendKeyCombo(text: val, enter: _kbSendEnter);
                        _kbTextController.clear();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final val = _kbTextController.text;
                      if (val.isEmpty) return;
                      _sendKeyCombo(text: val, enter: _kbSendEnter);
                      _kbTextController.clear();
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: HyprTheme.accent,
                      foregroundColor: HyprTheme.bgBase,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    child: const Text(
                      'Type',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _buildKeyButton('Esc', onTap: () => _sendKeyCombo(key: 'esc')),
                  _buildKeyButton('Tab', onTap: () => _sendKeyCombo(key: 'tab')),
                  _buildKeyButton(
                    'Backspace',
                    onTap: () => _sendKeyCombo(key: 'backspace'),
                  ),
                  _buildKeyButton(
                    'Enter',
                    onTap: () => _sendKeyCombo(key: 'enter'),
                  ),
                  _buildKeyButton(
                    'Space',
                    onTap: () => _sendKeyCombo(key: 'space'),
                  ),
                  _buildKeyButton(
                    'Super',
                    onTap: () => _sendKeyCombo(key: 'super'),
                  ),
                  _buildKeyButton(
                    '↑',
                    onTap: () => _sendKeyCombo(key: 'up'),
                  ),
                  _buildKeyButton(
                    '↓',
                    onTap: () => _sendKeyCombo(key: 'down'),
                  ),
                  _buildKeyButton(
                    '←',
                    onTap: () => _sendKeyCombo(key: 'left'),
                  ),
                  _buildKeyButton(
                    '→',
                    onTap: () => _sendKeyCombo(key: 'right'),
                  ),
                  _buildKeyButton(
                    'Copy',
                    onTap: () => _sendKeyCombo(key: 'c', mods: ['ctrl']),
                  ),
                  _buildKeyButton(
                    'Paste',
                    onTap: () => _sendKeyCombo(key: 'v', mods: ['ctrl']),
                  ),
                  _buildKeyButton(
                    'Undo',
                    onTap: () => _sendKeyCombo(key: 'z', mods: ['ctrl']),
                  ),
                  _buildKeyButton(
                    'Alt+Tab',
                    onTap: () => _sendKeyCombo(key: 'tab', mods: ['alt']),
                  ),
                  _buildKeyButton(
                    'Fullscreen',
                    onTap: () => _sendKeyCombo(key: 'f11'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int ws = 1; ws <= 5; ws++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _buildKeyButton(
                          'WS $ws',
                          onTap: () => _runSafeAction(
                            'workspace_$ws',
                            'Switched to Workspace $ws',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildMprisAndVolumeCard(),
      ],
    );
  }

  Future<void> _loadMediaState() async {
    try {
      final res = await widget.apiClient.fetchMediaState();
      if (!mounted || res['ok'] != true) return;
      setState(() {
        _mediaState = res;
      });
    } catch (_) {}
  }

  Future<void> _sendMediaControl({int? volume, String? action}) async {
    HapticFeedback.selectionClick();
    try {
      final res = await widget.apiClient.controlMedia(
        volume: volume,
        action: action,
      );
      if (!mounted || res['ok'] != true) return;
      setState(() {
        _mediaState = res;
      });
    } catch (_) {}
  }

  Widget _buildMprisAndVolumeCard() {
    final bool playing = _mediaState['playing'] == true;
    final String status = (_mediaState['status'] ?? 'Stopped').toString();
    final String player = (_mediaState['player'] ?? '').toString();
    final String title = (_mediaState['title'] ?? '').toString();
    final String artist = (_mediaState['artist'] ?? '').toString();
    final bool muted = _mediaState['muted'] == true;
    final int rawVol = (_mediaState['volume'] is num)
        ? (_mediaState['volume'] as num).round()
        : int.tryParse((_mediaState['volume'] ?? '0').toString()) ?? 0;
    final double effectiveVol =
        (_draggingVolume ?? rawVol.toDouble()).clamp(0.0, 150.0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HyprTheme.bgSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: playing
              ? HyprTheme.accent.withValues(alpha: 0.65)
              : HyprTheme.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: playing ? HyprTheme.accentSoft : HyprTheme.bgElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: playing ? HyprTheme.accent : HyprTheme.borderSubtle,
                  ),
                ),
                child: Icon(
                  playing ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                  color: playing ? HyprTheme.accent : HyprTheme.textMuted,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.isNotEmpty ? title : 'No active media track',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      artist.isNotEmpty
                          ? '$artist${player.isNotEmpty ? " · $player" : ""}'
                          : (player.isNotEmpty
                              ? '$player · $status'
                              : 'MPRIS2 Media & PipeWire Audio'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.2,
                        color: HyprTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Previous',
                onPressed: () => _sendMediaControl(action: 'prev'),
                icon: Icon(
                  Icons.skip_previous_rounded,
                  color: HyprTheme.textPrimary,
                  size: 22,
                ),
              ),
              IconButton.filled(
                visualDensity: VisualDensity.compact,
                tooltip: playing ? 'Pause' : 'Play',
                onPressed: () => _sendMediaControl(action: 'play_pause'),
                style: IconButton.styleFrom(
                  backgroundColor: HyprTheme.accent,
                  foregroundColor: HyprTheme.bgBase,
                ),
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 20,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Next',
                onPressed: () => _sendMediaControl(action: 'next'),
                icon: Icon(
                  Icons.skip_next_rounded,
                  color: HyprTheme.textPrimary,
                  size: 22,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: muted ? 'Unmute' : 'Mute',
                onPressed: () => _sendMediaControl(action: 'mute'),
                icon: Icon(
                  muted || effectiveVol == 0
                      ? Icons.volume_off_rounded
                      : (effectiveVol < 50
                          ? Icons.volume_down_rounded
                          : Icons.volume_up_rounded),
                  color: muted ? HyprTheme.danger : HyprTheme.accent,
                  size: 20,
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                  ),
                  child: Slider(
                    value: effectiveVol,
                    min: 0,
                    max: 150,
                    divisions: 30,
                    activeColor: muted ? HyprTheme.danger : HyprTheme.accent,
                    onChanged: (v) {
                      setState(() {
                        _draggingVolume = v;
                      });
                    },
                    onChangeEnd: (v) {
                      final target = v.round();
                      setState(() {
                        _draggingVolume = null;
                        _mediaState['volume'] = target;
                      });
                      _sendMediaControl(volume: target);
                    },
                  ),
                ),
              ),
              SizedBox(
                width: 46,
                child: Text(
                  muted ? 'MUTE' : '${effectiveVol.round()}%',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: muted ? HyprTheme.danger : HyprTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Als Benachrichtigung auf dem Handy',
              style: TextStyle(fontSize: 12.5, color: HyprTheme.textSecondary),
            ),
            value: _mediaNotifyEnabled,
            onChanged: _toggleMediaNotification,
          ),
        ],
      ),
    );
  }

  Widget _buildKeyButton(String label, {required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: HyprTheme.bgElevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: HyprTheme.borderSubtle),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: HyprTheme.textPrimary,
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 1: FILE SHARING & CLIPBOARD SYNC
  // ===========================================================================
  Widget _buildFilesTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Clipboard Sync Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.content_paste_rounded,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Wayland Clipboard Sync',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pullDesktopClipboard,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: const Text(
                        'Pull from PC',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _pushPhoneClipboard,
                      style: FilledButton.styleFrom(
                        backgroundColor: HyprTheme.accent,
                        foregroundColor: HyprTheme.bgBase,
                      ),
                      icon: const Icon(Icons.upload_rounded, size: 16),
                      label: const Text(
                        'Push to PC',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_desktopClipboardPreview.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _desktopClipboardPreview,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: HyprTheme.textSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 15,
                    color: HyprTheme.accentCyan,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Clipboard History (${_clipboardHistory.length}/25)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                  ),
                  if (_clipboardHistory.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _manageClipboardItem(action: 'clear'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: Icon(
                        Icons.cleaning_services_rounded,
                        size: 13,
                        color: HyprTheme.textMuted,
                      ),
                      label: Text(
                        'Clear',
                        style: TextStyle(
                          fontSize: 11,
                          color: HyprTheme.textSecondary,
                        ),
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _loadClipboardHistory,
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: HyprTheme.accent,
                    ),
                  ),
                ],
              ),
              if (_clipboardHistory.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No clipboard history entries yet.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: HyprTheme.textMuted,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _clipboardHistory.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 5),
                    itemBuilder: (ctx, idx) {
                      final entry = _clipboardHistory[idx];
                      final entryId = (entry['id'] ?? '').toString();
                      final entryText = (entry['text'] ?? '').toString();
                      final isPinned = entry['pinned'] == true;
                      final timeStr = (entry['time'] ?? '').toString();
                      return InkWell(
                        borderRadius: BorderRadius.circular(9),
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(text: entryText),
                          );
                          await widget.apiClient.sendDesktopClipboard(
                            entryText,
                            notify: false,
                          );
                          if (!mounted) return;
                          setState(() {
                            _desktopClipboardPreview = entryText;
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Clipboard entry copied to Phone & PC',
                              ),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: isPinned
                                ? HyprTheme.accentSoft
                                : HyprTheme.bgElevated,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: isPinned
                                  ? HyprTheme.accent
                                  : HyprTheme.borderSubtle,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isPinned
                                    ? Icons.push_pin_rounded
                                    : Icons.content_copy_rounded,
                                size: 14,
                                color: isPinned
                                    ? HyprTheme.accent
                                    : HyprTheme.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entryText.replaceAll(RegExp(r'\s+'), ' '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11.5,
                                        color: HyprTheme.textPrimary,
                                      ),
                                    ),
                                    if (timeStr.isNotEmpty)
                                      Text(
                                        timeStr,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 9.5,
                                          color: HyprTheme.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: isPinned ? 'Unpin' : 'Pin',
                                onPressed: () => _manageClipboardItem(
                                  action: 'pin',
                                  id: entryId,
                                ),
                                icon: Icon(
                                  isPinned
                                      ? Icons.push_pin_rounded
                                      : Icons.push_pin_outlined,
                                  size: 16,
                                  color: isPinned
                                      ? HyprTheme.accent
                                      : HyprTheme.textSecondary,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Delete',
                                onPressed: () => _manageClipboardItem(
                                  action: 'delete',
                                  id: entryId,
                                ),
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 16,
                                  color: HyprTheme.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2FA SSH-Key Protection Gate for File Manager
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _shellUnlocked
                  ? HyprTheme.success.withValues(alpha: 0.65)
                  : HyprTheme.borderFocus,
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    _shellUnlocked
                        ? Icons.verified_user_rounded
                        : Icons.shield_outlined,
                    size: 20,
                    color: _shellUnlocked
                        ? HyprTheme.success
                        : HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _shellUnlocked
                              ? 'File Manager Unlocked (SSH-Key Protected)'
                              : '2FA Protected File Manager (PAM + SSH Key)',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'SSH key is persisted in phone storage across logouts',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_shellUnlocked)
                    TextButton.icon(
                      onPressed: _lockShellVault,
                      icon: Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: HyprTheme.danger,
                      ),
                      label: Text(
                        'Lock',
                        style: TextStyle(
                          fontSize: 12,
                          color: HyprTheme.danger,
                        ),
                      ),
                    ),
                ],
              ),
              if (!_shellUnlocked) ...[
                const SizedBox(height: 10),
                Text(
                  'Desktop File Manager access (browsing, downloading, and uploading files) is guarded by your Linux PAM password + Ed25519 SSH key.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: HyprTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                if (_bioAvailable && _bioEnrolled) ...[
                  _buildBiometricUnlockButton(),
                  const SizedBox(height: 12),
                  Text(
                    'oder mit Passwort + SSH-Key:',
                    style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: _shellPamPasswordController,
                  obscureText: true,
                  style: TextStyle(fontSize: 13, color: HyprTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Factor 1: Linux PAM Password',
                    prefixIcon: Icon(Icons.password_rounded, size: 17),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _shellSshKeyController,
                  maxLines: 2,
                  onChanged: (v) => widget.apiClient.persistSshKey(v),
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: HyprTheme.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText:
                        'Factor 2: Ed25519 SSH Key (Saved in Phone Storage)',
                    prefixIcon: const Icon(Icons.vpn_key_outlined, size: 17),
                    suffixIcon: TextButton.icon(
                      onPressed: _pickSshKeyFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 14),
                      label: const Text(
                        'File',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _unlockingShell ? null : _unlockShellVault,
                  style: FilledButton.styleFrom(
                    backgroundColor: HyprTheme.accent,
                    foregroundColor: HyprTheme.bgBase,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: _unlockingShell
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: HyprTheme.bgBase,
                          ),
                        )
                      : const Icon(Icons.lock_open_rounded, size: 17),
                  label: Text(
                    _unlockingShell
                        ? 'Verifying PAM + SSH Key...'
                        : 'Unlock File Manager & Shell Vault',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        if (_shellUnlocked) ...[
          const SizedBox(height: 12),

          // Send File to PC Card
          Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.borderFocus),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.upload_file_rounded,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Share File to Desktop',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Saved to ~/Downloads/HyprLink with desktop notification',
                          style: TextStyle(
                            fontSize: 11,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _uploadingFile
                          ? null
                          : () => _pickAndUploadPhoneFile(openOnDesktop: false),
                      style: FilledButton.styleFrom(
                        backgroundColor: HyprTheme.accent,
                        foregroundColor: HyprTheme.bgBase,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: _uploadingFile
                          ? SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: HyprTheme.bgBase,
                              ),
                            )
                          : const Icon(Icons.attach_file_rounded, size: 17),
                      label: Text(
                        _uploadingFile ? 'Uploading...' : 'Send File to PC',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _uploadingFile
                        ? null
                        : () => _pickAndUploadPhoneFile(openOnDesktop: true),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text(
                      'Send & Open',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Desktop File Browser Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.folder_open_rounded,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Desktop File Browser',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                  ),
                  if (_parentRemoteDir.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _loadRemoteFiles(_parentRemoteDir),
                      icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                      label: const Text('Up', style: TextStyle(fontSize: 12)),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _loadRemoteFiles(
                      _currentRemoteDir.isEmpty ? null : _currentRemoteDir,
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                ],
              ),
              if (_currentRemoteDir.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _currentRemoteDir,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: HyprTheme.textMuted,
                    ),
                  ),
                ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildQuickFolderChip('HyprLink', '~/Downloads/HyprLink'),
                    const SizedBox(width: 6),
                    _buildQuickFolderChip('Downloads', '~/Downloads'),
                    const SizedBox(width: 6),
                    _buildQuickFolderChip('Documents', '~/Documents'),
                    const SizedBox(width: 6),
                    _buildQuickFolderChip('Pictures', '~/Pictures'),
                    const SizedBox(width: 6),
                    _buildQuickFolderChip('Home', '~'),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (_loadingFiles)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Center(
                    child: CircularProgressIndicator(color: HyprTheme.accent),
                  ),
                )
              else if (_remoteDirs.isEmpty && _remoteFiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Folder is empty.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                  ),
                )
              else ...[
                for (final d in _remoteDirs.take(25))
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Icon(
                      Icons.folder_rounded,
                      color: HyprTheme.accent,
                      size: 20,
                    ),
                    title: Text(
                      (d['name'] ?? '').toString(),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                    onTap: () => _loadRemoteFiles((d['path'] ?? '').toString()),
                  ),
                for (final f in _remoteFiles.take(40))
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    onTap: () => _downloadRemoteFileToPhone(f),
                    leading: Icon(
                      Icons.insert_drive_file_outlined,
                      color: HyprTheme.textSecondary,
                      size: 19,
                    ),
                    title: Text(
                      (f['name'] ?? '').toString(),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      _formatBytes(f['size']),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        color: HyprTheme.textMuted,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Open on PC',
                          icon: Icon(
                            Icons.open_in_new_rounded,
                            size: 17,
                            color: HyprTheme.textSecondary,
                          ),
                          onPressed: () async {
                            final p = (f['path'] ?? '').toString();
                            await widget.apiClient.openOnDesktop(p);
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Opened ${f['name']} on desktop'),
                                duration: const Duration(seconds: 1),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          tooltip: 'Save to Phone Downloads',
                          icon: Icon(
                            Icons.download_rounded,
                            size: 18,
                            color: HyprTheme.accent,
                          ),
                          onPressed: () => _downloadRemoteFileToPhone(f),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        ],
      ],
    );
  }

  Widget _buildQuickFolderChip(String label, String path) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      onPressed: () => _loadRemoteFiles(path),
      backgroundColor: HyprTheme.bgElevated,
      side: BorderSide(color: HyprTheme.borderSubtle),
    );
  }

  String _formatBytes(dynamic raw) {
    final n = raw is int ? raw : int.tryParse(raw?.toString() ?? '0') ?? 0;
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  // ===========================================================================
  // TAB 2: 2FA SHELL VAULT & DESKTOP CONTROL
  // ===========================================================================
  Widget _buildShellAndPcTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // 2FA Cryptographic Full Shell Vault Card
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _shellUnlocked
                  ? HyprTheme.success.withValues(alpha: 0.65)
                  : HyprTheme.borderFocus,
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    _shellUnlocked
                        ? Icons.verified_user_rounded
                        : Icons.shield_outlined,
                    size: 20,
                    color: _shellUnlocked
                        ? HyprTheme.success
                        : HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _shellUnlocked
                              ? 'Full Shell Vault Unlocked (2FA Active)'
                              : '2FA Protected Shell Vault (PAM + SSH Key)',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Requires Linux PAM Password + Ed25519 SSH Key',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.8,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_shellUnlocked)
                    TextButton.icon(
                      onPressed: _lockShellVault,
                      icon: Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: HyprTheme.danger,
                      ),
                      label: Text(
                        'Lock',
                        style: TextStyle(
                          fontSize: 12,
                          color: HyprTheme.danger,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              if (!_shellUnlocked) ...[
                Text(
                  'Full interactive shell access is guarded by dual-factor verification: '
                  'your Linux PAM password plus your Ed25519 SSH key (~/.config/quickshell/hyprlink_shell_ed25519.pub or ~/.ssh/authorized_keys). '
                  'All commands are logged in shell-audit.log.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: HyprTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                if (_bioAvailable && _bioEnrolled) ...[
                  _buildBiometricUnlockButton(),
                  const SizedBox(height: 12),
                  Text(
                    'oder mit Passwort + SSH-Key:',
                    style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: _shellPamPasswordController,
                  obscureText: true,
                  style: TextStyle(fontSize: 13, color: HyprTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Factor 1: Linux PAM Password',
                    prefixIcon: Icon(Icons.password_rounded, size: 17),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _shellSshKeyController,
                  maxLines: 2,
                  onChanged: (v) => widget.apiClient.persistSshKey(v),
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: HyprTheme.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText:
                        'Factor 2: Ed25519 SSH Key (Saved in Phone Storage)',
                    prefixIcon: const Icon(Icons.vpn_key_outlined, size: 17),
                    suffixIcon: TextButton.icon(
                      onPressed: _pickSshKeyFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 14),
                      label: const Text(
                        'File',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _unlockingShell ? null : _unlockShellVault,
                  style: FilledButton.styleFrom(
                    backgroundColor: HyprTheme.accent,
                    foregroundColor: HyprTheme.bgBase,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: _unlockingShell
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: HyprTheme.bgBase,
                          ),
                        )
                      : const Icon(Icons.lock_open_rounded, size: 17),
                  label: Text(
                    _unlockingShell
                        ? 'Verifying PAM + SSH Key...'
                        : 'Unlock Full Shell Vault',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ] else ...[
                // Interactive Stateful Prompt Shell Emulator
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HyprTheme.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.terminal_rounded,
                        size: 15,
                        color: HyprTheme.success,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                            ),
                            children: [
                              TextSpan(
                                text:
                                    '${widget.apiClient.username}@${widget.apiClient.hostname} ',
                                style: TextStyle(
                                  color: HyprTheme.success,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(
                                text: _shellShortCwd,
                                style: TextStyle(
                                  color: HyprTheme.accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (_shellGitBranch.isNotEmpty)
                                TextSpan(
                                  text: ' ($_shellGitBranch)',
                                  style: TextStyle(
                                    color: HyprTheme.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      InkWell(
                        onTap: () => _executeDesktopCommand('clear'),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            'clear',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: HyprTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // Quick Shell Navigation & History Bar
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildKeyButton(
                        '↑ Prev',
                        onTap: () => _recallShellHistory(-1),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        '↓ Next',
                        onTap: () => _recallShellHistory(1),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'cd ..',
                        onTap: () => _executeDesktopCommand('cd ..'),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'cd ~',
                        onTap: () => _executeDesktopCommand('cd ~'),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'cd -',
                        onTap: () => _executeDesktopCommand('cd -'),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'ls -la',
                        onTap: () => _executeDesktopCommand('ls -la'),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'pwd',
                        onTap: () => _executeDesktopCommand('pwd'),
                      ),
                      const SizedBox(width: 6),
                      _buildKeyButton(
                        'git status',
                        onTap: () => _executeDesktopCommand('git status -sb'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // Persistent Scrollback Terminal Output Window
                Container(
                  constraints: const BoxConstraints(
                    minHeight: 170,
                    maxHeight: 320,
                  ),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgBase,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: HyprTheme.borderSubtle),
                  ),
                  child: _shellEntries.isEmpty
                      ? Center(
                          child: Text(
                            'Interactive Bash Session ready in $_shellShortCwd.\n'
                            'Directory changes (cd ...) and exported env vars persist across commands.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: HyprTheme.textMuted,
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: _shellScrollController,
                          shrinkWrap: true,
                          itemCount: _shellEntries.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final e = _shellEntries[idx];
                            final u =
                                (e['user'] ?? widget.apiClient.username)
                                    .toString();
                            final h =
                                (e['hostname'] ?? widget.apiClient.hostname)
                                    .toString();
                            final scwd = (e['short_cwd'] ?? '~').toString();
                            final br = (e['git_branch'] ?? '').toString();
                            final cmd = (e['command'] ?? '').toString();
                            final out =
                                (e['stdout'] ?? '').toString().trimRight();
                            final err =
                                (e['stderr'] ?? '').toString().trimRight();
                            final code = e['exit_code'] is int
                                ? e['exit_code'] as int
                                : 0;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText.rich(
                                  TextSpan(
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.5,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '$u@$h ',
                                        style: TextStyle(
                                          color: HyprTheme.success,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(
                                        text: scwd,
                                        style: TextStyle(
                                          color: HyprTheme.accent,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if (br.isNotEmpty)
                                        TextSpan(
                                          text: ' ($br)',
                                          style: TextStyle(
                                            color: HyprTheme.textMuted,
                                          ),
                                        ),
                                      TextSpan(
                                        text: ' ❯ ',
                                        style: TextStyle(
                                          color: code == 0
                                              ? HyprTheme.accent
                                              : HyprTheme.danger,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(
                                        text: cmd,
                                        style: TextStyle(
                                          color: HyprTheme.textPrimary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (out.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  SelectableText(
                                    out,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.2,
                                      height: 1.3,
                                      color: HyprTheme.textSecondary,
                                    ),
                                  ),
                                ],
                                if (err.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  SelectableText(
                                    err,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.2,
                                      height: 1.3,
                                      color: HyprTheme.danger,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                ),
                const SizedBox(height: 8),

                // Live Prompt Input Line (`~/cwd ❯ [command]`)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HyprTheme.borderFocus),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '$_shellShortCwd ❯ ',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: HyprTheme.accent,
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _cmdController,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            color: HyprTheme.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'cd ~/dotfiles, ls, export VAR=1...',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(vertical: 8),
                          ),
                          onSubmitted: (v) {
                            if (v.trim().isNotEmpty) {
                              _executeDesktopCommand(v.trim());
                            }
                          },
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: _runningCmd
                            ? null
                            : () {
                                final v = _cmdController.text.trim();
                                if (v.isNotEmpty) {
                                  _executeDesktopCommand(v);
                                }
                              },
                        icon: _runningCmd
                            ? SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: HyprTheme.accent,
                                ),
                              )
                            : Icon(
                                Icons.send_rounded,
                                size: 18,
                                color: HyprTheme.accent,
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Safe Desktop & Media Quick Actions
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Desktop & Media Quick Controls',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: HyprTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildQuickActionChip(
                    Icons.volume_down_rounded,
                    'Vol -5%',
                    () => _runSafeAction('volume_down', 'Volume -5%'),
                  ),
                  _buildQuickActionChip(
                    Icons.volume_off_rounded,
                    'Mute',
                    () => _runSafeAction('volume_mute', 'Toggled Mute'),
                  ),
                  _buildQuickActionChip(
                    Icons.volume_up_rounded,
                    'Vol +5%',
                    () => _runSafeAction('volume_up', 'Volume +5%'),
                  ),
                  _buildQuickActionChip(
                    Icons.play_arrow_rounded,
                    'Play/Pause',
                    () => _runSafeAction('media_play_pause', 'Media Play/Pause'),
                  ),
                  _buildQuickActionChip(
                    Icons.skip_next_rounded,
                    'Next Track',
                    () => _runSafeAction('media_next', 'Skipped Track'),
                  ),
                  _buildQuickActionChip(
                    Icons.refresh_rounded,
                    'Reload Bar',
                    () => _runSafeAction('reload_bar', 'Quickshell Reloaded'),
                  ),
                  _buildQuickActionChip(
                    Icons.lock_outline_rounded,
                    'Lock PC',
                    () => _runSafeAction('lock_screen', 'Screen Locked'),
                  ),
                  _buildQuickActionChip(
                    Icons.monitor_rounded,
                    'Monitors On',
                    () => _runSafeAction('monitors_on', 'DPMS On'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Interactive Live Desktop Screenshot Card (Touch-to-Click & Auto-Stream)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _autoStreamScreenshot
                  ? HyprTheme.accent.withValues(alpha: 0.7)
                  : HyprTheme.borderSubtle,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.screenshot_monitor_rounded,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Interactive Live Desktop View',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Tap = Left Click · Long-Press = Right Click',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilterChip(
                    label: Text(
                      _autoStreamScreenshot ? 'Live ON' : 'Auto-Refresh',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: _autoStreamScreenshot,
                    selectedColor: HyprTheme.accentSoft,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) {
                      setState(() {
                        _autoStreamScreenshot = v;
                      });
                      if (v) _captureScreenshot();
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Capture Now',
                    onPressed: _loadingScreenshot ? null : _captureScreenshot,
                    icon: const Icon(Icons.camera_alt_outlined, size: 17),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_screenshotBytes != null)
                LayoutBuilder(
                  builder: (ctx, constraints) {
                    return GestureDetector(
                      onTapUp: (details) async {
                        final box = ctx.findRenderObject() as RenderBox?;
                        if (box == null ||
                            box.size.width <= 0 ||
                            box.size.height <= 0) {
                          return;
                        }
                        final nx = (details.localPosition.dx / box.size.width)
                            .clamp(0.0, 1.0);
                        final ny = (details.localPosition.dy / box.size.height)
                            .clamp(0.0, 1.0);
                        HapticFeedback.lightImpact();
                        setState(() {
                          _lastScreenshotTapNorm = Offset(nx, ny);
                        });
                        await widget.apiClient.sendMouse(
                          normX: nx,
                          normY: ny,
                          button: 'left',
                          action: 'click',
                        );
                        Future.delayed(
                          const Duration(milliseconds: 280),
                          _captureScreenshot,
                        );
                      },
                      onLongPressStart: (details) async {
                        final box = ctx.findRenderObject() as RenderBox?;
                        if (box == null ||
                            box.size.width <= 0 ||
                            box.size.height <= 0) {
                          return;
                        }
                        final nx = (details.localPosition.dx / box.size.width)
                            .clamp(0.0, 1.0);
                        final ny = (details.localPosition.dy / box.size.height)
                            .clamp(0.0, 1.0);
                        HapticFeedback.mediumImpact();
                        setState(() {
                          _lastScreenshotTapNorm = Offset(nx, ny);
                        });
                        await widget.apiClient.sendMouse(
                          normX: nx,
                          normY: ny,
                          button: 'right',
                          action: 'click',
                        );
                        Future.delayed(
                          const Duration(milliseconds: 280),
                          _captureScreenshot,
                        );
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          children: [
                            Image.memory(
                              _screenshotBytes!,
                              fit: BoxFit.contain,
                              width: double.infinity,
                              gaplessPlayback: true,
                            ),
                            if (_lastScreenshotTapNorm != null)
                              Positioned(
                                left: (_lastScreenshotTapNorm!.dx *
                                        constraints.maxWidth) -
                                    10,
                                top: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: HyprTheme.bgBase.withValues(
                                      alpha: 0.8,
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: HyprTheme.accent,
                                    ),
                                  ),
                                  child: Text(
                                    'Click ${(100 * _lastScreenshotTapNorm!.dx).round()}%, ${(100 * _lastScreenshotTapNorm!.dy).round()}%',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9.5,
                                      color: HyprTheme.accent,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Tap the camera icon or enable Auto-Refresh to stream and click on your live Wayland desktop.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // System Telemetry Summary
        if (_systemInfo.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: HyprTheme.bgSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HyprTheme.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Desktop Telemetry',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Kernel: ${_systemInfo['kernel'] ?? '-'} · ${_systemInfo['uptime'] ?? ''}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: HyprTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Memory: ${_systemInfo['memory'] ?? '-'} · Disk /: ${_systemInfo['disk_root'] ?? '-'}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: HyprTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),

        // Hyprland Window & Process Manager
        _buildWindowAndProcessManagerCard(),
      ],
    );
  }

  Future<void> _performWindowOrProcessAction({
    required String action,
    String? address,
    int? workspace,
    int? pid,
    String? toast,
  }) async {
    HapticFeedback.lightImpact();
    try {
      final res = await widget.apiClient.windowOrProcessAction(
        action: action,
        address: address,
        workspace: workspace,
        pid: pid,
      );
      if (!mounted) return;
      if (res['requires_2fa'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (res['error'] ?? 'Unlock the 2FA SSH-Key Vault first').toString(),
            ),
          ),
        );
        return;
      }
      if (res['ok'] == true) {
        setState(() {
          if (res['windows'] is List) {
            _systemInfo['windows'] = res['windows'];
          }
          if (res['processes'] is List) {
            _systemInfo['processes'] = res['processes'];
          }
        });
        if (toast != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(toast),
              duration: const Duration(seconds: 1),
            ),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((res['error'] ?? 'Action failed').toString()),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  Widget _buildWindowAndProcessManagerCard() {
    final List<Map<String, dynamic>> windows = [];
    if (_systemInfo['windows'] is List) {
      for (final w in _systemInfo['windows'] as List) {
        if (w is Map) windows.add(Map<String, dynamic>.from(w));
      }
    }
    final List<Map<String, dynamic>> processes = [];
    if (_systemInfo['processes'] is List) {
      for (final p in _systemInfo['processes'] as List) {
        if (p is Map) processes.add(Map<String, dynamic>.from(p));
      }
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HyprTheme.bgSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HyprTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.grid_view_rounded,
                size: 18,
                color: HyprTheme.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Hyprland Window & Process Manager',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Refresh Windows & Processes',
                onPressed: _loadSystemAndCalendar,
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Open Windows (${windows.length})',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: HyprTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          if (windows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No open Hyprland client windows detected.',
                style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted),
              ),
            )
          else
            for (final w in windows)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: HyprTheme.bgElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: HyprTheme.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: HyprTheme.accentSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'WS ${w['workspace'] ?? 1}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: HyprTheme.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (w['title'] ?? w['class'] ?? 'Window').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: HyprTheme.textPrimary,
                            ),
                          ),
                          Text(
                            '${w['class'] ?? ''} · PID ${w['pid'] ?? '-'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.2,
                              color: HyprTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Focus Window',
                      icon: Icon(
                        Icons.center_focus_strong_rounded,
                        size: 17,
                        color: HyprTheme.accent,
                      ),
                      onPressed: () => _performWindowOrProcessAction(
                        action: 'focus',
                        address: (w['address'] ?? '').toString(),
                        toast: 'Focused ${w['class']}',
                      ),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Move to Workspace',
                      icon: Icon(
                        Icons.drive_file_move_outline,
                        size: 17,
                        color: HyprTheme.textSecondary,
                      ),
                      onSelected: (ws) => _performWindowOrProcessAction(
                        action: 'move_workspace',
                        address: (w['address'] ?? '').toString(),
                        workspace: ws,
                        toast: 'Moved ${w['class']} to WS $ws',
                      ),
                      itemBuilder: (_) => [
                        for (int ws = 1; ws <= 6; ws++)
                          PopupMenuItem<int>(
                            value: ws,
                            child: Text('Move to Workspace $ws'),
                          ),
                      ],
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Close Window',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: HyprTheme.danger,
                      ),
                      onPressed: () => _performWindowOrProcessAction(
                        action: 'close',
                        address: (w['address'] ?? '').toString(),
                        toast: 'Closed ${w['class']}',
                      ),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Top CPU/RAM Processes (2FA Vault Protected)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.textSecondary,
                  ),
                ),
              ),
              Icon(
                _shellUnlocked
                    ? Icons.verified_user_rounded
                    : Icons.lock_outline_rounded,
                size: 14,
                color: _shellUnlocked ? HyprTheme.success : HyprTheme.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final p in processes.take(8))
            Container(
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: HyprTheme.bgElevated,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${p['name'] ?? ''} (PID ${p['pid']})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'CPU: ${p['cpu']}% · RAM: ${p['rss_mb']} MB',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.2,
                            color: HyprTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: _shellUnlocked
                        ? 'Terminate Process (SIGTERM)'
                        : 'Unlock 2FA Vault above to kill processes',
                    icon: Icon(
                      Icons.cancel_outlined,
                      size: 17,
                      color: _shellUnlocked
                          ? HyprTheme.danger
                          : HyprTheme.textMuted,
                    ),
                    onPressed: () {
                      final pid = p['pid'] is int
                          ? p['pid'] as int
                          : int.tryParse((p['pid'] ?? '0').toString()) ?? 0;
                      if (pid > 1) {
                        _performWindowOrProcessAction(
                          action: 'kill_process',
                          pid: pid,
                          toast: 'Sent SIGTERM to PID $pid (${p['name']})',
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickActionChip(
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: HyprTheme.bgElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: HyprTheme.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: HyprTheme.accent),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: HyprTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 3: ASSISTANT CHAT WITH STEP-BY-STEP THINKING & MEMORY
  // ===========================================================================
  Widget _buildAssistantTab(bool isBusy) {
    return Column(
      children: [
        // Context Toggles Strip
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            border: Border(
              bottom: BorderSide(color: HyprTheme.borderSubtle),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildContextPill(
                  icon: Icons.desktop_windows_outlined,
                  label: 'Screen Context',
                  active: _aiState.screenContext,
                  onTap: () => _toggleQuickConfig(
                    'screen_context',
                    !_aiState.screenContext,
                  ),
                ),
                const SizedBox(width: 6),
                _buildContextPill(
                  icon: Icons.camera_alt_outlined,
                  label: 'Attach Screenshot',
                  active: _aiState.screenContext && _aiState.attachScreenshot,
                  onTap: () {
                    final next = !_aiState.attachScreenshot;
                    if (next && !_aiState.screenContext) {
                      _toggleQuickConfig('screen_context', true);
                    }
                    _toggleQuickConfig('attach_screenshot', next);
                  },
                ),
                const SizedBox(width: 6),
                _buildContextPill(
                  icon: Icons.terminal_rounded,
                  label: 'System Actions',
                  active: _aiState.systemActions,
                  onTap: () => _toggleQuickConfig(
                    'system_actions',
                    !_aiState.systemActions,
                  ),
                ),
                const SizedBox(width: 6),
                _buildContextPill(
                  icon: Icons.menu_book_rounded,
                  label: 'Memory',
                  active: true,
                  onTap: _showMemorySheet,
                ),
              ],
            ),
          ),
        ),

        // Chat Messages + Step-by-Step Thinking Timeline
        Expanded(
          child: _loadingStatus
              ? Center(
                  child: CircularProgressIndicator(color: HyprTheme.accent),
                )
              : ListView.builder(
                  controller: _chatScrollController,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  itemCount: _aiState.history.length + (isBusy ? 1 : 0),
                  itemBuilder: (ctx, idx) {
                    if (idx == _aiState.history.length) {
                      return _buildLiveThinkingCard();
                    }
                    return _buildChatBubble(_aiState.history[idx]);
                  },
                ),
        ),

        // Input Composer
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            border: Border(
              top: BorderSide(color: HyprTheme.borderSubtle),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _promptController,
                  minLines: 1,
                  maxLines: 4,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: HyprTheme.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Message desktop assistant...',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _sendPrompt(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: isBusy ? null : () => _sendPrompt(),
                style: IconButton.styleFrom(
                  backgroundColor: HyprTheme.accent,
                  foregroundColor: HyprTheme.bgBase,
                ),
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLiveThinkingCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HyprTheme.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HyprTheme.borderFocus),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: HyprTheme.accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _liveStatusText.isNotEmpty
                      ? _liveStatusText
                      : 'Thinking & executing steps...',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.accent,
                  ),
                ),
              ),
            ],
          ),
          if (_liveSteps.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final step in _liveSteps) _buildStepTimelineRow(step),
          ],
          if (_liveThinkingText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: HyprTheme.bgElevated,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _liveThinkingText,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: HyprTheme.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChatBubble(ChatMessageItem msg) {
    final isUser = msg.isUser;
    final hasStepsOrThinking = msg.steps.isNotEmpty ||
        msg.thinking.trim().isNotEmpty ||
        msg.actions.isNotEmpty;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * (isUser ? 0.82 : 0.94),
        ),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser ? HyprTheme.accentSoft : HyprTheme.bgSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isUser ? HyprTheme.borderFocus : HyprTheme.borderSubtle,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isUser && hasStepsOrThinking)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Theme(
                  data: Theme.of(context).copyWith(
                    dividerColor: Colors.transparent,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: HyprTheme.bgElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HyprTheme.borderSubtle),
                    ),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 0,
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                      visualDensity: VisualDensity.compact,
                      leading: Icon(
                        Icons.psychology_outlined,
                        size: 16,
                        color: HyprTheme.accent,
                      ),
                      title: Text(
                        'Thinking & Execution Steps (${msg.steps.isNotEmpty ? msg.steps.length : msg.actions.length})',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: HyprTheme.textSecondary,
                        ),
                      ),
                      children: [
                        if (msg.thinking.trim().isNotEmpty)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: HyprTheme.bgBase,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              msg.thinking.trim(),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: HyprTheme.textSecondary,
                              ),
                            ),
                          ),
                        for (final step in msg.steps)
                          _buildStepTimelineRow(step),
                        if (msg.steps.isEmpty)
                          for (final act in msg.actions)
                            _buildStepTimelineRow(
                              AgentStepEntry(
                                type: 'command',
                                title: (act['command'] ?? act['title'] ?? act)
                                    .toString(),
                                detail: (act['output'] ?? '').toString(),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            if (isUser)
              SelectableText(
                msg.text,
                style: TextStyle(
                  fontSize: 13.5,
                  color: HyprTheme.textPrimary,
                ),
              )
            else
              MarkdownMessageView(
                text: msg.text,
                onRunCommand: (cmd) => _executeDesktopCommand(
                  cmd,
                  toastLabel: 'Snippet',
                  switchToShellTab: true,
                ),
              ),
            if (msg.time.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                msg.time,
                style: TextStyle(
                  fontSize: 10,
                  color: HyprTheme.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStepTimelineRow(AgentStepEntry step) {
    IconData icon = Icons.check_circle_outline_rounded;
    if (step.type == 'command') {
      icon = Icons.terminal_rounded;
    } else if (step.type == 'thinking') {
      icon = Icons.lightbulb_outline_rounded;
    } else if (step.type == 'memory') {
      icon = Icons.bookmark_added_outlined;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 13.5, color: HyprTheme.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  step.title,
                  style: TextStyle(
                    fontFamily: step.type == 'command' ? 'monospace' : null,
                    fontSize: 11.3,
                    fontWeight: FontWeight.w600,
                    color: HyprTheme.textPrimary,
                  ),
                ),
              ),
              if (step.time.isNotEmpty)
                Text(
                  step.time,
                  style: TextStyle(
                    fontSize: 10,
                    color: HyprTheme.textMuted,
                  ),
                ),
            ],
          ),
          if (step.detail.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 19, top: 2),
              child: Text(
                step.detail.trim(),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  color: HyprTheme.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildContextPill({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? HyprTheme.accentSoft : HyprTheme.bgElevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active ? HyprTheme.accent : HyprTheme.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? HyprTheme.accent : HyprTheme.textMuted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? HyprTheme.textPrimary : HyprTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
