import 'package:material_ui/material_ui.dart';

/// Spacing scale shared by every screen (logical pixels).
abstract final class Space {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Semantic colors for the analytical report layout. Status colors are always
/// paired with an icon and text; color alone never carries meaning.
@immutable
class RetailPulseTokens extends ThemeExtension<RetailPulseTokens> {
  const RetailPulseTokens({
    required this.name,
    required this.paper,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.secondarySeries,
    required this.complete,
    required this.partial,
    required this.missing,
    required this.error,
  });

  final String name;
  final Color paper;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color accent;
  final Color secondarySeries;
  final Color complete;
  final Color partial;
  final Color missing;
  final Color error;

  static const light = RetailPulseTokens(
    name: 'light',
    paper: Color(0xFFFAFAF8),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF212930),
    muted: Color(0xFF5A6470),
    accent: Color(0xFF244F82),
    secondarySeries: Color(0xFF936321),
    complete: Color(0xFF2E6B3F),
    partial: Color(0xFF8A5A00),
    missing: Color(0xFF4F5966),
    error: Color(0xFFA1262B),
  );

  static const dark = RetailPulseTokens(
    name: 'dark',
    paper: Color(0xFF17202A),
    surface: Color(0xFF1F2A36),
    ink: Color(0xFFE9EFF4),
    muted: Color(0xFFAEB8C2),
    accent: Color(0xFF93C2F5),
    secondarySeries: Color(0xFFE2B26B),
    complete: Color(0xFF8FD19E),
    partial: Color(0xFFF2C36B),
    missing: Color(0xFFC3CCD5),
    error: Color(0xFFFFB4AB),
  );

  @override
  RetailPulseTokens copyWith() => this;

  @override
  RetailPulseTokens lerp(RetailPulseTokens? other, double t) => t < 0.5 ? this : (other ?? this);
}

const tabularFigures = [FontFeature.tabularFigures()];

ThemeData buildTheme(RetailPulseTokens tokens, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: tokens.accent,
    onPrimary: tokens.paper,
    secondary: tokens.secondarySeries,
    onSecondary: tokens.paper,
    error: tokens.error,
    onError: tokens.paper,
    surface: tokens.paper,
    onSurface: tokens.ink,
    surfaceContainerHighest: tokens.surface,
    onSurfaceVariant: tokens.muted,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: tokens.paper,
    extensions: [tokens],
    textTheme: base.textTheme.copyWith(
      bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 16, color: tokens.ink),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 16, color: tokens.ink),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontSize: 24, fontWeight: FontWeight.w600),
      displaySmall: base.textTheme.displaySmall?.copyWith(fontFeatures: tabularFigures),
    ),
    cardTheme: CardThemeData(color: tokens.surface, elevation: 0, margin: EdgeInsets.zero),
    materialTapTargetSize: MaterialTapTargetSize.padded,
  );
}

extension TokensOf on BuildContext {
  RetailPulseTokens get tokens => Theme.of(this).extension<RetailPulseTokens>()!;
}
