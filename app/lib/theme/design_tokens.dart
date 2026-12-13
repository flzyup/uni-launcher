import 'dart:ui' show AppLifecycleState;

/// Android 9 marks a visible activity `inactive` (instead of `paused`/`hidden`)
/// when an embedded VirtualDisplay map or system overlay owns window focus.
/// Visible widgets and shells must keep running unless hidden/paused/detached.
bool isLifecycleVisible(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    state == AppLifecycleState.inactive;

/// The reviewed artwork is 1920 px wide; the launcher lays out at 1600 units.
/// Keep every design measurement explicit instead of inheriting Material defaults.
abstract final class Design {
  static const canvasWidth = 1600.0;
  static const artworkWidth = 1920.0;
  /// Common control sizes on the 1600-unit design canvas.
  static const controlHeight = 44.0;
  static const compactControlHeight = 40.0;
  static const switchWidth = 46.0;
  static const switchHeight = 26.0;
  static double px(num value) => value * canvasWidth / artworkWidth;

  /// The Nocturne design board (`design/desktop-lynk05.html`) is authored on a
  /// 1600×900 canvas — exactly the launcher canvas on a 1920×1080 unit, so its
  /// measurements are used 1:1 ([dz] = "design zone", no conversion). Classic
  /// and blue-glass keep the 1920-artwork [px] convention.
  static double dz(num value) => value.toDouble();
}
