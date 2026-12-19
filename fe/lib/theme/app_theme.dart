import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Centralized color tokens for BRIN DeepCT-AI v1.0 (Fresh Deep Ocean Navy +
/// Scientific Teal + Cool Porcelain + BRIN Crimson badge accent).
class AppColors {
  AppColors._();

  static const Color navyPrimary = Color(0xFF0F294D);
  static const Color navySurface = Color(0xFF173A69);
  static const Color navySoft = Color(0xFFEBF2FA);
  static const Color tealAccent = Color(0xFF0D9488);
  static const Color tealSoft = Color(0xFFEEFBF9);
  static const Color crimsonAccent = Color(0xFFDC2626);
  static const Color crimsonSoft = Color(0xFFFEF2F2);
  static const Color crimsonDark = Color(0xFF991B1B);

  static const Color canvasLight = Color(0xFFF4F7FB);
  static const Color surfaceCard = Color(0xFFFFFFFF);
  static const Color viewerDark = Color(0xFF0E1B2E);
  static const Color viewerSurface = Color(0xFF1A2C47);

  static const Color textPrimary = Color(0xFF0F243D);
  static const Color textMuted = Color(0xFF52657C);

  static const Color statusSuccess = Color(0xFF0D9488);
  static const Color statusSuccessLight = Color(0xFFCCFBF1);
  static const Color statusWarning = Color(0xFFD97706);
  static const Color statusWarningLight = Color(0xFFFEF3C7);
  static const Color statusError = Color(0xFFDC2626);
  static const Color statusErrorLight = Color(0xFFFEE2E2);

  static const Color borderSubtle = Color(0xFFDCE6F0);
  static const Color borderStrong = Color(0xFFCBD7E6);
  static const Color infoAccent = Color(0xFF0284C7);
  static const Color infoLight = Color(0xFFEFF6FF);
}

/// Centralized corner radius tokens.
class AppRadius {
  AppRadius._();

  static const double input = 12.0;
  static const double button = 12.0;
  static const double card = 16.0;
  static const double sheet = 24.0;
  static const double pill = 999.0;

  static const BorderRadius inputBorder = BorderRadius.all(
    Radius.circular(input),
  );
  static const BorderRadius buttonBorder = BorderRadius.all(
    Radius.circular(button),
  );
  static const BorderRadius cardBorder = BorderRadius.all(
    Radius.circular(card),
  );
  static const BorderRadius sheetTopBorder = BorderRadius.vertical(
    top: Radius.circular(sheet),
  );
  static const BorderRadius pillBorder = BorderRadius.all(
    Radius.circular(pill),
  );
}

/// Unified institutional typography using **Urbanist** across all headings,
/// UI controls, metrics, and body copy.
class AppTextStyles {
  AppTextStyles._();

  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  static TextStyle urbanist({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<FontFeature>? fontFeatures,
  }) {
    return GoogleFonts.urbanist(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontFeatures: fontFeatures,
    );
  }

  /// Backward-compatible alias unified to **Urbanist**.
  static TextStyle outfit({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<FontFeature>? fontFeatures,
  }) {
    return urbanist(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontFeatures: fontFeatures,
    );
  }

  /// Backward-compatible alias unified to **Urbanist**.
  static TextStyle avenirNext({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<FontFeature>? fontFeatures,
  }) {
    return urbanist(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontFeatures: fontFeatures,
    );
  }

  static TextStyle metric({
    double fontSize = 26,
    FontWeight fontWeight = FontWeight.w700,
    Color color = AppColors.navyPrimary,
  }) {
    return outfit(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      fontFeatures: tabularFeatures,
      letterSpacing: -0.4,
    );
  }

  static TextStyle tabular({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w600,
    Color color = AppColors.textPrimary,
  }) {
    return outfit(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      fontFeatures: tabularFeatures,
    );
  }

  static TextStyle roleBadge({Color color = Colors.white}) {
    return outfit(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      color: color,
      letterSpacing: 1.0,
    );
  }
}

/// Primary Material 3 theme definition with backward-compatible token aliases
/// so all existing screens inherit the Deep Navy + Crimson visual system.
class AppTheme {
  // Primary Institutional Navy
  static const Color primary = AppColors.navyPrimary;
  static const Color primaryHover = AppColors.navySurface;
  static const Color primaryLight = AppColors.navySoft;
  static const Color primaryDark = Color(0xFF060E24);

  // Crimson Accent (used sparingly for role badges, scan laser, reset links)
  static const Color crimson = AppColors.crimsonAccent;
  static const Color crimsonLight = AppColors.crimsonSoft;
  static const Color viewerDark = AppColors.viewerDark;

  // Neutral Colors
  static const Color background = AppColors.canvasLight;
  static const Color surface = AppColors.surfaceCard;
  static const Color textPrimary = AppColors.textPrimary;
  static const Color textMuted = AppColors.textMuted;
  static const Color border = AppColors.borderSubtle;
  static const Color borderDark = AppColors.borderStrong;

  /// Top status-bar strip rendered beneath Android 15/16 edge-to-edge clock &
  /// battery icons. Uses Deep Navy so wave headers blend cleanly from the top.
  static const Color systemBar = AppColors.navyPrimary;

  // Semantic Colors
  static const Color success = AppColors.statusSuccess;
  static const Color successLight = AppColors.statusSuccessLight;
  static const Color error = AppColors.statusError;
  static const Color errorLight = AppColors.statusErrorLight;
  static const Color warning = AppColors.statusWarning;
  static const Color warningLight = AppColors.statusWarningLight;
  static const Color accent = AppColors.infoAccent;
  static const Color accentLight = AppColors.infoLight;

  static TextTheme get textTheme {
    return TextTheme(
      // Display & Headings -> Urbanist
      displayLarge: AppTextStyles.urbanist(
        fontSize: 34,
        fontWeight: FontWeight.w800,
        color: textPrimary,
        letterSpacing: -0.7,
        height: 1.15,
      ),
      displayMedium: AppTextStyles.urbanist(
        fontSize: 28,
        fontWeight: FontWeight.w800,
        color: textPrimary,
        letterSpacing: -0.5,
        height: 1.2,
      ),
      displaySmall: AppTextStyles.urbanist(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: textPrimary,
        letterSpacing: -0.3,
        height: 1.24,
      ),
      headlineLarge: AppTextStyles.urbanist(
        fontSize: 21,
        fontWeight: FontWeight.w700,
        color: textPrimary,
        letterSpacing: -0.2,
      ),
      headlineMedium: AppTextStyles.urbanist(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: textPrimary,
      ),
      headlineSmall: AppTextStyles.urbanist(
        fontSize: 16.5,
        fontWeight: FontWeight.w700,
        color: textPrimary,
      ),

      // UI Titles & Controls -> Outfit
      titleLarge: AppTextStyles.outfit(
        fontSize: 17.5,
        fontWeight: FontWeight.w700,
        color: textPrimary,
      ),
      titleMedium: AppTextStyles.outfit(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),
      titleSmall: AppTextStyles.outfit(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),

      // Reading & Descriptions -> Avenir Next (with geometric Outfit/Urbanist fallback)
      bodyLarge: AppTextStyles.avenirNext(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: textPrimary,
        height: 1.55,
      ),
      bodyMedium: AppTextStyles.avenirNext(
        fontSize: 14.5,
        fontWeight: FontWeight.w400,
        color: textPrimary,
        height: 1.5,
      ),
      bodySmall: AppTextStyles.avenirNext(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        color: textMuted,
        height: 1.45,
      ),

      // Labels, Chips & Buttons -> Outfit
      labelLarge: AppTextStyles.outfit(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),
      labelMedium: AppTextStyles.outfit(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: textMuted,
        letterSpacing: 0.5,
      ),
      labelSmall: AppTextStyles.outfit(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: textMuted,
      ),
    );
  }

  static ThemeData get lightTheme {
    final baseText = textTheme;

    return ThemeData(
      useMaterial3: true,
      primaryColor: primary,
      scaffoldBackgroundColor: background,
      colorScheme: const ColorScheme.light(
        primary: AppColors.navyPrimary,
        onPrimary: Colors.white,
        primaryContainer: AppColors.navySoft,
        onPrimaryContainer: AppColors.navyPrimary,
        secondary: AppColors.tealAccent,
        onSecondary: Colors.white,
        secondaryContainer: AppColors.tealSoft,
        onSecondaryContainer: AppColors.navyPrimary,
        surface: AppColors.surfaceCard,
        onSurface: AppColors.textPrimary,
        surfaceContainerHighest: AppColors.canvasLight,
        outline: AppColors.borderSubtle,
        error: AppColors.statusError,
        onError: Colors.white,
      ),
      textTheme: baseText,

      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.navyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: AppTextStyles.urbanist(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.navyPrimary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.borderStrong,
          disabledForegroundColor: AppColors.textMuted,
          shape: const RoundedRectangleBorder(
            borderRadius: AppRadius.buttonBorder,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          textStyle: AppTextStyles.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
          elevation: 0,
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.navyPrimary,
          foregroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
            borderRadius: AppRadius.buttonBorder,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          textStyle: AppTextStyles.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navyPrimary,
          side: const BorderSide(color: AppColors.borderStrong, width: 1.2),
          shape: const RoundedRectangleBorder(
            borderRadius: AppRadius.buttonBorder,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: AppTextStyles.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.navyPrimary,
          shape: const RoundedRectangleBorder(
            borderRadius: AppRadius.buttonBorder,
          ),
          textStyle: AppTextStyles.outfit(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceCard,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: const OutlineInputBorder(
          borderRadius: AppRadius.inputBorder,
          borderSide: BorderSide(color: AppColors.borderSubtle, width: 1.2),
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: AppRadius.inputBorder,
          borderSide: BorderSide(color: AppColors.borderStrong, width: 1.1),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: AppRadius.inputBorder,
          borderSide: BorderSide(color: AppColors.navyPrimary, width: 1.8),
        ),
        errorBorder: const OutlineInputBorder(
          borderRadius: AppRadius.inputBorder,
          borderSide: BorderSide(color: AppColors.statusError, width: 1.6),
        ),
        focusedErrorBorder: const OutlineInputBorder(
          borderRadius: AppRadius.inputBorder,
          borderSide: BorderSide(color: AppColors.statusError, width: 1.8),
        ),
        labelStyle: AppTextStyles.outfit(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textMuted,
        ),
        hintStyle: AppTextStyles.avenirNext(
          fontSize: 13.5,
          color: AppColors.textMuted,
        ),
      ),

      cardTheme: const CardThemeData(
        color: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.cardBorder,
          side: BorderSide(color: AppColors.borderSubtle, width: 1),
        ),
      ),

      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardBorder),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetTopBorder),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.navyPrimary,
        contentTextStyle: AppTextStyles.avenirNext(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Colors.white,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: AppRadius.inputBorder,
        ),
      ),

      dividerTheme: const DividerThemeData(
        color: AppColors.borderSubtle,
        thickness: 1,
        space: 1,
      ),

      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.navyPrimary,
        linearTrackColor: AppColors.borderSubtle,
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return AppColors.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.statusSuccess;
          }
          return AppColors.borderSubtle;
        }),
      ),
    );
  }
}
