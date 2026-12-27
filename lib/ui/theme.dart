import 'package:material_ui/material_ui.dart';

const bg = Color(0xFF0D1015);
const panel = Color(0xFF14181F);
const raised = Color(0xFF1D232C);
const line = Color(0xFF262D38);
const accent = Color(0xFF4FD1B5);
const muted = Color(0xFF96A0AE);

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.dark,
  ).copyWith(primary: accent, surface: bg);
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    dividerColor: line,
    visualDensity: VisualDensity.compact,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: raised,
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
    ),
    // Small handles: the player's sliders also have to fit a small window.
    sliderTheme: const SliderThemeData(
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 11),
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 500),
    ),
  );
}
