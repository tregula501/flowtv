import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'flow_colors.dart';

/// Light theme configuration
class LightTheme {
  LightTheme._();

  static const Color _background = Color(0xFFF5F5F5);
  static const Color _surface = Color(0xFFFFFFFF);
  static const Color _surfaceVariant = Color(0xFFE5E5E5);
  static const Color _onBackground = Color(0xFF171717);
  static const Color _onSurface = Color(0xFF171717);
  static const Color _onSurfaceVariant = Color(0xFF525252);

  static ThemeData get theme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: Color(0xFF4F46E5),
        secondary: AppTheme.secondaryColor,
        error: AppTheme.errorColor,
        surface: _surface,
        surfaceContainerLow: _surface,
        surfaceContainer: _background,
        surfaceContainerHigh: Color(0xFFEDEDF0),
        surfaceContainerHighest: _surfaceVariant,
        secondaryContainer: Color(0xFFE4E6FB),
        onSecondaryContainer: Color(0xFF312E81),
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: _onSurface,
        onSurfaceVariant: _onSurfaceVariant,
        // Left out, these two become pure black.
        outline: Color(0xFFB4B4BD),
        outlineVariant: Color(0xFFDEDEE3),
        onError: Colors.white,
      ),
      dividerColor: const Color(0xFFDEDEE3),
      extensions: const [FlowColors.light],
      scaffoldBackgroundColor: _background,
      appBarTheme: const AppBarTheme(
        backgroundColor: _surface,
        foregroundColor: _onSurface,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: _surface,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        tileColor: Colors.transparent,
        selectedTileColor: AppTheme.primaryColor,
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFDEDEE3),
        thickness: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: _surfaceVariant,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryColor,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: const Color(0xFF4F46E5),
        ),
      ),
      iconTheme: const IconThemeData(
        color: _onSurfaceVariant,
        size: 24,
      ),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.bold,
          color: _onBackground,
        ),
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.bold,
          color: _onBackground,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: _onBackground,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: _onBackground,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          color: _onSurface,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          color: _onSurface,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          color: _onSurfaceVariant,
        ),
      ),
    );
  }
}
