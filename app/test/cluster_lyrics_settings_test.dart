import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/cluster_layout.dart';
import 'package:uni_launcher/model/feature_screen.dart';
import 'package:uni_launcher/platform/cluster_lyrics.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/cluster_lyrics_settings.dart';

class _ApplyCall {
  const _ApplyCall(this.display, this.status);
  final ClusterDisplay? display;
  final ClusterCastStatus status;
}

class _FakeClient extends ClusterLyrics {
  const _FakeClient(this.rows, this.current);
  final List<ClusterDisplay> rows;
  final ClusterCastStatus current;

  static ClusterCastStatus? applied;
  static final List<_ApplyCall> calls = <_ApplyCall>[];

  @override
  Future<List<ClusterDisplay>> displays() async => rows;

  @override
  Future<ClusterCastStatus> status() async => applied ?? current;

  @override
  Future<ClusterCastStatus> apply({
    ClusterDisplay? display,
    double fontSp = ClusterLayout.defaultFontSp,
    bool solidBackground = true,
    double xRatio = ClusterLayout.defaultX,
    double yRatio = ClusterLayout.defaultLyricY,
    double widthRatio = ClusterLayout.defaultWidth,
    int rows = ClusterLayout.defaultRowsCount,
    int accent = 0xFF19F0CB,
    bool followTheme = true,
    String style = ClusterLayout.styleTheme,
    String motion = ClusterLayout.motionWords,
    bool showTrafficLight = true,
    bool showLyrics = true,
    double safeMargin = ClusterLayout.defaultSafeMargin,
    double lyricYRatio = ClusterLayout.defaultLyricY,
    double trafficYRatio = ClusterLayout.defaultTrafficY,
    String trafficScale = ClusterLayout.trafficLarge,
    bool navCompact = true,
    bool nightDim = true,
    bool forceDimSwitch = false,
    bool preferClusterOverNav = false,
    bool showDesktopBackground = true,
    String featureMode = FeatureScreenConfig.modeTwinDial,
    String featureTheme = FeatureScreenConfig.themeGold,
    bool featureSyncQnxTheme = true,
    String featureOuterMode = FeatureScreenConfig.outerSpeed,
    String featureCenterSlot = FeatureScreenConfig.centerCar,
    String featureRightSlot = FeatureScreenConfig.rightTrip,
    double featureLeftAlignX = 0.0,
    double featureLeftAlignY = 0.0,
    double featureRightAlignX = 0.0,
    double featureDialScale = 1.0,
    String featureWallpaper = FeatureScreenConfig.wallpaperCarbon,
    String featureSpectrumStyle = FeatureScreenConfig.spectrumRadial,
    bool featureShowIntegratedLyrics = true,
    bool featureAlwaysShowTrafficLight = false,
    String featureNavFusionMode = FeatureScreenConfig.navHud,
    String featureCarModel = FeatureScreenConfig.carModelAuto,
    String featureCarStyle = FeatureScreenConfig.carStylePhoto,
  }) async {
    final next = current.copyWith(
      enabled: display != null,
      displayId: display?.id ?? -1,
      displayName: display?.name ?? '',
      fontSp: fontSp,
      solidBackground: solidBackground,
      xRatio: xRatio,
      yRatio: yRatio,
      widthRatio: widthRatio,
      rows: rows,
      accent: accent,
      followTheme: followTheme,
      style: style,
      motion: motion,
      showTrafficLight: showTrafficLight,
      showLyrics: showLyrics,
      safeMargin: safeMargin,
      lyricYRatio: lyricYRatio,
      trafficYRatio: trafficYRatio,
      trafficScale: trafficScale,
      navCompact: navCompact,
      nightDim: nightDim,
      forceDimSwitch: forceDimSwitch,
      preferClusterOverNav: preferClusterOverNav,
      showDesktopBackground: showDesktopBackground,
      featureMode: featureMode,
      featureTheme: featureTheme,
      featureSyncQnxTheme: featureSyncQnxTheme,
      featureOuterMode: featureOuterMode,
      featureCenterSlot: featureCenterSlot,
      featureRightSlot: featureRightSlot,
      featureLeftAlignX: featureLeftAlignX,
      featureLeftAlignY: featureLeftAlignY,
      featureRightAlignX: featureRightAlignX,
      featureDialScale: featureDialScale,
      featureWallpaper: featureWallpaper,
      featureSpectrumStyle: featureSpectrumStyle,
      featureShowIntegratedLyrics: featureShowIntegratedLyrics,
      featureAlwaysShowTrafficLight: featureAlwaysShowTrafficLight,
      featureNavFusionMode: featureNavFusionMode,
      featureCarModel: featureCarModel,
      featureCarStyle: featureCarStyle,
    );
    applied = next;
    calls.add(_ApplyCall(display, next));
    return next;
  }
}

