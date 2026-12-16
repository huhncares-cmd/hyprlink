import 'package:flutter/material.dart';

/// Dynamic Material You / Graphite palette synced live from the desktop bar
/// (`~/.config/quickshell/palette.json` via `GET /api/v1/theme`).
class HyprPalette {
  final String mode;
  final Color bgBase;
  final Color bgSurface;
  final Color bgElevated;
  final Color bgHover;
  final Color bgActive;
  final Color borderSubtle;
  final Color borderFocus;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color accentCyan;
  final Color success;
  final Color warning;
  final Color danger;

  const HyprPalette({
    this.mode = 'default',
    this.bgBase = const Color(0xFF101216),
    this.bgSurface = const Color(0xFF191D24),
    this.bgElevated = const Color(0xFF222731),
    this.bgHover = const Color(0xFF2B3240),
    this.bgActive = const Color(0xFF343C4D),
    this.borderSubtle = const Color(0xFF2B3240),
    this.borderFocus = const Color(0xFF414B5F),
    this.textPrimary = const Color(0xFFF2F4F8),
    this.textSecondary = const Color(0xFFC4CAD6),
    this.textMuted = const Color(0xFF858E9E),
    this.accent = const Color(0xFF7AA2F7),
    this.accentSoft = const Color(0xFF233252),
    this.accentCyan = const Color(0xFF7DCFFF),
    this.success = const Color(0xFF73DACA),
    this.warning = const Color(0xFFE0AF68),
    this.danger = const Color(0xFFF7768E),
  });

  static Color _parseHex(dynamic raw, Color fallback) {
    if (raw is! String) return fallback;
    var s = raw.trim().replaceFirst('#', '');
    if (s.length == 6) {
      s = 'FF$s';
    }
    final val = int.tryParse(s, radix: 16);
    return val != null ? Color(val) : fallback;
  }

  factory HyprPalette.fromJson(Map<String, dynamic> j) {
    const def = HyprPalette();
    return HyprPalette(
      mode: (j['mode'] ?? def.mode).toString(),
      bgBase: _parseHex(j['bgBase'], def.bgBase),
      bgSurface: _parseHex(j['bgSurface'], def.bgSurface),
      bgElevated: _parseHex(j['bgElevated'], def.bgElevated),
      bgHover: _parseHex(j['bgHover'], def.bgHover),
      bgActive: _parseHex(j['bgActive'], def.bgActive),
      borderSubtle: _parseHex(j['borderSubtle'], def.borderSubtle),
      borderFocus: _parseHex(j['borderFocus'], def.borderFocus),
      textPrimary: _parseHex(j['textPrimary'], def.textPrimary),
      textSecondary: _parseHex(j['textSecondary'], def.textSecondary),
      textMuted: _parseHex(j['textMuted'], def.textMuted),
      accent: _parseHex(j['accent'], def.accent),
      accentSoft: _parseHex(j['accentSoft'], def.accentSoft),
      accentCyan: _parseHex(j['accentCyan'], def.accentCyan),
      success: _parseHex(j['success'], def.success),
      warning: _parseHex(j['warning'], def.warning),
      danger: _parseHex(j['danger'], def.danger),
    );
  }
}

class HyprTheme {
  HyprTheme._();

  static final ValueNotifier<HyprPalette> paletteNotifier =
      ValueNotifier<HyprPalette>(const HyprPalette());

  static HyprPalette get p => paletteNotifier.value;

  static void applyServerPalette(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return;
    paletteNotifier.value = HyprPalette.fromJson(json);
  }

  static Color get bgBase => p.bgBase;
  static Color get bgSurface => p.bgSurface;
  static Color get bgElevated => p.bgElevated;
  static Color get bgHover => p.bgHover;
  static Color get bgActive => p.bgActive;
  static Color get borderSubtle => p.borderSubtle;
  static Color get borderFocus => p.borderFocus;

