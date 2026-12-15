import 'package:flutter/material.dart';

/// Colour tokens matching Chapter's design system: ink on warm paper,
/// forest-green actions, and terracotta highlights.
@immutable
class ChapterColors {
  const ChapterColors({
    required this.paper,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceMuted,
    required this.ink,
    required this.inkMuted,
    required this.line,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.highlight,
    required this.onHighlight,
    required this.highlightSoft,
    required this.onHighlightSoft,
    required this.success,
    required this.warning,
    required this.error,
    required this.onError,
    required this.coverPlaceholders,
  });

  /// Fills Chapter's roles from a Material [ColorScheme] generated from a book cover.
  factory ChapterColors.fromScheme(
    ColorScheme scheme, {
    required ChapterColors base,
    bool tinted = false,
  }) {
    Color wash(Color under) =>
        Color.alphaBlend(scheme.primary.withValues(alpha: 0.14), under);
    final surface = tinted
        ? wash(scheme.surfaceContainerLow)
        : scheme.surfaceContainerLow;
    final raised = tinted
        ? wash(scheme.surfaceContainerLowest)
        : scheme.surfaceContainerLowest;
    final card = scheme.brightness == Brightness.dark ? surface : raised;
    return ChapterColors(
      paper: scheme.surface,
      surface: surface,
      surfaceRaised: raised,
      surfaceMuted: tinted
          ? Color.alphaBlend(scheme.onSurface.withValues(alpha: 0.20), card)
          : scheme.surfaceContainerHighest,
      ink: scheme.onSurface,
      inkMuted: scheme.onSurfaceVariant,
      line: scheme.outlineVariant,
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      accentSoft: Color.alphaBlend(
        scheme.primary.withValues(alpha: 0.22),
        card,
      ),
      highlight: scheme.tertiary,
      onHighlight: scheme.onTertiary,
      highlightSoft: scheme.tertiaryContainer,
      onHighlightSoft: scheme.onTertiaryContainer,
      success: scheme.primary,
      warning: base.warning,
      error: scheme.error,
      onError: scheme.onError,
      coverPlaceholders: base.coverPlaceholders,
    );
  }

  final Color paper;
  final Color surface;
  final Color surfaceRaised;
  final Color surfaceMuted;
  final Color ink;
  final Color inkMuted;
  final Color line;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color highlight;
  final Color onHighlight;
  final Color highlightSoft;
  final Color onHighlightSoft;
  final Color success;
  final Color warning;
  final Color error;
  final Color onError;
  final List<Color> coverPlaceholders;

  static const light = ChapterColors(
    paper: Color(0xFFFCF9F8),
    surface: Color(0xFFF6F3F2),
    surfaceRaised: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEAE7E7),
    ink: Color(0xFF1B1C1C),
    inkMuted: Color(0xFF424843),
    line: Color(0xFFC2C8C2),
    accent: Color(0xFF294335),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFCBEAD5),
    highlight: Color(0xFF8D4D35),
    onHighlight: Color(0xFFFFFFFF),
    highlightSoft: Color(0xFFFFDBCF),
    onHighlightSoft: Color(0xFF703720),
    success: Color(0xFF324C3D),
    warning: Color(0xFF8A5A0B),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    coverPlaceholders: [
      Color(0xFFD9E7D0),
      Color(0xFFCBEAD5),
      Color(0xFFFFDBCF),
      Color(0xFFE4E2E1),
      Color(0xFFBDCBB5),
    ],
  );

  static const dark = ChapterColors(
    paper: Color(0xFF131513),
    surface: Color(0xFF1B1E1B),
    surfaceRaised: Color(0xFF2A2D2A),
    surfaceMuted: Color(0xFF353835),
    ink: Color(0xFFE7E4DF),
    inkMuted: Color(0xFFC2C8C2),
    line: Color(0xFF424843),
    accent: Color(0xFFB0CEBA),
    onAccent: Color(0xFF052013),
    accentSoft: Color(0xFF324C3D),
    highlight: Color(0xFFFFB59B),
    onHighlight: Color(0xFF380D00),
    highlightSoft: Color(0xFF703720),
    onHighlightSoft: Color(0xFFFFDBCF),
    success: Color(0xFFB0CEBA),
    warning: Color(0xFFE2B66A),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    coverPlaceholders: [
      Color(0xFF3E4A39),
      Color(0xFF324C3D),
      Color(0xFF703720),
      Color(0xFF353835),
      Color(0xFF4D5948),
    ],
  );
}
