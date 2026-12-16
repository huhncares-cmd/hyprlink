import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/hypr_api_client.dart';
import 'services/native.dart';
import 'services/session_store.dart';
import 'theme/hypr_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const HyprLinkApp());
}

class HyprLinkApp extends StatefulWidget {
  const HyprLinkApp({super.key});

  @override
  State<HyprLinkApp> createState() => _HyprLinkAppState();
}

class _HyprLinkAppState extends State<HyprLinkApp> {
  HyprApiClient? _api;
  bool _signedIn = false;

  @override
  void initState() {
    super.initState();
    Native.loadAllowScreenshots();
    SessionStore.load().then((session) {
      if (!mounted) return;
      setState(() {
        _api = HyprApiClient(session);
        _signedIn = session.token.isNotEmpty && session.certPin.isNotEmpty;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HyprPalette>(
      valueListenable: HyprTheme.paletteNotifier,
      builder: (context, palette, _) {
        final api = _api;
        return MaterialApp(
          title: 'HyprLink',
          debugShowCheckedModeBanner: false,
          theme: HyprTheme.buildTheme(palette),
          home: api == null
              ? const Scaffold()
              : _signedIn
                  ? HomeScreen(api: api, onLogout: () => setState(() => _signedIn = false))
                  : LoginScreen(api: api, onAuthenticated: () => setState(() => _signedIn = true)),
        );
      },
    );
  }
}
