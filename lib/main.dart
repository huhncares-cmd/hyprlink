import 'dart:convert';

import 'package:flutter/foundation.dart';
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
  // The licence texts of the bundled fonts appear under About, Licences.
  LicenseRegistry.addLicense(() async* {
    for (final (font, file) in const [('Google Sans Flex', 'GoogleSansFlex-OFL'), ('JetBrains Mono Nerd Font', 'JetBrainsMono-OFL')]) {
      yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString('assets/fonts/$file.txt'));
    }
  });
  runApp(const HyprLinkApp());
}

/// Transparent system bars with icons that stand out from the page behind them.
SystemUiOverlayStyle systemBars(bool dark) => SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    );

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
    HyprTheme.paletteNotifier.addListener(_rememberPalette);
    Future.wait([SessionStore.load(), Native.secureGet(_paletteKey)]).then((loaded) {
      final session = loaded[0]! as StoredSession;
      if (!mounted) return;
      try {
        HyprTheme.applyServerPalette(Map<String, dynamic>.from(jsonDecode(loaded[1] as String? ?? '{}') as Map));
      } on FormatException {
        // Unreadable: the PC sends the colours again soon.
      }
      setState(() {
        _api = HyprApiClient(session);
        _signedIn = session.token.isNotEmpty && session.certPin.isNotEmpty;
      });
    });
  }

  @override
  void dispose() {
    HyprTheme.paletteNotifier.removeListener(_rememberPalette);
    super.dispose();
  }

  /// The colours of the last time, so the app does not start in others and then change.
  static const _paletteKey = 'palette';

  void _rememberPalette() => Native.secureSet(_paletteKey, jsonEncode(HyprTheme.paletteNotifier.value.toJson()));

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
          // Rows and buttons grow with the text size of the phone, but only as far as they can.
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemBars(palette.isDark),
            child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
          ),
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
