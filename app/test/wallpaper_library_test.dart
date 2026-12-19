import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/wallpaper_library_sheet.dart';

import 'fake_gateway.dart';

/// 壁纸库（eclipse f28）在三套皮肤下都要能开、能选。
/// 这是「三主题匹配」契约的回归点：新页面只吃 SurfaceStyle 令牌，
/// 任何一套皮肤下出现不可见元素，这里会先炸。
void main() {
  Future<LauncherController> open(WidgetTester t, String themeStyle) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final gateway = FakeGateway();
    final controller = LauncherController(gateway);
    await controller.initialize();
    controller.setAppearance(
        controller.appearance.copyWith(themeStyle: themeStyle),
        save: false);
    late BuildContext context;
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(controller.appearance, true)),
        home: Scaffold(body: Builder(builder: (ctx) {
          context = ctx;
          return const SizedBox.shrink();
        }))));
    showWallpaperLibrary(context, controller);
    await t.pumpAndSettle();
    addTearDown(controller.dispose);
    return controller;
  }

  for (final style in Appearance.themeStyles) {
    testWidgets('$style 皮肤下壁纸库可开、可选', (t) async {
      final c = await open(t, style);
      expect(find.text('壁纸库'), findsWidgets);
      final panel = t.widget<GlassSurface>(
          find.byKey(const ValueKey('launcher-sheet-desktop')));
      expect(panel.sheet, isFalse, reason: '壁纸库不再使用弹层实心底');
      expect(panel.sampleBackdrop, isFalse);
      if (style == 'nocturne') {
        expect(panel.page, isTrue, reason: '暗夜壁纸库与全部应用同一套整页玻璃');
      } else {
        expect(panel.card, isTrue, reason: '壁纸库底与桌面卡片同一套材质');
      }
      // 系统预设磁贴按 id 建 key，六张预设 + 本地入口都在。
      expect(find.byKey(const ValueKey('library-wallpaper-graphite')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-import')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('wallpaper-dynamic-switch')), findsNothing);
      expect(
          find.byKey(const ValueKey('wallpaper-tab-dynamic')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallpaper-carousel-pick-mode')),
          findsNothing);

      // 轮播开着时，点磁贴直接加入或移出轮播池。动态壁纸排在库的前面，
      // 暖曦沙丘在折页下方，先滚进视口再点。
      await t
          .ensureVisible(find.byKey(const ValueKey('library-wallpaper-dawn')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('library-wallpaper-dawn')));
      await t.pumpAndSettle();
      expect(c.appearance.carouselWallpapers, contains('dawn'));
      await t.tap(find.byKey(const ValueKey('library-wallpaper-dawn')));
      await t.pumpAndSettle();
      expect(c.appearance.carouselWallpapers, isNot(contains('dawn')));

      await t.ensureVisible(
          find.byKey(const ValueKey('wallpaper-carousel-switch')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('wallpaper-carousel-switch')));
      await t.pumpAndSettle();
      await t.ensureVisible(
          find.byKey(const ValueKey('library-wallpaper-coastal')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('library-wallpaper-coastal')));
      await t.pumpAndSettle();
      expect(c.appearance.wallpaper, 'coastal');

      expect(t.takeException(), isNull);
    });
  }

  testWidgets('轮播开启后可以取消主题渐变', (t) async {
    final c = await open(t, 'classic');
    expect(c.appearance.wallpaperCarousel, isTrue);
    await t.ensureVisible(
        find.byKey(const ValueKey('library-wallpaper-gradient')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('library-wallpaper-gradient')));
    await t.pumpAndSettle();
    expect(c.appearance.wallpaper, 'gradient');

    await t.tap(find.byKey(const ValueKey('library-wallpaper-gradient')));
    await t.pumpAndSettle();
    expect(c.appearance.wallpaper, isNot('gradient'));
    expect(c.appearance.wallpaper, c.appearance.carouselWallpapers.first);

    c.setAppearance(c.appearance.copyWith(wallpaper: 'gradient'), save: false);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('wallpaper-overlay')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wallpaper-overlay')));
    await t.pumpAndSettle();
    expect(c.appearance.wallpaper, isNot('gradient'));
    expect(c.appearance.wallpaperOverlay, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('视频仅出现在视频筛选，现有轮播选项保留', (t) async {
    const poster = '/wallpapers/imported.video.jpg';
    const rawVideo = '/wallpapers/legacy.MP4';
    const image = '/wallpapers/photo.jpg';
    final c = await open(t, 'classic');
    c.setAppearance(
        c.appearance.copyWith(carouselWallpapers: [image, poster, rawVideo]),
        save: false);
    await t.pumpAndSettle();

    final posterTile =
        find.byKey(const ValueKey('library-wallpaper-local-$poster'));
    final rawTile =
        find.byKey(const ValueKey('library-wallpaper-local-$rawVideo'));
    final imageTile =
        find.byKey(const ValueKey('library-wallpaper-local-$image'));
    expect(posterTile, findsNothing);
    expect(rawTile, findsNothing);

    await t.tap(find.byKey(const ValueKey('wallpaper-tab-local')));
    await t.pumpAndSettle();
    expect(imageTile, findsOneWidget);
    expect(posterTile, findsNothing);
    expect(rawTile, findsNothing);

    await t.tap(find.byKey(const ValueKey('wallpaper-tab-video')));
    await t.pumpAndSettle();
    expect(posterTile, findsOneWidget);
    expect(rawTile, findsOneWidget);
    expect(imageTile, findsNothing);
    expect(c.appearance.carouselWallpapers, [image, poster, rawVideo]);
  });

  testWidgets('取消导入时保留壁纸库和当前选择', (t) async {
    final c = await open(t, 'nocturne');
    expect(c.gateway is FakeGateway, isTrue);
    expect((c.gateway as FakeGateway).wallpaper, isNull);

    await t.tap(find.byKey(const ValueKey('wallpaper-import')));
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('wallpaper-import')), findsOneWidget);
    expect(c.appearance.wallpaperPath, isEmpty);
  });
}
