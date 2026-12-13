import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/widgets/day_night_sheet.dart';
import 'package:uni_launcher/widgets/home_double_tap_sheet.dart';
import 'package:uni_launcher/widgets/steering_key_sheet.dart';
import 'package:uni_launcher/widgets/wallpaper_library_sheet.dart';
import 'fake_gateway.dart';

void main() {
  test('Appearance dual-slot wallpaper & carousel JSON round-trip', () {
    const base = Appearance(
      wallpaper: 'coastal',
      dualWallpaper: true,
      nightWallpaper: 'graphite',
      wallpaperCarousel: true,
      wallpaperCarouselMinutes: 15,
      wallpaperTransition: 'reveal',
      carouselWallpapers: ['coastal', 'dawn', 'graphite'],
    );
    expect(base.effectiveWallpaper(false), 'coastal');
    expect(base.effectiveWallpaper(true), 'graphite');

    final restored = Appearance.fromJson(base.toJson());
    expect(restored.dualWallpaper, isTrue);
    expect(restored.nightWallpaper, 'graphite');
    expect(restored.wallpaperCarousel, isTrue);
    expect(restored.wallpaperCarouselMinutes, 15);
    expect(restored.wallpaperTransition, 'reveal');
    expect(restored.carouselWallpapers, ['coastal', 'dawn', 'graphite']);
    expect(
      Appearance.fromJson({'wallpaperTransition': 'invalid'}).wallpaperTransition,
      'fade',
    );
  });

  testWidgets('P0 sheets dispatch dayNight, homeDoubleTap, keyEnh and automation commands',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['dayNight'] = {
      'night': false,
      'strategy': 'system',
      'activeSource': 'system',
      'dayStartMin': 390,
      'nightStartMin': 1110,
      'syncAmap': false,
      'systemNight': false,
      'sensorSupported': false,
    };
    gateway.state['homeDoubleTap'] = {
      'enabled': true,
      'suppressOem': false,
      'suppressStatus': '未处理',
      'lastEvent': '暂无 Home 按键记录',
    };
    gateway.state['keyEnhancement'] = {
      'enabled': true,
      'slots': {'voiceClick': 'none'},
      'lastKey': '暂无按键记录',
    };
    gateway.state['windows'] = {
      'available': true,
      'fl': 0,
      'fr': 0,
      'rl': 0,
      'rr': 0,
    };
    gateway.state['hotspot'] = {
      'enabled': false,
      'stateLabel': '已关闭',
      'autoEnabled': false,
    };
    gateway.state['automation'] = {
      'enabled': true,
      'rules': [
        {
          'id': 'tpl-lock-windows',
          'name': '离车锁车一键关窗',
          'enabled': false,
          'condition': 'lock_car',
          'threshold': 0,
          'action': 'close_windows',
          'target': '',
          'delaySeconds': 1,
          'cooldownSeconds': 60,
        }
      ],
    };

    final controller = LauncherController(gateway);
    await controller.initialize();
    await tester.pumpWidget(LauncherApp(controller: controller));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await gateway.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1) Day/Night linkage sheet
    final ctx = tester.element(find.byType(Navigator).first);
    showDayNightSheet(ctx, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('daynight-strategy-sensor')));
    await tester.pumpAndSettle();
    expect(
        gateway.commands.any(
            (c) => c['action'] == 'daynight-strategy' && c['value'] == 'sensor'),
        isTrue);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // 2) Dual-slot wallpaper & carousel in WallpaperLibrary
    showWallpaperLibrary(ctx, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('wallpaper-dual-switch')));
    await tester.pumpAndSettle();
    expect(controller.appearance.dualWallpaper, isTrue);
    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-next')));
    await tester.pumpAndSettle();
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // 3) Home double-tap sheet
    showHomeDoubleTapSheet(ctx, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-double-recents-switch')));
    await tester.pumpAndSettle();
    expect(
        gateway.commands.any((c) =>
            c['action'] == 'home-double-recents' && c['enabled'] == false),
        isTrue);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // 4) Key enhancement inside SteeringKeySheet
    showSteeringKeySheet(ctx, controller);
    await tester.pumpAndSettle();
    final mapBtn = find.byKey(const ValueKey('key-enh-voiceClick-close_windows'));
    await tester.ensureVisible(mapBtn);
    await tester.tap(mapBtn);
    await tester.pumpAndSettle();
    expect(
        gateway.commands.any((c) =>
            c['action'] == 'key-enh-map' &&
            c['zone'] == 'voiceClick' &&
            c['value'] == 'close_windows'),
        isTrue);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    // 5) Memory tab: open Windows + Hotspot + Automation sheet
    controller.openSettings(tab: 'memory');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('automation-sheet-entry')));
    await tester.pumpAndSettle();
    final winCloseBtn = find.byKey(const ValueKey('window-close-all-btn'));
    await tester.ensureVisible(winCloseBtn);
    await tester.tap(winCloseBtn);
    await tester.pumpAndSettle();
    expect(gateway.commands.any((c) => c['action'] == 'window-close-all'), isTrue);

    final hotspotAuto = find.byKey(const ValueKey('hotspot-auto-switch'));
    await tester.ensureVisible(hotspotAuto);
    await tester.tap(hotspotAuto);
    await tester.pumpAndSettle();
    expect(
        gateway.commands.any((c) =>
            c['action'] == 'hotspot-auto-enabled' && c['enabled'] == true),
        isTrue);

    final autoRule = find.byKey(const ValueKey('automation-rule-tpl-lock-windows'));
    await tester.ensureVisible(autoRule);
    await tester.tap(autoRule);
    await tester.pumpAndSettle();
    expect(
        gateway.commands.any((c) =>
            c['action'] == 'automation-toggle' &&
            c['value'] == 'tpl-lock-windows' &&
            c['enabled'] == true),
        isTrue);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Wallpaper carousel supports selecting single/multiple wallpapers and switching transition animations',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final controller = LauncherController(gateway);
    await controller.initialize();
    await tester.pumpWidget(LauncherApp(controller: controller));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await gateway.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // Open Settings -> Appearance -> tap collapsed wallpaper entry to open WallpaperLibrary
    await controller.openSettings(tab: 'appearance');
    await tester.pumpAndSettle();
    final wallpaperEntry = find.byKey(const ValueKey('wallpaper-setting-entry'));
    await tester.ensureVisible(wallpaperEntry);
    await tester.tap(wallpaperEntry);
    await tester.pumpAndSettle();

    // Fresh-install defaults: carousel enabled with all dark wallpapers at 30s
    expect(controller.appearance.wallpaperCarousel, isTrue);
    expect(controller.appearance.effectiveCarouselSeconds, 30);
    expect(controller.appearance.carouselWallpapers,
        Appearance.defaultDarkWallpapers);
    expect(controller.appearance.wallpaperTransition, 'zoom');

    // Toggle carousel off then back on, verify 15s/30s intervals & transition inside WallpaperLibrary
    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-switch')));
    await tester.pumpAndSettle();
    expect(controller.appearance.wallpaperCarousel, isFalse);

    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-switch')));
    await tester.pumpAndSettle();
    expect(controller.appearance.wallpaperCarousel, isTrue);

    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-15s')));
    await tester.pumpAndSettle();
    expect(controller.appearance.effectiveCarouselSeconds, 15);
    expect(Appearance.formatCarouselDuration(15), '15秒');

    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-30s')));
    await tester.pumpAndSettle();
    expect(controller.appearance.effectiveCarouselSeconds, 30);
    expect(Appearance.formatCarouselDuration(30), '30秒');

    await tester
        .tap(find.byKey(const ValueKey('wallpaper-transition-zoom')));
    await tester.pumpAndSettle();
    expect(controller.appearance.wallpaperTransition, 'zoom');

    // Clear default dark pool and enter multi-select carousel mode inside WallpaperLibrary
    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-clear')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, isEmpty);

    // Carousel stays on, so tapping a tile adds/removes it AND updates active wallpaper immediately.
    await tester.ensureVisible(
        find.byKey(const ValueKey('library-wallpaper-dawn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-wallpaper-dawn')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, ['dawn']);
    expect(controller.appearance.wallpaper, 'dawn');
    controller.advanceWallpaperCarousel();
    await tester.pumpAndSettle();
    expect(controller.appearance.wallpaper, 'dawn');

    // Add 2 more wallpapers -> multi-wallpaper pool switches immediately and cycles in order
    await tester.ensureVisible(
        find.byKey(const ValueKey('library-wallpaper-coastal')));
    await tester.tap(find.byKey(const ValueKey('library-wallpaper-coastal')));
    await tester.pumpAndSettle();
    expect(controller.appearance.wallpaper, 'coastal');
    await tester.ensureVisible(
        find.byKey(const ValueKey('library-wallpaper-neon')));
    await tester.tap(find.byKey(const ValueKey('library-wallpaper-neon')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, ['dawn', 'coastal', 'neon']);
    expect(controller.appearance.wallpaper, 'neon');

    // Removing the currently active tile switches immediately to the first remaining entry
    await tester.tap(find.byKey(const ValueKey('library-wallpaper-neon')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, ['dawn', 'coastal']);
    expect(controller.appearance.wallpaper, 'dawn');
    await tester.tap(find.byKey(const ValueKey('library-wallpaper-neon')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, ['dawn', 'coastal', 'neon']);

    await tester.ensureVisible(
        find.byKey(const ValueKey('wallpaper-transition-fade')));
    await tester.pumpAndSettle();
    for (final style in Appearance.wallpaperTransitions) {
      await tester.ensureVisible(
          find.byKey(ValueKey('wallpaper-transition-$style')));
      await tester.tap(find.byKey(ValueKey('wallpaper-transition-$style')));
      await tester.pumpAndSettle();
      expect(controller.appearance.wallpaperTransition, style);
      await tester.ensureVisible(
          find.byKey(const ValueKey('wallpaper-carousel-next')));
      await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-next')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('wallpaper-animated-switcher')),
        findsWidgets);

    // Close WallpaperLibrary -> Settings collapsed stack reflects the 3 selected carousel wallpapers
    await tester.tap(find.byTooltip('关闭壁纸库'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallpaper-collapsed-stack')),
        findsOneWidget);
    expect(find.text('壁纸轮播 · 已选 3 张'), findsOneWidget);

    // Re-open WallpaperLibrary & clear selected pool cleanly
    await tester.tap(find.byKey(const ValueKey('wallpaper-setting-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('wallpaper-carousel-clear')));
    await tester.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, isEmpty);
    expect(tester.takeException(), isNull);

    // Cancel periodic carousel timer before Flutter's end-of-test timer check.
    controller.setAppearance(
      controller.appearance.copyWith(wallpaperCarousel: false),
      save: false,
    );
    await tester.pumpAndSettle();
  });
}
