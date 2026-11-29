import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

/// Applies the Anta font to every style in [base].
///
/// google_fonts 9 returns a `material_ui` TextTheme, which is a different type
/// from Flutter's TextTheme. Building the Flutter TextTheme from
/// [GoogleFonts.anta] keeps the app on Flutter's Material types.
TextTheme antaTextTheme(TextTheme base) {
  // Anta is a display face with a narrow glyph set (no U+2011, many symbols).
  // Fall back to system UI fonts so missing chars don't render as tofu boxes.
  TextStyle? anta(TextStyle? style) {
    if (style == null) return null;
    return GoogleFonts.anta(textStyle: style).copyWith(
      fontFamilyFallback: const [
        'Noto Sans',
        'Noto Sans CJK JP',
        'Noto Sans CJK KR',
        'Noto Sans CJK SC',
        'Noto Sans CJK TC',
        'Noto Sans CJK',
        'DejaVu Sans',
        'sans-serif',
      ],
    );
  }

  return TextTheme(
    displayLarge: anta(base.displayLarge),
    displayMedium: anta(base.displayMedium),
    displaySmall: anta(base.displaySmall),
    headlineLarge: anta(base.headlineLarge),
    headlineMedium: anta(base.headlineMedium),
    headlineSmall: anta(base.headlineSmall),
    titleLarge: anta(base.titleLarge),
    titleMedium: anta(base.titleMedium),
    titleSmall: anta(base.titleSmall),
    bodyLarge: anta(base.bodyLarge),
    bodyMedium: anta(base.bodyMedium),
    bodySmall: anta(base.bodySmall),
    labelLarge: anta(base.labelLarge),
    labelMedium: anta(base.labelMedium),
    labelSmall: anta(base.labelSmall),
  );
}