  static Color get textPrimary => p.textPrimary;
  static Color get textSecondary => p.textSecondary;
  static Color get textMuted => p.textMuted;

  static Color get accent => p.accent;
  static Color get accentSoft => p.accentSoft;
  static Color get accentCyan => p.accentCyan;
  static Color get success => p.success;
  static Color get warning => p.warning;
  static Color get danger => p.danger;

  static const int defaultPort = 8765;

  static const Map<String, String> providerLabels = {
    'openai_oauth': 'ChatGPT',
    'openai_api': 'OpenAI',
    'gemini_api': 'Gemini',
    'custom': 'Custom API',
  };

  static ThemeData buildTheme([HyprPalette? customPalette]) {
    final pal = customPalette ?? p;
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: pal.bgBase,
      primaryColor: pal.accent,
      colorScheme: ColorScheme.dark(
        primary: pal.accent,
        primaryContainer: pal.accentSoft,
        secondary: pal.accentCyan,
        secondaryContainer: pal.bgElevated,
        surface: pal.bgSurface,
        surfaceContainerHighest: pal.bgElevated,
        error: pal.danger,
        onPrimary: pal.bgBase,
        onPrimaryContainer: pal.textPrimary,
        onSecondary: pal.bgBase,
        // Without this ColorScheme.dark falls back to onSecondary (bgBase): selected chips
        // (secondaryContainer = bgElevated) rendered dark text on a dark background.
        onSecondaryContainer: pal.textPrimary,
        onSurface: pal.textPrimary,
        onError: pal.bgBase,
        outline: pal.borderSubtle,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: pal.bgSurface,
        foregroundColor: pal.textPrimary,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: pal.bgSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: pal.bgBase,
        indicatorColor: pal.bgElevated,
        surfaceTintColor: Colors.transparent,
        height: 64,
        labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12, color: pal.textSecondary)),
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? pal.textPrimary : pal.textMuted),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: pal.accent,
          foregroundColor: pal.bgBase,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pal.textPrimary,
          side: BorderSide.none,
          backgroundColor: pal.bgElevated,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      chipTheme: ChipThemeData(
        color: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) ? Color.alphaBlend(pal.accent.withValues(alpha: 0.32), pal.bgElevated) : pal.bgElevated,
        ),
        checkmarkColor: pal.textPrimary,
        side: BorderSide(color: pal.borderSubtle),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: pal.textSecondary,
        textColor: pal.textPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: pal.bgSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      ),
      dialogTheme: DialogThemeData(backgroundColor: pal.bgSurface, surfaceTintColor: Colors.transparent),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: pal.bgElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        hintStyle: TextStyle(color: pal.textMuted, fontSize: 13),
        labelStyle: TextStyle(color: pal.textSecondary, fontSize: 13),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: pal.accent, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: pal.danger, width: 1),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? pal.bgBase : pal.textMuted),
        trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? pal.accent : pal.bgElevated),
        trackOutlineColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? pal.accent : pal.borderFocus),
        thumbIcon: WidgetStateProperty.resolveWith((st) =>
            st.contains(WidgetState.selected) ? Icon(Icons.check_rounded, size: 14, color: pal.accent) : null),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: pal.accent,
        inactiveTrackColor: pal.bgElevated,
        thumbColor: pal.accent,
        overlayColor: pal.accent.withValues(alpha: 0.14),
        trackHeight: 5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        // ignore: deprecated_member_use
        year2023: false,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: pal.accent, linearTrackColor: pal.bgElevated, circularTrackColor: Colors.transparent),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: pal.textSecondary)),
      popupMenuTheme: PopupMenuThemeData(
        color: pal.bgElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerColor: pal.borderSubtle,
      snackBarTheme: SnackBarThemeData(
        backgroundColor: pal.bgElevated,
        contentTextStyle: TextStyle(color: pal.textPrimary, fontSize: 13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
