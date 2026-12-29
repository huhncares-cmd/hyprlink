import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/l10n.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/device_key.dart';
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

class _HyprLinkAppState extends State<HyprLinkApp> with WidgetsBindingObserver {
  HyprApiClient? _api;
  bool _signedIn = false;
  String _notice = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Native.loadAllowScreenshots();
    HyprTheme.paletteNotifier.addListener(_rememberPalette);
    Future.wait([SessionStore.load(), Native.secureGet(_paletteKey), SessionStore.others()]).then((loaded) async {
      var session = loaded[0]! as StoredSession;
      final others = loaded[2]! as List<StoredSession>;
      if (!session.paired && others.isNotEmpty) {
        // The app was closed between signing out and going on with another PC.
        await SessionStore.switchTo(others.first, previous: session);
        session = others.first;
      }
      if (!mounted) return;
      try {
        HyprTheme.applyServerPalette(Map<String, dynamic>.from(jsonDecode(loaded[1] as String? ?? '{}') as Map));
      } on FormatException {
        // Unreadable: the PC sends the colours again soon.
      }
      setState(() {
        _api = HyprApiClient(session);
        _signedIn = session.paired;
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HyprTheme.paletteNotifier.removeListener(_rememberPalette);
    super.dispose();
  }

  /// Another language in the Android settings, for the phone or only for HyprLink. The texts do not
  /// depend on an inherited widget, so every widget is built again; pages keep their state.
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (!L10n.update(locales)) return;
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
    setState(() {});
  }

  /// The colours of the last time, so the app does not start in others and then change.
  static const _paletteKey = 'palette';

  void _rememberPalette() => Native.secureSet(_paletteKey, jsonEncode(HyprTheme.paletteNotifier.value.toJson()));

  /// Goes on with [next], a PC that is paired.
  Future<void> _use(HyprApiClient next, {String notice = ''}) async {
    final old = _api;
    if (old == null) return; // already on the way to another one
    old.saves = false;
    setState(() => _api = null);
    // The old page lets go of Android's callbacks before the new one takes them.
    await WidgetsBinding.instance.endOfFrame;
    var previous = old.session;
    for (final pc in [previous, ...await SessionStore.others()]) {
      if (pc.slot == next.session.slot || pc.certPin != next.session.certPin) continue;
      // The same PC was paired once more, so its older keys are of no use.
      await DeviceKey.clear(pc.slot);
      if (pc.slot == previous.slot) previous = StoredSession(slot: pc.slot);
      await SessionStore.remove(pc);
    }
    final stored = await SessionStore.switchTo(next.session, previous: previous);
    if (!mounted) return;
    if (!stored && previous.paired) {
      old.saves = true;
      setState(() {
        _api = old;
        _notice = tr("This phone couldn't save that. Try again.");
      });
      return;
    }
    next.saves = true;
    setState(() {
      _api = next;
      _signedIn = true;
      _notice = notice;
    });
  }

  Future<void> _signedOut() async {
    final others = await SessionStore.others();
    if (!mounted) return;
    if (others.isEmpty) return setState(() => _signedIn = false);
    final next = others.first;
    await _use(HyprApiClient(next, saves: false), notice: tr('Signed out of {old}. Now using {new}.', {'old': _api?.hostname ?? '', 'new': next.hostname}));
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
          locale: Locale(L10n.language),
          supportedLocales: L10n.supported,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: HyprTheme.buildTheme(palette),
          // Rows and buttons grow with the text size of the phone, but only as far as they can.
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemBars(palette.isDark),
            child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
          ),
          home: api == null
              ? const Scaffold()
              : _signedIn
                  ? HomeScreen(api: api, notice: _notice, onLogout: _signedOut, onSwitchPc: _use)
                  : LoginScreen(api: api, onAuthenticated: () => setState(() => _signedIn = true)),
        );
      },
    );
  }
}
