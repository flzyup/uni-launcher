import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// sRGB luma (0..1) of a colour, in the same terms as the levels below.
double srgbLuma(Color color) =>
    .2126 * color.r + .7152 * color.g + .0722 * color.b;

/// Tiny brightness grid of a wallpaper: one value per pixel of a thumbnail
/// decode. Glass that cannot sample its backdrop reads the tiles under its
/// own rect to learn how bright the photo is there.
class WallpaperBrightness {
  final int columns, rows;
  final Float32List levels;
  const WallpaperBrightness(this.columns, this.rows, this.levels);

  /// High percentile of the tiles under [tiles] (a rect in tile units). A
  /// percentile instead of the maximum keeps a single bright star from
  /// dimming a whole card, while an area large enough to sit under text
  /// still counts.
  ///
  /// [percentile] is 0..1 on the sorted samples. Glass uses the bright end
  /// (0.9). Ink uses the middle (0.5): the snow-mountain dock's left shore
  /// is dark rock (median ≈ 0.18) with a few bright highlights, and the
  /// bright end of that patch (≈ 0.38) must still count as a dark backdrop.
  double level(Rect tiles, {double percentile = .9}) {
    final left = tiles.left.floor().clamp(0, columns - 1);
    final top = tiles.top.floor().clamp(0, rows - 1);
    final right = tiles.right.ceil().clamp(left + 1, columns);
    final bottom = tiles.bottom.ceil().clamp(top + 1, rows);
    final sample = <double>[
      for (var y = top; y < bottom; y++)
        for (var x = left; x < right; x++) levels[y * columns + x]
    ]..sort();
    final q = percentile.clamp(0.0, 1.0);
    return sample[(sample.length * q).ceil().clamp(1, sample.length) - 1];
  }
}

final Map<String, Future<WallpaperBrightness?>> _loading = {};

/// Synthetic vertical luminance profile for procedural dynamic wallpapers.
/// Avoids any bitmap readback while giving glass surfaces and [WallpaperInk]
/// accurate per-region brightness immediately on first frame.
WallpaperBrightness? dynamicWallpaperBrightness(String id) {
  final List<double>? profile;
  switch (id) {
    case 'live_solaris':
      profile = const [0.04, 0.08, 0.16, 0.22, 0.14, 0.06, 0.04, 0.03];
    case 'live_horizon':
      profile = const [0.05, 0.09, 0.16, 0.22, 0.20, 0.14, 0.08, 0.05];
    case 'live_prism_tide':
      profile = const [0.86, 0.88, 0.90, 0.88, 0.86, 0.84, 0.82, 0.80];
    case 'live_aurora':
      profile = const [0.05, 0.14, 0.24, 0.28, 0.20, 0.10, 0.06, 0.08];
    case 'live_alpine':
      profile = const [0.82, 0.88, 0.90, 0.84, 0.72, 0.56, 0.42, 0.30];
    case 'live_prism':
      profile = const [0.88, 0.86, 0.84, 0.82, 0.84, 0.82, 0.80, 0.82];
    case 'live_starrails':
      profile = const [0.04, 0.06, 0.08, 0.10, 0.12, 0.14, 0.16, 0.08];
    case 'live_velvet':
      profile = const [0.05, 0.10, 0.14, 0.16, 0.14, 0.12, 0.09, 0.06];
    default:
      profile = null;
  }
  if (profile == null) return null;
  return WallpaperBrightness(1, profile.length, Float32List.fromList(profile));
}

/// Decodes the photo once at thumbnail size. Every glass surface reuses the
/// result for as long as the wallpaper is shown.
Future<WallpaperBrightness?> loadWallpaperBrightness(
    {String? asset, String? path, int columns = 48}) {
  return _loading.putIfAbsent('$asset|$path', () async {
    try {
      final data = asset != null
          ? await rootBundle.load(asset)
          : await File(path!).readAsBytes();
      final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          targetWidth: columns);
      final image = (await codec.getNextFrame()).image;
      try {
        final bytes = await image.toByteData();
        if (bytes == null) return null;
        final width = image.width, height = image.height;
        final levels = Float32List(width * height);
        for (var i = 0; i < levels.length; i++) {
          levels[i] = (0.2126 * bytes.getUint8(i * 4) +
                  0.7152 * bytes.getUint8(i * 4 + 1) +
                  0.0722 * bytes.getUint8(i * 4 + 2)) /
              255;
        }
        return WallpaperBrightness(width, height, levels);
      } finally {
        image.dispose();
        codec.dispose();
      }
    } catch (_) {
      // An unreadable photo simply leaves the glass on its safe fallback.
      return null;
    }
  });
}

/// Published by `SceneBackground` so the glass above it can ask how bright
/// the wallpaper is at its own position.
class WallpaperBrightnessScope extends InheritedWidget {
  final WallpaperBrightness? brightness;

  /// A photo wallpaper is active. Until its grid is decoded the backdrop is
  /// unknown and glass must assume the worst case for its ink.
  final bool photo;

  /// Theme canvas colour, used when there is no photo to measure.
  final Color canvas;
  final GlobalKey sceneKey;

  /// True when SceneBackground has painted an opaque/heavy dark backdrop
  /// (e.g. Nocturne's forced dark overlay in Settings) over the wallpaper.
  final bool darkOverlay;
  const WallpaperBrightnessScope(
      {super.key,
      required this.brightness,
      required this.photo,
      required this.canvas,
      required this.sceneKey,
      this.darkOverlay = false,
      required super.child});

  static WallpaperBrightnessScope? of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<WallpaperBrightnessScope>();

  @override
  bool updateShouldNotify(WallpaperBrightnessScope oldWidget) =>
      brightness != oldWidget.brightness ||
      photo != oldWidget.photo ||
      canvas != oldWidget.canvas ||
      darkOverlay != oldWidget.darkOverlay;

  /// Median luma at or below this needs light ink. The snow-mountain nav
  /// cluster sits on dark shore (median ≈ 0.18). The lake and the right
  /// shore sit higher (≈ 0.43–0.57) and keep dark ink.
  static const darkBackdropLuma = .40;

  /// Brightness (sRGB luma, 0..1) shown through the glass at [surface]. The
  /// wallpaper is drawn with `BoxFit.cover` into the scene, so the surface's
  /// rect is mapped through the same transform before reading the tiles.
  double levelBehind(RenderBox surface, {required bool lightInk, double percentile = .9}) {
    final grid = brightness;
    final scene = sceneKey.currentContext?.findRenderObject();
    if (grid == null ||
        scene is! RenderBox ||
        !scene.hasSize ||
        !scene.attached ||
        !surface.attached) {
      return photo ? (lightInk ? 1 : 0) : srgbLuma(canvas);
    }
    final origin = surface.localToGlobal(Offset.zero, ancestor: scene);
    final corner = surface.localToGlobal(
        Offset(surface.size.width, surface.size.height),
        ancestor: scene);
    final shown = Rect.fromPoints(origin, corner);
    final width = scene.size.width, height = scene.size.height;
    final scale = math.max(width / grid.columns, height / grid.rows);
    final left = (width - grid.columns * scale) / 2;
    final top = (height - grid.rows * scale) / 2;
    return grid.level(
        Rect.fromLTRB((shown.left - left) / scale, (shown.top - top) / scale,
            (shown.right - left) / scale, (shown.bottom - top) / scale),
        percentile: percentile);
  }
}
