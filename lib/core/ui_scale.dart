import 'package:material_ui/material_ui.dart';

/// Theme extension carrying the active UI adaptive scale factor.
///
/// Unlike wrapping the widget tree in [Transform.scale] (which zooms the frame
/// as a flat matrix and breaks hit-testing, overlays, and pixel alignment),
/// [UiScaleTheme] drives native Flutter typography, control density, icon
/// sizing, spacing, and responsive breakpoints so the UI reflows naturally at
/// full viewport size.
class UiScaleTheme extends ThemeExtension<UiScaleTheme> {
  final double scale;

  const UiScaleTheme({this.scale = 1.0});

  double dp(double value) => value * scale;

  EdgeInsets insetsAll(double value) => EdgeInsets.all(value * scale);

  EdgeInsets insetsSymmetric({double horizontal = 0, double vertical = 0}) =>
      EdgeInsets.symmetric(
        horizontal: horizontal * scale,
        vertical: vertical * scale,
      );

  static double of(BuildContext context) =>
      Theme.of(context).extension<UiScaleTheme>()?.scale ?? 1.0;

  @override
  UiScaleTheme copyWith({double? scale}) =>
      UiScaleTheme(scale: scale ?? this.scale);

  @override
  UiScaleTheme lerp(covariant ThemeExtension<UiScaleTheme>? other, double t) {
    if (other is! UiScaleTheme) return this;
    return UiScaleTheme(scale: scale + (other.scale - scale) * t);
  }
}

/// Maps a custom UI scale factor ([0.75, 2.0]) to Flutter's native
/// [VisualDensity] range ([-4.0, 4.0]).
VisualDensity computeAdaptiveVisualDensity(double uiScale) {
  final delta = ((uiScale - 1.0) * 4.0).clamp(-4.0, 4.0);
  return VisualDensity(horizontal: delta, vertical: delta);
}

/// Computes the combined text scale factor applied via [MediaQuery.textScaler].
double computeEffectiveTextScale({
  required double fontScale,
  required bool autoDpi,
  required double customDpiScale,
}) {
  final uiScale = autoDpi ? 1.0 : customDpiScale;
  return (fontScale * uiScale).clamp(0.65, 2.40);
}

/// Applies adaptive UI scaling to a [ThemeData] without matrix-zooming the
/// root frame.
ThemeData applyAdaptiveUiScale(ThemeData base, double uiScale) {
  final s = uiScale.clamp(0.75, 2.0);
  final density = computeAdaptiveVisualDensity(s);
  final buttonPadding = EdgeInsets.symmetric(
    horizontal: 16 * s,
    vertical: 10 * s,
  );
  final buttonMinSize = Size(64 * s, 40 * s);

  return base.copyWith(
    visualDensity: density,
    iconTheme: base.iconTheme.copyWith(size: 24.0 * s),
    primaryIconTheme: base.primaryIconTheme.copyWith(size: 24.0 * s),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      isDense: s < 0.95,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 12 * s,
        vertical: 14 * s,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: buttonPadding,
        minimumSize: buttonMinSize,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: buttonPadding,
        minimumSize: buttonMinSize,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        padding: buttonPadding,
        minimumSize: buttonMinSize,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
        minimumSize: Size(48 * s, 36 * s),
      ),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10 * s),
      ),
      horizontalTitleGap: 14 * s,
      minVerticalPadding: 6 * s,
    ),
    chipTheme: base.chipTheme.copyWith(
      padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 4 * s),
    ),
    extensions: [
      ...base.extensions.values.where((ext) => ext is! UiScaleTheme),
      UiScaleTheme(scale: s),
    ],
  );
}

/// Lays out [children] horizontally in a [Row] when enough width is available
/// for the current UI scale, and automatically stacks them vertically in a
/// [Column] when the viewport is narrow or scaled up.
class AdaptiveFieldRow extends StatelessWidget {
  final List<Widget> children;
  final List<int>? flexes;
  final double spacing;
  final double minItemWidth;
  final double? availableWidth;
  final CrossAxisAlignment rowCrossAxisAlignment;

  const AdaptiveFieldRow({
    super.key,
    required this.children,
    this.flexes,
    this.spacing = 12,
    this.minItemWidth = 240,
    this.availableWidth,
    this.rowCrossAxisAlignment = CrossAxisAlignment.start,
  });

  Widget _buildForWidth(double width, double scaledSpacing, double requiredWidth) {
    if (width >= requiredWidth) {
      return Row(
        crossAxisAlignment: rowCrossAxisAlignment,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: scaledSpacing),
            Expanded(
              flex: (flexes != null && i < flexes!.length) ? flexes![i] : 1,
              child: children[i],
            ),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(height: scaledSpacing),
          children[i],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (children.length <= 1) {
      return children.isEmpty ? const SizedBox.shrink() : children.first;
    }
    final uiScale = UiScaleTheme.of(context);
    final scaledSpacing = spacing * uiScale.clamp(0.85, 1.5);
    final requiredWidth =
        children.length * (minItemWidth * uiScale.clamp(0.85, 1.6)) +
        scaledSpacing * (children.length - 1);

    if (availableWidth != null) {
      return _buildForWidth(availableWidth!, scaledSpacing, requiredWidth);
    }
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildForWidth(constraints.maxWidth, scaledSpacing, requiredWidth),
    );
  }
}
