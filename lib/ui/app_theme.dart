import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

import '../core/profile/profile_store.dart';

extension PaletteColors on AppPalette {
  // At most two schemes per preset. The device scheme may change at runtime.
  static final _schemes = <(AppPalette, Brightness), ColorScheme>{};

  ColorScheme colors(Brightness brightness, {ColorScheme? device}) {
    if (this == AppPalette.system && device != null) return device.harmonized();
    final preset = this == AppPalette.system ? AppPalette.indigo : this;
    return _schemes.putIfAbsent((preset, brightness), () => preset._build(brightness));
  }

  ColorScheme _build(Brightness brightness) {
    final seed = switch (this) {
      AppPalette.system || AppPalette.indigo => 0xff4c5fd5,
      AppPalette.ocean => 0xff0076b2,
      AppPalette.mint => 0xff007461,
      AppPalette.amber => 0xffca7400,
      AppPalette.rose => 0xffb72b59,
    };
    final scheme = ColorScheme.fromSeed(seedColor: Color(seed), brightness: brightness);
    if (this != AppPalette.mint) return scheme;
    return brightness == Brightness.light
        ? scheme.copyWith(tertiary: const Color(0xff694b9d))
        : scheme.copyWith(
            primary: const Color(0xff74e1c1),
            onPrimary: const Color(0xff00382f),
            surface: const Color(0xff0c1716),
            surfaceContainerLow: const Color(0xff11211f),
            surfaceContainer: const Color(0xff192b28),
            primaryContainer: const Color(0xff194b41),
            onPrimaryContainer: const Color(0xffa5f6db),
            tertiary: const Color(0xffc2b1ff),
          );
  }
}

/// Whether the device offers colors of its own (Android 12 and later). Without
/// them the "device" palette would only be Indigo under another name.
class DeviceColors extends ThemeExtension<DeviceColors> {
  const DeviceColors({required this.available});
  final bool available;

  static bool of(BuildContext context) =>
      Theme.of(context).extension<DeviceColors>()?.available ?? false;

  @override
  DeviceColors copyWith({bool? available}) => DeviceColors(available: available ?? this.available);

  @override
  DeviceColors lerp(DeviceColors? other, double t) => t < .5 || other == null ? this : other;
}

ThemeData trefoilTheme(AppPalette palette, Brightness brightness, {ColorScheme? device}) {
  final scheme = palette.colors(brightness, device: device);
  return ThemeData(
    extensions: [DeviceColors(available: device != null)],
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: scheme.surfaceTint,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
    ),
    listTileTheme: const ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
    ),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
  );
}
