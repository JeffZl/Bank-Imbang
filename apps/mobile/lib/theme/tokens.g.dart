// Generated from design/tokens.json by `pnpm tokens`. Do not edit.
import 'package:flutter/widgets.dart';

class BankColors {
  const BankColors({
    required this.background,
    required this.surface,
    required this.border,
    required this.controlBorder,
    required this.text,
    required this.mutedText,
    required this.primary,
    required this.onPrimary,
    required this.primarySubtle,
    required this.success,
    required this.successSubtle,
    required this.waiting,
    required this.waitingSubtle,
    required this.error,
    required this.onError,
    required this.errorSubtle,
    required this.codeDark,
    required this.codeLight,
  });

  final Color background;
  final Color surface;
  final Color border;
  final Color controlBorder;
  final Color text;
  final Color mutedText;
  final Color primary;
  final Color onPrimary;
  final Color primarySubtle;
  final Color success;
  final Color successSubtle;
  final Color waiting;
  final Color waitingSubtle;
  final Color error;
  final Color onError;
  final Color errorSubtle;
  final Color codeDark;
  final Color codeLight;

  static const light = BankColors(
    background: Color(0xFFFAF7F2),
    surface: Color(0xFFFFFFFF),
    border: Color(0xFFE6DED6),
    controlBorder: Color(0xFF8C7B83),
    text: Color(0xFF231A1F),
    mutedText: Color(0xFF66575F),
    primary: Color(0xFF5B2145),
    onPrimary: Color(0xFFFFFFFF),
    primarySubtle: Color(0xFFF3E6EE),
    success: Color(0xFF166534),
    successSubtle: Color(0xFFE3F1E7),
    waiting: Color(0xFF92400E),
    waitingSubtle: Color(0xFFFBEFD5),
    error: Color(0xFFB91C1C),
    onError: Color(0xFFFFFFFF),
    errorSubtle: Color(0xFFFBE9E7),
    codeDark: Color(0xFF231A1F),
    codeLight: Color(0xFFFFFFFF),
  );

  static const dark = BankColors(
    background: Color(0xFF171215),
    surface: Color(0xFF211A1E),
    border: Color(0xFF3B3036),
    controlBorder: Color(0xFF86747D),
    text: Color(0xFFF5F0F2),
    mutedText: Color(0xFFB5A6AD),
    primary: Color(0xFFE3A9CB),
    onPrimary: Color(0xFF231A1F),
    primarySubtle: Color(0xFF3D2634),
    success: Color(0xFF86EFAC),
    successSubtle: Color(0xFF16301F),
    waiting: Color(0xFFFCD34D),
    waitingSubtle: Color(0xFF3A2A0C),
    error: Color(0xFFFCA5A5),
    onError: Color(0xFF231A1F),
    errorSubtle: Color(0xFF3F1D1F),
    codeDark: Color(0xFF231A1F),
    codeLight: Color(0xFFFFFFFF),
  );
}

abstract final class BankType {
  static const String family = 'Public Sans';
  static const String chineseFamily = 'Noto Sans SC';
  static const double small = 14;
  static const double body = 16;
  static const double title = 20;
  static const double balance = 32;
}

abstract final class BankSize {
  static const double radius = 12;
  static const double step = 4;
  static const double touchTarget = 44;
  static const double tablet = 768;
  static const double desktop = 1024;
  static const double contentMaxWidth = 960;
}

abstract final class BankMotion {
  static const fast = Duration(milliseconds: 150);
  static const normal = Duration(milliseconds: 200);
}
