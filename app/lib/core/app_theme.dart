import 'package:flutter/material.dart';

/// 深色交易终端配色。
/// 涨跌遵循 A 股习惯：红涨、绿跌；琥珀金仅作品牌强调，不与涨跌语义冲突。
class AppColors {
  // 品牌强调（琥珀金）
  static const primary = Color(0xFFE9B44C);
  static const brandStrong = Color(0xFFF5C451);
  static const brandSoft = Color(0x1AE9B44C);

  // 涨跌（A 股：红涨绿跌）
  static const up = Color(0xFFF0525B);
  static const down = Color(0xFF2DBD8A);

  // 语义色
  static const warn = Color(0xFFE0A63C);
  static const info = Color(0xFF5B9CF6);

  // 中性层级
  static const ink = Color(0xFFE8EDF5);
  static const inkSoft = Color(0xFFB9C2D0);
  static const muted = Color(0xFF7D8797);
  static const line = Color(0xFF2A313D);
  static const lineStrong = Color(0xFF3A4351);

  // 背景分层
  static const canvas = Color(0xFF0D1117);
  static const surface = Color(0xFF151B24);
  static const surfaceAlt = Color(0xFF1B2330);
  static const surfaceHover = Color(0xFF212B3A);
}

class AppTheme {
  /// 等宽数字：让表格与指标里的数字纵向对齐。
  static const TextStyle number = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static ThemeData get dark {
    final scheme = ColorScheme.dark(
      primary: AppColors.primary,
      onPrimary: const Color(0xFF14161C),
      primaryContainer: AppColors.brandSoft,
      onPrimaryContainer: AppColors.brandStrong,
      secondary: AppColors.info,
      onSecondary: Colors.white,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.inkSoft,
      outline: AppColors.lineStrong,
      outlineVariant: AppColors.line,
      error: AppColors.up,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.canvas,
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppColors.line),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceAlt,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.lineStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.lineStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
        labelStyle: const TextStyle(color: AppColors.muted, fontSize: 12),
        hintStyle: const TextStyle(color: AppColors.muted),
        helperStyle: const TextStyle(color: AppColors.muted),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: AppColors.lineStrong,
          disabledForegroundColor: AppColors.muted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: AppColors.ink,
        titleTextStyle: const TextStyle(
            color: AppColors.ink, fontSize: 16, fontWeight: FontWeight.w700),
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
            color: AppColors.ink, fontSize: 17, fontWeight: FontWeight.w700),
        contentTextStyle:
            const TextStyle(color: AppColors.inkSoft, fontSize: 13),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: AppColors.lineStrong,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surfaceAlt,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: AppColors.lineStrong),
        ),
        textStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
      ),
      dataTableTheme: DataTableThemeData(
        headingRowColor:
            const WidgetStatePropertyAll(AppColors.surfaceAlt),
        dataRowColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered)) return AppColors.surfaceHover;
          return null;
        }),
        headingTextStyle: const TextStyle(
            color: AppColors.inkSoft, fontSize: 12, fontWeight: FontWeight.w700),
        dataTextStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
        dividerThickness: 1,
        horizontalMargin: 14,
        columnSpacing: 18,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surfaceAlt,
        selectedColor: AppColors.brandSoft,
        checkmarkColor: AppColors.primary,
        side: const BorderSide(color: AppColors.lineStrong),
        labelStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
        secondaryLabelStyle:
            const TextStyle(color: AppColors.primary, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered)
              ? AppColors.muted
              : AppColors.lineStrong,
        ),
        thickness: WidgetStateProperty.all(8),
        radius: const Radius.circular(4),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.surfaceHover,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppColors.lineStrong),
        ),
        textStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surfaceHover,
        contentTextStyle: const TextStyle(color: AppColors.ink, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  /// 兼容旧引用。
  static ThemeData get light => dark;
}
