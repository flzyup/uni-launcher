import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Placement maths for the unified cluster overlay windows (top centered traffic light +
/// bottom pure lyrics card).
///
/// This is the Flutter twin of `ClusterPanelGeometry.java`. Both sides share exact constants so
/// the settings preview and the actual WindowManager windows agree to the pixel.
class ClusterLayout {
  const ClusterLayout._();

  static const double minWidthRatio = 0.2;
  static const double maxWidthRatio = 1.0;

  /// Legacy row pitch constant kept for backward compatibility.
  static const double rowSpacing = 1.62;

  static const int minRows = 1;
  static const int maxRows = 3;

  static const double defaultX = 0.5;
  static const double defaultY = 0.62;
  static const double defaultWidth = 0.94;
  static const int defaultRowsCount = 3;

  /// Safe horizontal margin on each side of the cluster (keeps OEM left/right gauges clear).
  static const double minSafeMargin = 0.12;
  static const double maxSafeMargin = 0.32;
  static const double defaultSafeMargin = 0.25;

  /// Vertical centres for the two independent cluster windows.
  static const double defaultTrafficY = 0.205;
  static const double defaultLyricY = 0.760;

  /// UNI特色屏 content insets that clear the OEM cluster top/bottom toolbars.
  /// Measured on the Lynk 05 1920×720 panel: the status header plus the
  /// secondary OFF/speed row occupy the top band, fuel/READY occupy the
  /// bottom band. Wallpaper stays full-bleed; only non-wallpaper content
  /// uses these insets. Content inside the band should fill it, otherwise
  /// lyrics sit too far below the top bar and leave a large empty gap.
  static const double featureTopSafe = 0.26;
  static const double featureBottomSafe = 0.17;

  /// Insets [child] into the cluster safe band. Callers keep wallpaper outside.
  static Widget insetFeatureContent(Widget child) {
    return LayoutBuilder(builder: (context, box) {
      final height = box.maxHeight.isFinite ? box.maxHeight : 0.0;
      return Padding(
        key: const ValueKey('feature-screen-safe-content'),
        padding: EdgeInsets.only(
          top: height * featureTopSafe,
          bottom: height * featureBottomSafe,
        ),
        child: child,
      );
    });
  }

  /// Text size range in sp.
  static const double minFontSp = 18;
  static const double maxFontSp = 72;
  static const double defaultFontSp = 34;

  /// Backdrop styles (`theme` follows active desktop skin & corner radius; `plain` is frameless).
  static const String styleTheme = 'theme';
  static const String stylePlain = 'plain';

  /// Traffic light size presets.
  static const String trafficNormal = 'normal';
  static const String trafficLarge = 'large';
  static const String trafficXLarge = 'xlarge';

  /// Effects mode names, shared with `ClusterPanelGeometry` on the native side.
  static const String motionNone = 'none';
  static const String motionWords = 'words';
  static const String defaultMotion = motionNone;

  /// Lyric visual hierarchy ratios (active = 1.00, prev/next = 0.44 -> ~2.27x).
  static const double lyricIdleScale = 0.44;
  static const double lyricWrapLineHeight = 1.34;
  static const double lyricFadeEdgeMax = 0.20;

  static double fontSp(double value) {
    if (value.isNaN) return defaultFontSp;
    return value.clamp(minFontSp, maxFontSp).toDouble();
  }

  static double safeMargin(double value) {
    if (value.isNaN || value.isInfinite) return defaultSafeMargin;
    return value.clamp(minSafeMargin, maxSafeMargin).toDouble();
  }

  /// Normalises stored style; legacy `pill` / `glow` migrate cleanly to `theme`.
  static String normalizeStyle(String? value) =>
      value == stylePlain ? stylePlain : styleTheme;

  /// Normalises traffic light size preset; defaults to enlarged `large`.
  static String normalizeTrafficScale(String? value) {
    if (value == trafficNormal || value == trafficXLarge) return value!;
    return trafficLarge;
  }

  static double trafficScaleFactor(String? value) {
    switch (normalizeTrafficScale(value)) {
      case trafficNormal:
        return 0.80;
      case trafficXLarge:
        return 1.22;
      default:
        return 1.00;
    }
  }

  static String trafficScaleLabel(String? value) {
    switch (normalizeTrafficScale(value)) {
      case trafficNormal:
        return '标准';
      case trafficXLarge:
        return '超大';
      default:
        return '放大';
    }
  }

  static String motion(String? value) => value == motionWords ? motionWords : motionNone;

  static bool motionEnabled(String? value) => motion(value) == motionWords;

  static String motionLabel(String? value) =>
      motionEnabled(value) ? '波浪逐字' : '省电静态';

  static double clampRatio(double value) {
    if (value.isNaN) return defaultX;
    return value.clamp(0.0, 1.0).toDouble();
  }

  static double widthRatio(double value) {
    if (value.isNaN) return defaultWidth;
    return value.clamp(minWidthRatio, maxWidthRatio).toDouble();
  }

  static int rows(int value) => value.clamp(minRows, maxRows).toInt();

  static int panelWidth(int displayWidth, double widthRatioValue) {
    final available = math.max(1, displayWidth);
    final width = (available * ClusterLayout.widthRatio(widthRatioValue)).round();
    return width.clamp(1, available).toInt();
  }

  static int lyricPanelWidth(int displayWidth, double safeMarginValue) {
    final available = math.max(1, displayWidth);
    final m = safeMargin(safeMarginValue);
    final w = (available * (1.0 - 2.0 * m)).round();
    final floorW = math.min(available, (available * minWidthRatio).round());
    return w.clamp(floorW, available).toInt();
  }

  static int lyricPanelHeight(int displayHeight, {bool navCompact = false}) {
    final h = math.max(1, displayHeight);
    final frac = navCompact ? 0.102 : 0.132;
    final minPx = navCompact ? 56 : 74;
    final maxPx = navCompact ? 112 : 148;
    return (h * frac).round().clamp(math.min(minPx, h), math.min(maxPx, h)).toInt();
  }

  static int panelHeight(double fontPx, int rowsValue) {
    final size = math.max(8.0, fontPx);
    return math.max(1, (size * rowSpacing * rows(rowsValue)).round());
  }

  static ({int x, int y}) origin({
    required int displayWidth,
    required int displayHeight,
    required int panelWidthPx,
    required int panelHeightPx,
    required double xRatio,
    required double yRatio,
  }) {
    final screenW = math.max(1, displayWidth);
    final screenH = math.max(1, displayHeight);
    final w = panelWidthPx.clamp(1, screenW).toInt();
    final h = panelHeightPx.clamp(1, screenH).toInt();
    final centreX = (screenW * clampRatio(xRatio)).round();
    final centreY = (screenH * clampRatio(yRatio)).round();
    final x = (centreX - w ~/ 2).clamp(0, screenW - w).toInt();
    final y = (centreY - h ~/ 2).clamp(0, screenH - h).toInt();
    return (x: x, y: y);
  }

  static ({double xRatio, double yRatio}) ratiosForCentre({
    required double centreX,
    required double centreY,
    required int displayWidth,
    required int displayHeight,
  }) {
    final screenW = math.max(1, displayWidth);
    final screenH = math.max(1, displayHeight);
    return (
      xRatio: clampRatio(centreX / screenW),
      yRatio: clampRatio(centreY / screenH),
    );
  }

  static ({double left, double top, double width, double height}) previewBlock({
    required double previewWidth,
    required double previewHeight,
    required int displayWidth,
    required int displayHeight,
    required int densityDpi,
    required double fontSp,
    required int rowsValue,
    required double widthRatioValue,
    required double xRatio,
    required double yRatio,
  }) {
    final scale = displayWidth <= 0 ? 1.0 : previewWidth / displayWidth;
    final density = densityDpi <= 0 ? 2.0 : densityDpi / 160.0;
    final fontPx = math.max(8.0, fontSp * density) * scale;
    final width = math.max(1.0, previewWidth * widthRatio(widthRatioValue));
    final height = math.max(1.0, fontPx * rowSpacing * rows(rowsValue));
    final centreX = previewWidth * clampRatio(xRatio);
    final centreY = previewHeight * clampRatio(yRatio);
    final left = (centreX - width / 2).clamp(0.0, math.max(0.0, previewWidth - width));
    final top = (centreY - height / 2).clamp(0.0, math.max(0.0, previewHeight - height));
    return (left: left.toDouble(), top: top.toDouble(), width: width, height: height);
  }
}
