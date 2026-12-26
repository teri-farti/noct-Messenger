import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

enum NoctMode {
  dark('Noct Dark'),
  black('AMOLED Pitch Black'),
  light('Daylight Light');

  const NoctMode(this.label);
  final String label;
}

class Appearance extends Notifier<NoctMode> {
  @override
  NoctMode build() => NoctMode.dark;
  void select(NoctMode mode) => state = mode;
}

final appearanceProvider = NotifierProvider<Appearance, NoctMode>(
  Appearance.new,
);

enum LayoutSize {
  mobile,
  tablet,
  desktop;

  static LayoutSize of(double width) => width < 720
      ? mobile
      : width < 1080
      ? tablet
      : desktop;
}

abstract final class Space {
  static const xs = 4.0, sm = 8.0, md = 16.0, lg = 24.0, xl = 32.0;
  static const page = EdgeInsets.all(lg);
  static const gap = SizedBox(height: md);
}

abstract final class NoctTheme {
  static final _themes = {
    for (final mode in NoctMode.values) mode: _build(mode),
  };
  static ThemeData of(NoctMode mode) => _themes[mode]!;

  static ThemeData _build(NoctMode mode) {
    final light = mode == NoctMode.light;
    final canvas = switch (mode) {
      NoctMode.dark => const Color(0xff0c0f19),
      NoctMode.black => Colors.black,
      NoctMode.light => const Color(0xfff6f7fc),
    };
    final c = ColorScheme.fromSeed(
      seedColor: const Color(0xff666bdf),
      brightness: light ? Brightness.light : Brightness.dark,
      surface: canvas,
      surfaceContainerLow: light
          ? Colors.white
          : mode == NoctMode.black
          ? const Color(0xff090909)
          : const Color(0xff131827),
      surfaceContainer: light
          ? const Color(0xffeceff9)
          : const Color(0xff1c2234),
      surfaceContainerHigh: light
          ? const Color(0xffe6e9f4)
          : const Color(0xff242b3f),
      primary: light ? const Color(0xff454bb7) : const Color(0xffabb2ff),
      primaryContainer: light
          ? const Color(0xffdde1ff)
          : const Color(0xff343c7b),
      secondary: light ? const Color(0xff006b65) : const Color(0xff71dfd1),
    );
    final base = ThemeData(useMaterial3: true, colorScheme: c);
    final text = base.textTheme;
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );
    return base.copyWith(
      scaffoldBackgroundColor: canvas,
      dividerColor: c.outlineVariant.withValues(alpha: .42),
      appBarTheme: AppBarThemeData(
        backgroundColor: canvas,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      textTheme: text.copyWith(
        displaySmall: text.displaySmall!.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.3,
        ),
        headlineSmall: text.headlineSmall!.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -.7,
        ),
        titleMedium: text.titleMedium!.copyWith(fontWeight: FontWeight.w600),
        bodyLarge: text.bodyLarge!.copyWith(height: 1.4),
        labelSmall: text.labelSmall!.copyWith(letterSpacing: .5),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: c.surfaceContainer,
        border: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(color: c.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(56, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }
}
