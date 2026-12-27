import 'package:flutter/material.dart';

/// The colors of the app that Material has no name for. Read them with
/// `FlowColors.of(context)`.
@immutable
class FlowColors extends ThemeExtension<FlowColors> {
  const FlowColors({
    required this.bar,
    required this.card,
    required this.cardBorder,
    required this.controlBorder,
    required this.muted,
    required this.accent,
    required this.selected,
    required this.onSelected,
    required this.live,
    required this.logoPlate,
  });

  /// Sidebar, header and bottom navigation.
  final Color bar;
  final Color card;
  final Color cardBorder;

  /// Outline of things that can be pressed: filters, secondary buttons.
  final Color controlBorder;

  /// Secondary text. At least 4.5:1 on [bar], [card] and the page.
  final Color muted;

  /// Accent for text, icons and thin lines.
  final Color accent;

  /// Fill of the selected row, filter or card, and what is written on it.
  final Color selected;
  final Color onSelected;

  /// "Started 4:05 PM".
  final Color live;

  /// Behind channel logos, which may be white or black.
  final Color logoPlate;

  static const dark = FlowColors(
    bar: Color(0xFF161616),
    card: Color(0xFF1E1E1E),
    cardBorder: Color(0xFF2E2E2E),
    controlBorder: Color(0xFF4A4A4A),
    muted: Color(0xFFA3A3A3),
    accent: Color(0xFF818CF8),
    selected: Color(0xFF2E2F4A),
    onSelected: Color(0xFFE0E7FF),
    live: Color(0xFF4ADE80),
    logoPlate: Color(0xFF2A2A2A),
  );

  static const light = FlowColors(
    bar: Color(0xFFFFFFFF),
    card: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFDEDEE3),
    controlBorder: Color(0xFFB4B4BD),
    muted: Color(0xFF5C5C66),
    accent: Color(0xFF4F46E5),
    selected: Color(0xFFE4E6FB),
    onSelected: Color(0xFF312E81),
    live: Color(0xFF15803D),
    logoPlate: Color(0xFF3F3F46),
  );

  static FlowColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<FlowColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  FlowColors copyWith() => this;

  @override
  FlowColors lerp(FlowColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return FlowColors(
      bar: mix(bar, other.bar),
      card: mix(card, other.card),
      cardBorder: mix(cardBorder, other.cardBorder),
      controlBorder: mix(controlBorder, other.controlBorder),
      muted: mix(muted, other.muted),
      accent: mix(accent, other.accent),
      selected: mix(selected, other.selected),
      onSelected: mix(onSelected, other.onSelected),
      live: mix(live, other.live),
      logoPlate: mix(logoPlate, other.logoPlate),
    );
  }
}
