import 'package:material_ui/material_ui.dart';

import 'tokens.g.dart';

export 'tokens.g.dart';

extension BankTheme on BuildContext {
  /// The design tokens for the current light or dark mode.
  BankColors get colors =>
      Theme.of(this).brightness == Brightness.dark ? BankColors.dark : BankColors.light;

  TextTheme get text => Theme.of(this).textTheme;
}

extension MoneyText on TextStyle {
  /// Digits of equal width, so amounts line up.
  TextStyle get money => copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

ThemeData bankTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? BankColors.dark : BankColors.light;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(BankSize.radius));

  TextStyle style(double size, FontWeight weight, double height) => TextStyle(
    fontFamily: BankType.family,
    fontFamilyFallback: const [BankType.chineseFamily],
    fontSize: size,
    fontWeight: weight,
    height: height,
    letterSpacing: 0,
    color: c.text,
  );

  final small = style(BankType.small, FontWeight.w400, 1.4);
  final body = style(BankType.body, FontWeight.w400, 1.5);
  final bodyStrong = style(BankType.body, FontWeight.w600, 1.5);
  final title = style(BankType.title, FontWeight.w600, 1.3);
  final balance = style(BankType.balance, FontWeight.w700, 1.2);

  // Only the four customer sizes exist: 14, 16, 20, 32.
  final textTheme = TextTheme(
    displayLarge: balance,
    displayMedium: balance,
    displaySmall: balance,
    headlineLarge: balance,
    headlineMedium: title,
    headlineSmall: title,
    titleLarge: title,
    titleMedium: bodyStrong,
    titleSmall: bodyStrong,
    bodyLarge: body,
    bodyMedium: body,
    bodySmall: small,
    labelLarge: bodyStrong,
    labelMedium: small,
    labelSmall: small,
  );

  final buttonStyle = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(BankSize.touchTarget, 52)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
    shape: WidgetStatePropertyAll(shape),
    textStyle: WidgetStatePropertyAll(bodyStrong),
    animationDuration: BankMotion.fast,
  );

  return ThemeData(
    brightness: brightness,
    fontFamily: BankType.family,
    textTheme: textTheme,
    scaffoldBackgroundColor: c.background,
    canvasColor: c.surface,
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    splashFactory: InkSparkle.splashFactory,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primarySubtle,
      onPrimaryContainer: c.primary,
      secondary: c.primary,
      onSecondary: c.onPrimary,
      secondaryContainer: c.primarySubtle,
      onSecondaryContainer: c.primary,
      error: c.error,
      onError: c.onError,
      surface: c.surface,
      onSurface: c.text,
      onSurfaceVariant: c.mutedText,
      outline: c.controlBorder,
      outlineVariant: c.border,
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        side: WidgetStatePropertyAll(BorderSide(color: c.controlBorder)),
        backgroundColor: WidgetStatePropertyAll(c.surface),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: c.surface,
      hintStyle: body.copyWith(color: c.mutedText),
      labelStyle: body.copyWith(color: c.mutedText),
      errorMaxLines: 4,
      helperMaxLines: 4,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(BankSize.radius)),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(color: c.controlBorder),
        borderRadius: BorderRadius.circular(BankSize.radius),
      ),
    ),
    chipTheme: ChipThemeData(
      labelStyle: small.copyWith(color: c.text),
      backgroundColor: c.surface,
      selectedColor: c.primarySubtle,
      checkmarkColor: c.primary,
      side: BorderSide(color: c.controlBorder),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      shape: shape,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
      contentTextStyle: body.copyWith(color: c.background),
      backgroundColor: c.text,
      actionTextColor: c.primarySubtle,
    ),
  );
}