const _cluster = ClusterDisplay(
  id: 2,
  name: '仪表',
  label: '仪表  ·  ID 2  ·  1920×720  ·  240 dpi',
  presentation: true,
  width: 1920,
  height: 720,
  densityDpi: 240,
);

Widget _host(Widget child) => MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: Scaffold(body: child),
    );

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _FakeClient.calls.clear();
    _FakeClient.applied = null;
    binding.platformDispatcher.views.first.physicalSize = const Size(1100, 2200);
    binding.platformDispatcher.views.first.devicePixelRatio = 1;
  });

  tearDown(() {
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  testWidgets('lists exposed displays and unified 2-window sections',
      (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient([_cluster], ClusterCastStatus.unknown),
    )));
    await tester.pumpAndSettle();
    expect(find.text('仪表投屏'), findsOneWidget);
    expect(find.text('顶部居中红绿灯'), findsOneWidget);
    expect(find.text('底部纯歌词'), findsOneWidget);
    expect(find.text('常开副屏通道'), findsOneWidget);
    expect(find.text('投射桌面背景'), findsOneWidget);
    expect(find.textContaining('系统标记为副屏'), findsOneWidget);
  });

  testWidgets('empty display list is explained honestly', (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient([], ClusterCastStatus.unknown),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('没有向应用暴露任何副屏'), findsOneWidget);
  });

  testWidgets('picking a display applies it immediately and switch turns it off',
      (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient([_cluster], ClusterCastStatus.unknown),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cluster-display-2')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.display?.id, 2);

    await tester.tap(find.byKey(const ValueKey('cluster-lyrics-switch')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.display, isNull);
    expect(_FakeClient.calls.last.status.enabled, isFalse);
  });

  testWidgets('content toggles and experimental DIM switch reach native side',
      (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
          [_cluster],
          const ClusterCastStatus(
              enabled: true, displayId: 2, displayName: '仪表')),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('cluster-show-traffic')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.showTrafficLight, isFalse);

    await tester.tap(find.byKey(const ValueKey('cluster-nav-compact')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.navCompact, isFalse);

    await tester.tap(find.byKey(const ValueKey('cluster-night-dim')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.nightDim, isFalse);

    await tester.tap(find.byKey(const ValueKey('cluster-show-wallpaper')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.showDesktopBackground, isFalse);

    await tester.tap(find.byKey(const ValueKey('cluster-force-dim-switch')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.forceDimSwitch, isTrue);
  });

  testWidgets('traffic scale, backdrop style, motion and font stepper apply cleanly',
      (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
          [_cluster],
          const ClusterCastStatus(
              enabled: true, displayId: 2, displayName: '仪表', fontSp: 34)),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('cluster-tl-size-xlarge')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.trafficScale, ClusterLayout.trafficXLarge);

    await tester.tap(find.byKey(const ValueKey('cluster-style-plain')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.style, ClusterLayout.stylePlain);
    expect(_FakeClient.calls.last.status.solidBackground, isFalse);

    await tester.tap(find.byKey(const ValueKey('cluster-motion-none')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.motion, ClusterLayout.motionNone);

    await tester.tap(find.byKey(const ValueKey('cluster-font-up')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.fontSp, 40);

    await tester.tap(find.byKey(const ValueKey('cluster-font-down')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.fontSp, 34);
  });

  testWidgets('reset restores default safe margin and window vertical positions',
      (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
          [_cluster],
          const ClusterCastStatus(
            enabled: true,
            displayId: 2,
            displayName: '仪表',
            safeMargin: 0.14,
            lyricYRatio: 0.72,
            trafficYRatio: 0.20,
          )),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cluster-position-reset')));
    await tester.pumpAndSettle();
    final saved = _FakeClient.calls.last.status;
    expect(saved.safeMargin, closeTo(ClusterLayout.defaultSafeMargin, 1e-9));
    expect(saved.lyricYRatio, closeTo(ClusterLayout.defaultLyricY, 1e-9));
    expect(saved.trafficYRatio, closeTo(ClusterLayout.defaultTrafficY, 1e-9));
  });

  testWidgets('lyric summary reflects active feed line count', (tester) async {
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
          [_cluster],
          const ClusterCastStatus(
              enabled: true,
              displayId: 2,
              displayName: '仪表',
              track: '底牌',
              lyricLines: 38,
              lyricLabel: '网易云音乐')),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('38 行'), findsOneWidget);
    expect(find.textContaining('网易云音乐'), findsOneWidget);
  });

  testWidgets('UNI特色屏 exposes mode switcher defaulting to twinDial',
      (tester) async {
    const featureScreen = ClusterDisplay(
      id: 10,
      name: 'UNI特色屏',
      label: 'UNI特色屏  ·  ID 10  ·  1920×720  ·  213 dpi',
      presentation: true,
      width: 1920,
      height: 720,
      densityDpi: 213,
    );
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
        [featureScreen],
        ClusterCastStatus(
          enabled: true,
          displayId: 10,
          displayName: 'UNI特色屏',
        ),
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('cluster-feature-mode-block')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('feature-mode-choice-twinDial')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('feature-mode-choice-megaDial')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('feature-mode-choice-screensaver')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('feature-cluster-preview')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey('feature-mode-choice-megaDial')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.featureMode,
        FeatureScreenConfig.modeMegaDial);
    expect(find.byKey(const ValueKey('feature-outer-range')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('feature-outer-range')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.featureOuterMode,
        FeatureScreenConfig.outerRange);

    await tester
        .tap(find.byKey(const ValueKey('feature-mode-choice-screensaver')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.status.featureMode,
        FeatureScreenConfig.modeScreensaver);
    expect(
        find.byKey(const ValueKey('cluster-feature-dial-block')), findsNothing);
  });

  testWidgets('UNI特色屏 is listed first as default and 桌面镜像屏 is hidden',
      (tester) async {
    const mirrorScreen = ClusterDisplay(
      id: 9,
      name: '桌面镜像屏',
      label: '桌面镜像屏  ·  ID 9  ·  1920×720  ·  213 dpi',
      presentation: true,
      width: 1920,
      height: 720,
      densityDpi: 213,
    );
    const featureScreen = ClusterDisplay(
      id: 10,
      name: 'UNI特色屏',
      label: 'UNI特色屏  ·  ID 10  ·  1920×720  ·  213 dpi',
      presentation: true,
      width: 1920,
      height: 720,
      densityDpi: 213,
    );
    await tester.pumpWidget(_host(const ClusterLyricsSettingsTab(
      client: _FakeClient(
        [_cluster, mirrorScreen, featureScreen],
        ClusterCastStatus.unknown,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('cluster-display-9')), findsNothing);
    expect(find.text('桌面镜像屏'), findsNothing);
    final featureRect =
        tester.getRect(find.byKey(const ValueKey('cluster-display-10')));
    final clusterRect =
        tester.getRect(find.byKey(const ValueKey('cluster-display-2')));
    expect(featureRect.left, lessThan(clusterRect.left));
    expect(find.byKey(const ValueKey('cluster-feature-mode-block')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cluster-lyrics-switch')));
    await tester.pumpAndSettle();
    expect(_FakeClient.calls.last.display?.id, 10);
    expect(_FakeClient.calls.last.status.displayName, 'UNI特色屏');
    expect(_FakeClient.calls.last.status.enabled, isTrue);
  });
}
