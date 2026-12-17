import 'package:flutter/material.dart';

/// Design tokens and theme for the MMD studio chrome.
///
/// Dark-first Material 3 tuned for a studio/editor workflow: near-black
/// blue-tinted surfaces, hairline borders, compact density, and the cyan
/// accent carried over from the original viewer theme.
abstract final class Studio {
  /// Viewport backdrop behind the 3D scene.
  static const Color viewport = Color(0xFF14171C);

  /// Base app background (behind floating chrome).
  static const Color background = Color(0xFF0B0D11);

  /// Floating panel surface, slightly translucent over the viewport.
  static const Color panel = Color(0xF012151B);

  /// Opaque panel variant used where translucency would hurt legibility.
  static const Color panelSolid = Color(0xFF12151B);

  /// Raised surface inside panels (cards, tiles, chips).
  static const Color elevated = Color(0xFF1C212B);

  /// Hairline border used on panel chrome.
  static const Color hairline = Color(0x1FFFFFFF); // ~12% white

  /// Accent carried over from the original cyan seed color.
  static const Color accent = Color(0xFF22D3EE);

  /// Corner radius for floating chrome.
  static const double radius = 10.0;

  /// Default width of the side panel on wide layouts.
  static const double panelWidth = 336.0;

  /// User-resizable bounds for the side panel.
  static const double minPanelWidth = 280.0;
  static const double maxPanelWidth = 480.0;

  /// Floating chrome decoration derived from the current theme.
  static BoxDecoration decoration(BuildContext context, {Color? color}) {
    final scheme = Theme.of(context).colorScheme;
    return BoxDecoration(
      color: color ?? scheme.surfaceContainerLow.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: hairline),
    );
  }

  /// Solid decoration for the docked side panel host.
  static BoxDecoration panelHostDecoration(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BoxDecoration(
      color: scheme.surfaceContainerLowest.withValues(alpha: 0.96),
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
      border: const Border(left: BorderSide(color: hairline)),
    );
  }
}

/// Builds the studio [ThemeData]: dark M3 with custom blue-tinted surfaces,
/// compact density, and tightened type for panel labels.
ThemeData buildStudioTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  final scheme = base.colorScheme.copyWith(
    primary: const Color(0xFF7DDDF2),
    secondary: Studio.accent,
    surface: Studio.panelSolid,
    surfaceContainerLowest: Studio.background,
    surfaceContainerLow: Studio.panelSolid,
    surfaceContainer: const Color(0xFF161A22),
    surfaceContainerHigh: const Color(0xFF1C212B),
    surfaceContainerHighest: const Color(0xFF232936),
    outlineVariant: const Color(0xFF2A313D),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: Studio.background,
    visualDensity: VisualDensity.compact,
    textTheme: base.textTheme
        .copyWith(
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
          titleSmall: base.textTheme.titleSmall?.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 12.5),
          bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 11.5),
          labelLarge: base.textTheme.labelLarge?.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
          labelSmall: base.textTheme.labelSmall?.copyWith(fontSize: 10.5),
        ),
    cardTheme: base.cardTheme.copyWith(
      color: Studio.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Studio.radius),
        side: const BorderSide(color: Studio.hairline),
      ),
    ),
  );
}