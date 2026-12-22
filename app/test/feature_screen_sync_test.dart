import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/feature_screen.dart';
import 'package:uni_launcher/model/screen_saver.dart';
import 'package:uni_launcher/screens/feature_screen_app.dart';
import 'package:uni_launcher/widgets/feature_cluster_stage.dart';

import 'fake_gateway.dart';

String _design(ScreenSaverConfig screenSaver) => jsonEncode({
      'version': 6,
      'preferences': Appearance(screenSaver: screenSaver).toJson(),
      'ambientLight': <String, dynamic>{},
      'cards': const <dynamic>[],
      'minusOne': <String, dynamic>{},
      'shortcutApps': const <String>[],
      'pageCount': 2,
      'appNames': const <String, String>{},
    });

void main() {
  testWidgets('UNI特色屏 follows desktop screensaver style changes', (tester) async {
    final desktopGateway = FakeGateway();
    final featureGateway = FakeGateway();
    featureGateway.state['hostMode'] = 'feature-screen';

    final seed = _design(const ScreenSaverConfig(
      mode: ScreenSaverConfig.modeSpectrumText,
    ));
    desktopGateway.state['savedDesign'] = seed;
    featureGateway.state['savedDesign'] = seed;

    final desktop = LauncherController(desktopGateway);
    final feature = LauncherController(featureGateway, overlaySurface: true);
    await desktop.initialize();
    await feature.initialize();
    addTearDown(() async {
      await desktopGateway.dispose();
      await featureGateway.dispose();
    });

    expect(feature.appearance.screenSaver.mode, ScreenSaverConfig.modeSpectrumText);
    expect(feature.followsSavedDesign, isTrue);
    expect(feature.drivesWallpaperCarousel, isFalse);

    desktop.setAppearance(desktop.appearance.copyWith(
      screenSaver: const ScreenSaverConfig(
        mode: ScreenSaverConfig.modeMinusOne,
      ),
    ));
    await tester.pump();
    await tester.pump();

    final saved = desktopGateway.saved;
    expect(saved, isNotNull);
    featureGateway.stream.add({
      ...featureGateway.state,
      'hostMode': 'feature-screen',
      'savedDesign': saved,
    });
    await tester.pump();

    expect(feature.appearance.screenSaver.mode, ScreenSaverConfig.modeMinusOne);

    desktop.dispose();
    feature.dispose();
  });

  testWidgets('UNI特色屏 defaults to twinDial and switches megaDial / screensaver',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = FakeGateway();
    gw.state = {
      ...gw.state,
      'hostMode': 'feature-screen',
      'savedDesign': _design(const ScreenSaverConfig(
        mode: ScreenSaverConfig.modeSpectrumText,
        spectrumText: 'CustomPhrase',
        spectrumTextSource: ScreenSaverConfig.spectrumTextSourceLyrics,
      )),
      'media': {
        'title': '星际航行',
        'lyricLine': '穿过夜色与海岸线',
        'playing': true,
      },
    };
    final c = LauncherController(gw, overlaySurface: true);
    await c.initialize();
    addTearDown(() async {
      c.dispose();
      await gw.dispose();
    });

    await tester.pumpWidget(FeatureScreenApp(controller: c));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('feature-mode-twinDial')), findsOneWidget);

    gw.stream.add({
      ...gw.state,
      'featureScreen': {'mode': FeatureScreenConfig.modeMegaDial, 'theme': 'red'},
    });
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('feature-mode-megaDial')), findsOneWidget);

    gw.stream.add({
      ...gw.state,
      'featureScreen': {'mode': FeatureScreenConfig.modeScreensaver},
    });
    await tester.pump(const Duration(milliseconds: 120));
    expect(
        find.byKey(const ValueKey('screensaver-mode-spectrumText')), findsOneWidget);
    // Lyrics source must display lyrics instead of CustomPhrase
    expect(find.text('穿'), findsOneWidget);
    expect(find.text('C'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('ClusterGaugeMotion smoothly damps needles, stops at target, and keeps null rpm honest', () {
    final motion = ClusterGaugeMotion();
    var notifications = 0;
    motion.addListener(() => notifications++);

    // Cold-start first sample snaps immediately without ramping from zero.
    final start = const FeatureClusterData(
      demo: false,
      connected: true,
      speedKmh: 0,
      rpm: null,
      batteryPercent: 30,
      energyFlow: 'STANDSTILL_ENGINE_OFF',
    );
    expect(motion.updateTarget(start, immediate: false), isFalse);
    expect(motion.speedKmh, 0);
    expect(motion.rpm, isNull);
    expect(motion.rightArcRatio, 0.0);

    // Next sample jumps to 100 km/h and regen braking; rpm stays null.
    final next = const FeatureClusterData(
      demo: false,
      connected: true,
      speedKmh: 100,
      rpm: null,
      batteryPercent: 35,
      energyFlow: 'ENGINE_OFF_REGEN_BRAKE',
    );
    expect(motion.updateTarget(next, immediate: false), isTrue);
    expect(motion.speedKmh, 0);
    expect(motion.rpm, isNull);

    // One 16ms frame glides partway instead of snapping to 100.
    motion.step(0.016);
    expect(motion.speedKmh, greaterThan(0));
    expect(motion.speedKmh, lessThan(25));
    expect(motion.rightArcRatio, greaterThan(0));
    expect(motion.rightArcRatio, lessThan(0.62));
    expect(motion.rpm, isNull);
    expect(notifications, greaterThan(1));

    // Converges cleanly and stops requiring ticks.
    for (var i = 0; i < 120; i++) {
      if (!motion.step(0.032)) break;
    }
    expect(motion.hasPending, isFalse);
    expect(motion.speedKmh, 100);
    expect(motion.rightArcRatio, closeTo(0.62, 1e-6));
    expect(motion.rpm, isNull);

    motion.dispose();
  });

  test('NavGuidance parses Amap TBT snapshot and FeatureScreenConfig round-trips navFusionMode', () {
    final g = NavGuidance.fromNative({
      'trafficLights': {
        'guidance': {
          'icon': 2,
          'segRemainDis': 1350,
          'routeRemainDis': 12400,
          'routeRemainTime': 1850,
          'limitedSpeed': 80,
          'nextRoadName': '深南大道',
          'curRoadName': '科技南路',
        },
      },
    });
    expect(g, isNotNull);
    expect(g!.turnActionLabel, '左转');
    expect(g.formattedSegDistance, '1.4 km');
    expect(g.formattedRouteSummary, '12.4 km · 31分钟 · 限速 80');
    expect(g.nextRoadName, '深南大道');

    final short = const NavGuidance(icon: 3, segRemainDis: 240, routeRemainDis: 800, routeRemainTime: 4000);
    expect(short.turnActionLabel, '右转');
    expect(short.formattedSegDistance, '240 m');
    expect(short.formattedRouteSummary, '800 m · 1小时7分');

    expect(NavGuidance.fromNative({'trafficLights': {'guidance': {}}}), isNull);
    expect(NavGuidance.fromNative({
      'trafficLights': {
        'navigating': false,
        'guidance': {'icon': 0, 'segRemainDis': 0, 'routeRemainDis': 0, 'routeRemainTime': 0},
      },
    }), isNull);
    expect(NavGuidance.fromNative({}), isNull);

    expect(FeatureScreenConfig.normalizeNavFusionMode(null), FeatureScreenConfig.navHud);
    expect(FeatureScreenConfig.normalizeNavFusionMode('bogus'), FeatureScreenConfig.navHud);
    final cfg = FeatureScreenConfig.fromJson({
      'mode': FeatureScreenConfig.modeTwinDial,
      'navFusionMode': FeatureScreenConfig.navInset,
    });
    expect(cfg.navFusionMode, FeatureScreenConfig.navInset);
    expect(cfg.toJson()['navFusionMode'], FeatureScreenConfig.navInset);
    expect(cfg.copyWith(navFusionMode: FeatureScreenConfig.navBackdrop).navFusionMode,
        FeatureScreenConfig.navBackdrop);
  });

  test('Multi-model OEM car assets resolve 05+/05/01 photo & xray variants and totalDteKm sums honestly', () {
    expect(
      FeatureScreenConfig.frontCarAsset(
        carModel: FeatureScreenConfig.carModelAuto,
        carStyle: FeatureScreenConfig.carStylePhoto,
        theme: FeatureScreenConfig.themeGreen,
      ),
      'assets/art/cluster-05p-front.webp',
    );
    expect(
      FeatureScreenConfig.frontCarAsset(
        carModel: FeatureScreenConfig.carModelAuto,
        carStyle: FeatureScreenConfig.carStylePhoto,
        theme: FeatureScreenConfig.themeGold,
      ),
      'assets/art/cluster-05-front.webp',
    );
    expect(
      FeatureScreenConfig.frontCarAsset(
        carModel: FeatureScreenConfig.carModel01,
        carStyle: FeatureScreenConfig.carStylePhoto,
        theme: FeatureScreenConfig.themeGreen,
      ),
      'assets/art/cluster-01-front.webp',
    );
    expect(
      FeatureScreenConfig.frontCarAsset(
        carModel: FeatureScreenConfig.carModel05,
        carStyle: FeatureScreenConfig.carStyleXray,
        theme: FeatureScreenConfig.themeGold,
        energyFlowKind: 'discharge',
        driveMode: 'PURE',
      ),
      'assets/art/cluster-05-xray-pure.webp',
    );
    expect(
      FeatureScreenConfig.frontCarAsset(
        carModel: FeatureScreenConfig.carModel05,
        carStyle: FeatureScreenConfig.carStyleXray,
        theme: FeatureScreenConfig.themeGold,
        energyFlowKind: 'engine',
        driveMode: 'POWER',
      ),
      'assets/art/cluster-05-xray-power.webp',
    );
    expect(
      FeatureScreenConfig.topCarAsset(
        carModel: FeatureScreenConfig.carModel01,
        theme: FeatureScreenConfig.themeGreen,
      ),
      'assets/art/cluster-01-top.webp',
    );
    expect(
      FeatureScreenConfig.topCarAsset(
        carModel: FeatureScreenConfig.carModel05p,
        theme: FeatureScreenConfig.themeGold,
      ),
      'assets/art/cluster-05p-top.webp',
    );

    // IP753 TS_DTEIndicated (dteFuelPa=420) already includes EV range (75).
    const d = FeatureClusterData(
      demo: false,
      connected: true,
      dteFuelPa: 420,
      dteEvPa: 75,
    );
    expect(d.totalDteKm, 420.0);
    expect(d.fuelOnlyDteKm, 345);
    expect(FeatureClusterData.coolantIndicatorLabel('MsgNoWarn'), '正常');
    expect(FeatureClusterData.coolantIndicatorLabel('EngTHiToStopSafe'), '高温');
    expect(FeatureClusterData.oilLevelLabel('OilLvlOk'), '正常');
    expect(FeatureClusterData.oilLevelLabel('OilLvlLo1'), '偏低');
    const missing = FeatureClusterData(demo: false, connected: true);
    expect(missing.totalDteKm, isNull);
    expect(missing.fuelOnlyDteKm, isNull);

    final cfg = FeatureScreenConfig.fromJson({
      'mode': FeatureScreenConfig.modeMegaDial,
      'rightSlot': FeatureScreenConfig.rightNav,
      'carModel': FeatureScreenConfig.carModel05p,
      'carStyle': FeatureScreenConfig.carStyleXray,
    });
    expect(cfg.rightSlot, FeatureScreenConfig.rightNav);
    expect(cfg.carModel, FeatureScreenConfig.carModel05p);
    expect(cfg.carStyle, FeatureScreenConfig.carStyleXray);
    expect(cfg.toJson()['carModel'], FeatureScreenConfig.carModel05p);
    expect(cfg.toJson()['carStyle'], FeatureScreenConfig.carStyleXray);
  });
}
