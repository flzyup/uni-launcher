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
      carouselWallpapers: ['coastal', 'dawn', 'graphite'],
    );
    expect(base.effectiveWallpaper(false), 'coastal');
    expect(base.effectiveWallpaper(true), 'graphite');

    final restored = Appearance.fromJson(base.toJson());
    expect(restored.dualWallpaper, isTrue);
    expect(restored.nightWallpaper, 'graphite');
    expect(restored.wallpaperCarousel, isTrue);
    expect(restored.wallpaperCarouselMinutes, 15);
    expect(restored.carouselWallpapers, ['coastal', 'dawn', 'graphite']);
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
}
