import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  double _mouseSensitivity = 1.65;
  bool _sendingMouse = false;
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

  // Tab 2: 2FA Shell Vault & PC Control state
  bool _shellUnlocked = false;
  String _shellKeyFingerprint = '';
  String _shellDefaultPubKey = '';
  String _shellCwd = '~';
  final TextEditingController _shellPamPasswordController =
      TextEditingController();
  final TextEditingController _shellSshKeyController = TextEditingController();
  final TextEditingController _cmdController = TextEditingController();
  String _cmdOutput = '';
  int? _cmdExitCode;
  bool _runningCmd = false;
  bool _unlockingShell = false;
  Uint8List? _screenshotBytes;
  bool _loadingScreenshot = false;
  bool _syncingModels = false;

  // System & Calendar state
  Map<String, dynamic> _systemInfo = {};
  bool _loadingSystem = false;

  Timer? _pollTimer;
  int _lastHistoryLen = 0;

  @override
  void initState() {
    super.initState();
    _refreshAll();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollLiveAndHistory(),
    );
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
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await _loadAiStatus(scrollToBottom: false);
    if (_tabIndex == 1) {
      await _loadRemoteFiles(_currentRemoteDir.isEmpty ? null : _currentRemoteDir);
    } else if (_tabIndex == 2) {
      await _loadShellKeyInfo();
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
      final liveRes = await widget.apiClient.fetchLive();
      if (!mounted) return;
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
  Future<void> _handleTrackpadPan(DragUpdateDetails details) async {
    if (_sendingMouse) return;
    final dx = details.delta.dx * _mouseSensitivity;
    final dy = details.delta.dy * _mouseSensitivity;
    if (dx.abs() < 0.15 && dy.abs() < 0.15) return;
    _sendingMouse = true;
    try {
      await widget.apiClient.sendMouse(action: 'move', dx: dx, dy: dy);
    } catch (_) {
    } finally {
      _sendingMouse = false;
    }
  }

  Future<void> _handleTrackpadScroll(DragUpdateDetails details) async {
    if (_sendingMouse) return;
    final sy = -details.delta.dy * 0.35;
    if (sy.abs() < 0.2) return;
    _sendingMouse = true;
    try {
      await widget.apiClient.sendMouse(action: 'scroll', scrollY: sy);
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
          const SnackBar(content: Text('Download failed')),
        );
        return;
      }
      final savedLocation = await _fileChannel.invokeMethod<String>(
        'saveToDownloads',
        {'filename': name, 'bytes': bytes},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved to ${savedLocation ?? name}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save error: $e')),
      );
    }
  }

  Future<void> _pullDesktopClipboard() async {
    final text = await widget.apiClient.getDesktopClipboard();
    if (!mounted) return;
    setState(() {
      _desktopClipboardPreview = text;
    });
    if (text.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Desktop clipboard copied to phone'),
          duration: Duration(seconds: 1),
        ),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Phone clipboard sent to Arch desktop'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  // ===========================================================================
  // 2FA SHELL VAULT & DESKTOP CONTROL METHODS
  // ===========================================================================
  Future<void> _loadShellKeyInfo() async {
    try {
      final info = await widget.apiClient.fetchShellKeyInfo();
      if (!mounted) return;
      setState(() {
        _shellUnlocked = info['unlocked'] == true ||
            widget.apiClient.shellToken.isNotEmpty;
        _shellKeyFingerprint = (info['fingerprint'] ?? '').toString();
        _shellDefaultPubKey = (info['public_key'] ?? '').toString();
        if (info['cwd'] != null && info['cwd'].toString().isNotEmpty) {
          _shellCwd = info['cwd'].toString();
        }
        if (_shellSshKeyController.text.trim().isEmpty &&
            _shellDefaultPubKey.isNotEmpty) {
          _shellSshKeyController.text = _shellDefaultPubKey;
        }
      });
    } catch (_) {}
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
          if (res['cwd'] != null) {
            _shellCwd = res['cwd'].toString();
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('2FA Shell Vault unlocked (PAM + Ed25519 verified)'),
          ),
        );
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

  Future<void> _executeDesktopCommand(
    String cmd, {
    String? toastLabel,
    bool switchToShellTab = false,
  }) async {
    if (switchToShellTab && _tabIndex != 2) {
      setState(() {
        _tabIndex = 2;
        _cmdController.text = cmd;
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
    setState(() {
      _runningCmd = true;
    });
    try {
      final res = await widget.apiClient.runCommand(cmd, cwd: _shellCwd);
      if (!mounted) return;
      if (res['requires_2fa'] == true || res['ok'] == false) {
        setState(() {
          _runningCmd = false;
          if (res['requires_2fa'] == true) {
            _shellUnlocked = false;
          }
          _cmdOutput = (res['error'] ?? 'Command failed').toString();
        });
        return;
      }
      final out = (res['stdout'] ?? '').toString().trim();
      final err = (res['stderr'] ?? '').toString().trim();
      final combined = [
        if (out.isNotEmpty) out,
        if (err.isNotEmpty) err,
      ].join('\n');
      setState(() {
        _runningCmd = false;
        _cmdExitCode = res['exit_code'] is int ? res['exit_code'] as int : 0;
        if (res['cwd'] != null && res['cwd'].toString().isNotEmpty) {
          _shellCwd = res['cwd'].toString();
        }
        _cmdOutput =
            combined.isEmpty ? '(Command completed with no output)' : combined;
      });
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
        _cmdOutput = 'Error: $e';
      });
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
      );
    });
    _scrollToBottom();

    try {
      await widget.apiClient.sendChatAsync(
        prompt: text,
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
            if (idx == 1 && _remoteFiles.isEmpty && _remoteDirs.isEmpty) {
              _loadRemoteFiles();
            } else if (idx == 2) {
              _loadShellKeyInfo();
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
      padding: const EdgeInsets.all(14),
      children: [
        // Trackpad Surface + Scroll Strip
        Container(
          height: 290,
          decoration: BoxDecoration(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: HyprTheme.borderFocus, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              // Main Multi-Touch Pad
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: _handleTrackpadPan,
                  onTap: () => _sendMouseClick('click', button: 'left'),
                  onDoubleTap: () =>
                      _sendMouseClick('double_click', button: 'left'),
                  onLongPress: () => _sendMouseClick('click', button: 'right'),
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
              // Right-Edge Scroll Strip
              Container(
                width: 44,
                decoration: BoxDecoration(
                  color: HyprTheme.bgElevated,
                  border: Border(
                    left: BorderSide(color: HyprTheme.borderSubtle),
                  ),
                ),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: _handleTrackpadScroll,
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
      ],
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
            ],
          ),
        ),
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
                          _shellKeyFingerprint.isNotEmpty
                              ? 'Host Key: $_shellKeyFingerprint'
                              : 'Requires Linux PAM Password + Ed25519 SSH Key',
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
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: HyprTheme.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Factor 2: Ed25519 SSH Key',
                    prefixIcon: const Icon(Icons.vpn_key_outlined, size: 17),
                    suffixIcon: _shellDefaultPubKey.isNotEmpty
                        ? TextButton(
                            onPressed: () {
                              setState(() {
                                _shellSshKeyController.text =
                                    _shellDefaultPubKey;
                              });
                            },
                            child: const Text(
                              'Use Host Key',
                              style: TextStyle(fontSize: 11),
                            ),
                          )
                        : null,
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
                // Interactive Stateful Terminal
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 14,
                        color: HyprTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'cwd: $_shellCwd',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: HyprTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cmdController,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          color: HyprTheme.textPrimary,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'e.g. git status, fastfetch, cd ~/dotfiles',
                          isDense: true,
                        ),
                        onSubmitted: (v) {
                          if (v.trim().isNotEmpty) {
                            _executeDesktopCommand(v.trim());
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _runningCmd
                          ? null
                          : () {
                              final v = _cmdController.text.trim();
                              if (v.isNotEmpty) {
                                _executeDesktopCommand(v);
                              }
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: HyprTheme.accent,
                        foregroundColor: HyprTheme.bgBase,
                      ),
                      child: _runningCmd
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: HyprTheme.bgBase,
                              ),
                            )
                          : const Text(
                              'Run',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                  ],
                ),
                if (_cmdOutput.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 220),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HyprTheme.bgBase,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HyprTheme.borderSubtle),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _cmdOutput,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          color: (_cmdExitCode ?? 0) == 0
                              ? HyprTheme.textPrimary
                              : HyprTheme.danger,
                        ),
                      ),
                    ),
                  ),
                ],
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

        // Live Desktop Screenshot Card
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
                    Icons.screenshot_monitor_rounded,
                    size: 18,
                    color: HyprTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live Desktop View',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: HyprTheme.textPrimary,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loadingScreenshot ? null : _captureScreenshot,
                    icon: const Icon(Icons.camera_alt_outlined, size: 15),
                    label: Text(
                      _loadingScreenshot ? 'Capturing...' : 'Capture',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_screenshotBytes != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    _screenshotBytes!,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Tap Capture to grab a live Wayland screenshot.',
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
      ],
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
