import 'package:flutter/material.dart';

/// The one colour the PC sends (`GET /api/v1/status`, `theme.seed`). Phone and PC compute the
/// same Material palette from it, so every colour stays readable whatever the wallpaper is.
@immutable
class HyprPalette {
  static const defaultSeed = Color(0xFF8686DF);

  final Color seed;
  final bool isDark;

  const HyprPalette({this.seed = defaultSeed, this.isDark = true});

  static Color? _parseHex(Object? raw) {
    if (raw is! String || !RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(raw.trim())) return null;
    return Color(int.parse('FF${raw.trim().replaceFirst('#', '')}', radix: 16));
  }

  /// Desktops before 3.0 send no `seed`; their accent colour serves the same purpose.
  factory HyprPalette.fromJson(Map<String, dynamic> j) {
    final base = _parseHex(j['bgBase']);
    return HyprPalette(
      seed: _parseHex(j['seed']) ?? _parseHex(j['accent']) ?? defaultSeed,
      isDark: j['isDark'] is bool ? j['isDark'] as bool : base == null || base.computeLuminance() < 0.4,
    );
  }

  Map<String, dynamic> toJson() => {'seed': '#${(seed.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', 'isDark': isDark};

  ColorScheme get scheme =>
      ColorScheme.fromSeed(seedColor: seed, brightness: isDark ? Brightness.dark : Brightness.light);

  @override
  bool operator ==(Object other) => other is HyprPalette && other.seed == seed && other.isDark == isDark;

  @override
  int get hashCode => Object.hash(seed, isDark);
}

extension HyprColors on BuildContext {
  ColorScheme get c => Theme.of(this).colorScheme;
}

/// Google Sans Flex. [w] is the weight, [round] (0 to 100) rounds the letter ends of big titles.
TextStyle flex(double size, {double w = 400, Color? color, double h = 1.25, double round = 0}) => TextStyle(
      fontFamily: HyprTheme.font,
      fontSize: size,
      height: h,
      letterSpacing: 0,
      color: color,
      fontVariations: [
        FontVariation('wght', w),
        FontVariation('ROND', round),
        FontVariation('opsz', size.clamp(12, 36).toDouble()),
      ],
    );

/// JetBrains Mono for commands, addresses and codes.
TextStyle mono(double size, {Color? color, double h = 1.4, bool bold = false}) => TextStyle(
      fontFamily: HyprTheme.monoFont,
      fontSize: size,
      height: h,
      letterSpacing: 0,
      color: color,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    );

class HyprTheme {
  HyprTheme._();

  static const font = 'GoogleSansFlex';
  static const monoFont = 'JetBrainsMonoNF';
  static const int defaultPort = 8765;

  static const Map<String, String> providerLabels = {
    'openai_oauth': 'ChatGPT',
    'openai_api': 'OpenAI',
    'gemini_api': 'Gemini',
    'custom': 'Custom server',
  };

  static final ValueNotifier<HyprPalette> paletteNotifier = ValueNotifier(const HyprPalette());

  static void applyServerPalette(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return;
    paletteNotifier.value = HyprPalette.fromJson(json);
  }

  static ThemeData buildTheme([HyprPalette? palette]) {
    final c = (palette ?? paletteNotifier.value).scheme;
    final base = ThemeData(colorScheme: c, useMaterial3: true, fontFamily: font);
    TextStyle on(TextStyle? s, {double w = 400}) =>
        flex(s?.fontSize ?? 14, w: w, color: s?.color ?? c.onSurface, h: s?.height ?? 1.25);
    final t = base.textTheme;
    final buttonText = WidgetStatePropertyAll(flex(15, w: 550));
    const pill = WidgetStatePropertyAll<OutlinedBorder>(StadiumBorder());
    const buttonSize = WidgetStatePropertyAll(Size(64, 48));
    return base.copyWith(
      scaffoldBackgroundColor: c.surface,
      splashFactory: InkRipple.splashFactory,
      textTheme: TextTheme(
        displayLarge: on(t.displayLarge),
        displayMedium: on(t.displayMedium),
        displaySmall: on(t.displaySmall),
        headlineLarge: on(t.headlineLarge, w: 600),
        headlineMedium: on(t.headlineMedium, w: 600),
        headlineSmall: on(t.headlineSmall, w: 600),
        titleLarge: on(t.titleLarge, w: 600),
        titleMedium: on(t.titleMedium, w: 550),
        titleSmall: on(t.titleSmall, w: 550),
        bodyLarge: on(t.bodyLarge),
        bodyMedium: on(t.bodyMedium),
        bodySmall: on(t.bodySmall),
        labelLarge: on(t.labelLarge, w: 550),
        labelMedium: on(t.labelMedium, w: 550),
        labelSmall: on(t.labelSmall, w: 550),
      ),
      iconTheme: IconThemeData(color: c.onSurfaceVariant, size: 24),
      filledButtonTheme: FilledButtonThemeData(style: ButtonStyle(textStyle: buttonText, shape: pill, minimumSize: buttonSize)),
      textButtonTheme: TextButtonThemeData(style: ButtonStyle(textStyle: buttonText, shape: pill, minimumSize: buttonSize)),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        thumbIcon: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) ? Icon(Icons.check_rounded, color: c.primary) : null,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 14,
        activeTrackColor: c.primary,
        inactiveTrackColor: c.surfaceContainerHighest,
        thumbColor: c.primary,
        // ignore: deprecated_member_use
        year2023: false,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
        titleTextStyle: flex(22, w: 600, round: 100, color: c.onSurface),
        contentTextStyle: flex(15, h: 1.4, color: c.onSurfaceVariant),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.surfaceContainerHighest,
        elevation: 3,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        menuPadding: const EdgeInsets.symmetric(vertical: 8),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary, circularTrackColor: Colors.transparent),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.inverseSurface,
        actionTextColor: c.inversePrimary,
        contentTextStyle: flex(14.5, w: 450, color: c.onInverseSurface),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        insetPadding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.primary,
        selectionColor: c.primary.withValues(alpha: 0.35),
        selectionHandleColor: c.primary,
      ),
    );
  }
}
