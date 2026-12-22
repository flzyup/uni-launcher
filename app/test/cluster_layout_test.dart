import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/cluster_layout.dart';

/// Placement maths mirrored by `ClusterPanelGeometryTest`.
void main() {
  test('width clamps to the floor and the display itself', () {
    expect(ClusterLayout.widthRatio(0.01), ClusterLayout.minWidthRatio);
    expect(ClusterLayout.widthRatio(4), 1.0);
    expect(ClusterLayout.panelWidth(1920, 0.94), 1805);
    expect(ClusterLayout.panelWidth(1920, 0.5), 960);
    expect(ClusterLayout.panelWidth(1920, 99), 1920);
  });

  test('height grows with rows and font size', () {
    expect(ClusterLayout.panelHeight(80, 1), 130);
    expect(ClusterLayout.panelHeight(80, 3), 389);
    expect(ClusterLayout.rows(9), 3);
    expect(ClusterLayout.rows(0), 1);
  });

  test('the font slider range is clamped on this side too', () {
    expect(ClusterLayout.fontSp(2), ClusterLayout.minFontSp);
    expect(ClusterLayout.fontSp(400), ClusterLayout.maxFontSp);
    expect(ClusterLayout.fontSp(26), 26);
    expect(ClusterLayout.fontSp(double.nan), ClusterLayout.defaultFontSp);
  });

  test('effects default to off and only the exact word name turns them on', () {
    expect(ClusterLayout.motion(null), ClusterLayout.motionNone);
    expect(ClusterLayout.motion(''), ClusterLayout.motionNone);
    expect(ClusterLayout.motion('words+fx'), ClusterLayout.motionNone);
    expect(ClusterLayout.motion('true'), ClusterLayout.motionNone);
    expect(ClusterLayout.motion('words'), ClusterLayout.motionWords);
    expect(ClusterLayout.motionEnabled('words'), isTrue);
    expect(ClusterLayout.motionEnabled('none'), isFalse);
    expect(ClusterLayout.motionLabel('words'), '波浪逐字');
    expect(ClusterLayout.motionLabel('nope'), '省电静态');
  });

  test('safe margin, dual window sizing and legacy style migration match Java', () {
    expect(ClusterLayout.safeMargin(0.01), ClusterLayout.minSafeMargin);
    expect(ClusterLayout.safeMargin(0.5), ClusterLayout.maxSafeMargin);
    expect(ClusterLayout.safeMargin(double.nan), ClusterLayout.defaultSafeMargin);
    expect(ClusterLayout.lyricPanelWidth(1920, 0.20), 1152);
    expect(ClusterLayout.lyricPanelWidth(1920, ClusterLayout.defaultSafeMargin), 960);
    expect(ClusterLayout.defaultLyricY, lessThan(0.82));
    expect(ClusterLayout.defaultTrafficY, greaterThan(0.16));
    expect(ClusterLayout.featureTopSafe, 0.26);
    expect(ClusterLayout.featureBottomSafe, 0.17);
    expect(ClusterLayout.featureTopSafe + ClusterLayout.featureBottomSafe,
        lessThan(0.5));
    expect(ClusterLayout.lyricPanelHeight(720, navCompact: false), 95);
    expect(ClusterLayout.lyricPanelHeight(720, navCompact: true), 73);

    expect(ClusterLayout.normalizeStyle('plain'), ClusterLayout.stylePlain);
    expect(ClusterLayout.normalizeStyle('pill'), ClusterLayout.styleTheme);
    expect(ClusterLayout.normalizeStyle('glow'), ClusterLayout.styleTheme);
    expect(ClusterLayout.normalizeStyle('theme'), ClusterLayout.styleTheme);

    expect(ClusterLayout.normalizeTrafficScale('normal'), ClusterLayout.trafficNormal);
    expect(ClusterLayout.normalizeTrafficScale('xlarge'), ClusterLayout.trafficXLarge);
    expect(ClusterLayout.normalizeTrafficScale('bogus'), ClusterLayout.trafficLarge);
    expect(ClusterLayout.trafficScaleFactor('normal'), closeTo(0.80, 1e-9));
    expect(ClusterLayout.trafficScaleFactor('large'), closeTo(1.00, 1e-9));
    expect(ClusterLayout.trafficScaleFactor('xlarge'), closeTo(1.22, 1e-9));
  });

  test('the stored ratio is the block centre, not its corner', () {
    final origin = ClusterLayout.origin(
      displayWidth: 1920,
      displayHeight: 720,
      panelWidthPx: 960,
      panelHeightPx: 260,
      xRatio: 0.5,
      yRatio: 0.5,
    );
    expect(origin.x, 480);
    expect(origin.y, 230);
  });

  test('a panel cannot be pushed off the display', () {
    final left = ClusterLayout.origin(
      displayWidth: 1920,
      displayHeight: 720,
      panelWidthPx: 960,
      panelHeightPx: 260,
      xRatio: 0,
      yRatio: 0,
    );
    expect(left.x, 0);
    expect(left.y, 0);
    final right = ClusterLayout.origin(
      displayWidth: 1920,
      displayHeight: 720,
      panelWidthPx: 960,
      panelHeightPx: 260,
      xRatio: 1,
      yRatio: 1,
    );
    expect(right.x, 960);
    expect(right.y, 460);
  });

  test('a drag produces the ratio the origin helper will read back', () {
    final ratios = ClusterLayout.ratiosForCentre(
      centreX: 480,
      centreY: 360,
      displayWidth: 1920,
      displayHeight: 720,
    );
    expect(ratios.xRatio, closeTo(0.25, 1e-9));
    expect(ratios.yRatio, closeTo(0.5, 1e-9));
    final origin = ClusterLayout.origin(
      displayWidth: 1920,
      displayHeight: 720,
      panelWidthPx: 960,
      panelHeightPx: 260,
      xRatio: ratios.xRatio,
      yRatio: ratios.yRatio,
    );
    expect(origin.x, 0);
    expect(origin.y, 230);
  });

  test('preview block scales the real font by the real density', () {
    final small = ClusterLayout.previewBlock(
      previewWidth: 480,
      previewHeight: 180,
      displayWidth: 1920,
      displayHeight: 720,
      densityDpi: 240,
      fontSp: 24,
      rowsValue: 3,
      widthRatioValue: 0.94,
      xRatio: 0.5,
      yRatio: 0.62,
    );
    final large = ClusterLayout.previewBlock(
      previewWidth: 480,
      previewHeight: 180,
      displayWidth: 1920,
      displayHeight: 720,
      densityDpi: 240,
      fontSp: 48,
      rowsValue: 3,
      widthRatioValue: 0.94,
      xRatio: 0.5,
      yRatio: 0.62,
    );
    expect(large.height, closeTo(small.height * 2, 1e-6));
    expect(small.width, closeTo(480 * 0.94, 1e-6));
    expect(small.left + small.width / 2, closeTo(240, 0.5));
    expect(small.top + small.height / 2, closeTo(180 * 0.62, 0.5));
  });

  test('a NaN or out-of-range ratio falls back instead of corrupting the layout', () {
    expect(ClusterLayout.clampRatio(double.nan), ClusterLayout.defaultX);
    expect(ClusterLayout.clampRatio(-3), 0);
    expect(ClusterLayout.clampRatio(7), 1);
    expect(ClusterLayout.widthRatio(double.nan), ClusterLayout.defaultWidth);
  });
}
