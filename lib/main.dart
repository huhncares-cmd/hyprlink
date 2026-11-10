import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/hypr_api_client.dart';
import 'theme/hypr_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const HyprLinkApp());
}

class HyprLinkApp extends StatefulWidget {
  const HyprLinkApp({super.key});

  @override
  State<HyprLinkApp> createState() => _HyprLinkAppState();
}

class _HyprLinkAppState extends State<HyprLinkApp> {
  final HyprApiClient _apiClient = HyprApiClient();
  bool _initializing = true;
  bool _authenticated = false;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final saved = await HyprSessionStore.load();
    final savedUrl = (saved['base_url'] ?? '').toString().trim();
    final savedUser = (saved['username'] ?? '').toString().trim();
    final savedToken = (saved['token'] ?? '').toString().trim();
    final savedHost = (saved['hostname'] ?? '').toString().trim();
    final savedShellToken = (saved['shell_token'] ?? '').toString().trim();
    final savedSshKey = (saved['ssh_key'] ?? '').toString().trim();

    if (savedUrl.isNotEmpty) {
      _apiClient.baseUrl = HyprApiClient.normalizeBaseUrl(savedUrl);
    }
    if (savedUser.isNotEmpty) {
      _apiClient.username = savedUser;
    }
    if (savedHost.isNotEmpty) {
      _apiClient.hostname = savedHost;
    }
    if (savedToken.isNotEmpty) {
      _apiClient.token = savedToken;
    }
    if (savedShellToken.isNotEmpty) {
      _apiClient.shellToken = savedShellToken;
    }
    if (savedSshKey.isNotEmpty) {
      _apiClient.savedSshKey = savedSshKey;
    }

    if (!mounted) return;
    setState(() {
      _initializing = false;
      _authenticated = _apiClient.token.isNotEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HyprPalette>(
      valueListenable: HyprTheme.paletteNotifier,
      builder: (context, palette, _) {
        return MaterialApp(
          title: 'HyprLink',
          debugShowCheckedModeBanner: false,
          theme: HyprTheme.buildTheme(palette),
          home: _initializing
              ? Scaffold(
                  backgroundColor: HyprTheme.bgBase,
                  body: Center(
                    child: CircularProgressIndicator(color: HyprTheme.accent),
                  ),
                )
              : (_authenticated
                  ? HomeScreen(
                      apiClient: _apiClient,
                      onLogout: () {
                        setState(() {
                          _authenticated = false;
                        });
                      },
                    )
                  : LoginScreen(
                      apiClient: _apiClient,
                      onAuthenticated: () {
                        setState(() {
                          _authenticated = true;
                        });
                      },
                    )),
        );
      },
    );
  }
}
