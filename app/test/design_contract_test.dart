import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/seat_control.dart';
import 'package:uni_launcher/platform/native_gateway.dart';
import 'package:uni_launcher/screens/settings_screen.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/desktop.dart';
import 'package:uni_launcher/widgets/dock_size_settings.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/launcher_dialog.dart';
import 'package:uni_launcher/widgets/seat_controls.dart';
import 'package:uni_launcher/widgets/scene_background.dart';
import 'package:uni_launcher/widgets/screen_saver_settings.dart';
import 'package:uni_launcher/widgets/setting_block.dart';
import 'fake_gateway.dart';

void main() {
  Future<(LauncherController, FakeGateway)> launch(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway(), c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    return (c, g);
  }

  testWidgets('外观与壁纸移除实时预览、负一屏配置、返回桌面查看与更多按钮，子开关归属对应主题', (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('live-preview')), findsNothing);
    expect(find.byKey(const ValueKey('back-to-desktop')), findsNothing);
    expect(
        find.byKey(const ValueKey('minus-one-enabled-switch')), findsNothing);
    expect(find.text('更多'), findsNothing);
    expect(find.text('实时预览'), findsNothing);
    expect(find.text('返回桌面查看'), findsNothing);

    // 液态玻璃：显示「实时玻璃效果」与「动态高光」，不显示「流光边缘」。
    c.setAppearance(c.appearance.copyWith(themeStyle: 'blueGlass'),
        save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('glass-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('liquid-optics-motion-switch')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('border-beam-switch')), findsNothing);

    await t.tap(find.byKey(const ValueKey('liquid-optics-motion-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.liquidOpticsMotion, isFalse);
    expect(
        Appearance.fromJson(c.appearance.toJson()).liquidOpticsMotion, isFalse);

    // 暗夜：显示「流光边缘」，不显示「实时玻璃效果」或「动态高光」。
    c.setAppearance(c.appearance.copyWith(themeStyle: 'nocturne'), save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('border-beam-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-switch')), findsNothing);
    expect(find.byKey(const ValueKey('liquid-optics-motion-switch')),
        findsNothing);

    // 经典：无子开关。
    c.setAppearance(c.appearance.copyWith(themeStyle: 'classic'), save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('glass-switch')), findsNothing);
    expect(find.byKey(const ValueKey('liquid-optics-motion-switch')),
        findsNothing);
    expect(find.byKey(const ValueKey('border-beam-switch')), findsNothing);
    expect(find.byKey(const ValueKey('capability-switch-row')), findsNothing);
  });

  testWidgets(
      'reviewed palette uses rectangular corners, modes and palette have separate heights',
      (t) async {
    final (c, _) = await launch(t);
    c.setAppearance(c.appearance.copyWith(themeStyle: 'classic', radius: 28),
        save: false);
    c.openSettings();
    await t.pumpAndSettle();
    final palette = find.byKey(const ValueKey('palette-mint'));
    final material = t.widget<Material>(
        find.descendant(of: palette, matching: find.byType(Material)).first);
    expect(material.shape, isA<RoundedRectangleBorder>());
    final shape = material.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius.resolve(TextDirection.ltr).topLeft.x,
        closeTo(14.9333, .02));
    // 锚点取暗夜（sim f9 的 .pcol 86 / .opt 47 是另一套皮肤下的值，暗夜为塞进
    // 一屏各收 10 / 5）。三套皮肤现在共用这一组数——同一页换主题不该换版式。
    // 1920 屏上画布整体放大 1.2，所以量到的像素是画布值 × 1.2。
    expect(t.getRect(palette).height, closeTo(76 * 1.2, .1));
    expect(t.getRect(find.byKey(const ValueKey('mode-system'))).height,
        closeTo(44 * 1.2, .1));
    expect(find.byType(AppearanceSettings), findsOneWidget);
    final category = t.getRect(find.byKey(const ValueKey('tab-appearance')));
    // 左导航行高适当加大以配合更大的菜单图标与文字：49 画布 = 58.8 px（x1.2）。
    expect(category.height, closeTo(49 * 1.2, .1));
    expect(category.width, greaterThan(200));
    await t.ensureVisible(find.byKey(const ValueKey('radius-number-28')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('radius-number-28')).hitTestable(),
        findsOneWidget);
    expect(t.takeException(), null);
  });
  testWidgets(
      'zero radius reaches palette and input controls while color chips stay circular',
      (t) async {
    final (c, _) = await launch(t);
    c.setAppearance(c.appearance.copyWith(themeStyle: 'classic'), save: false);
    c.openSettings();
    c.setAppearance(c.appearance.copyWith(radius: 0));
    await t.pumpAndSettle();
    for (final name in ['palette-mint', 'mode-system']) {
      final m = t.widget<Material>(find
          .descendant(
              of: find.byKey(ValueKey(name)), matching: find.byType(Material))
          .first);
      expect(
          (m.shape! as RoundedRectangleBorder)
              .borderRadius
              .resolve(TextDirection.ltr),
          BorderRadius.zero);
    }
    await t.ensureVisible(find.byKey(const ValueKey('custom-color')));
    await t.tap(find.byKey(const ValueKey('custom-color')));
    await t.pumpAndSettle();
    final field =
        t.widget<TextField>(find.byKey(const ValueKey('color-picker-hex')));
    final border = field.decoration?.border ??
        Theme.of(t.element(find.byType(AppearanceSettings)))
            .inputDecorationTheme
            .border;
    expect((border! as OutlineInputBorder).borderRadius, BorderRadius.zero);
    expect(t.takeException(), null);
  });
  testWidgets('smart wallpaper styling stays consistent in settings',
      (t) async {
    final (c, _) = await launch(t);
    c.setAppearance(
        c.appearance.copyWith(mode: 'smart', wallpaper: 'precision'));
    c.openSettings();
    await t.pumpAndSettle();
    expect(
        SurfaceStyle.of(t.element(find.byKey(const ValueKey('tab-system'))))
            .dark,
        isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('navigation page switches follow the command round trip',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('tab-dock')));
    await t.pumpAndSettle();
    bool valueOf(String key) =>
        t.widget<DesignSwitch>(find.byKey(ValueKey(key))).value;
    // 初始全关：点一下必须变成开，而不是下一帧被快照弹回去。
    expect(valueOf('map-texture-scale'), isFalse);
    await t.tap(find.byKey(const ValueKey('map-texture-scale')));
    await t.pumpAndSettle();
    expect(valueOf('map-texture-scale'), isTrue);
    await t.tap(find.byKey(const ValueKey('embed-navigation')));
    await t.pumpAndSettle();
    expect(valueOf('embed-navigation'), isFalse);
  });

  testWidgets('left nav highlight follows the selected tab', (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    bool selected(String id) =>
        t.widget<ChoiceButton>(find.byKey(ValueKey('tab-$id'))).selected;
    expect(selected('appearance'), isTrue);
    await t.tap(find.byKey(const ValueKey('tab-memory')));
    await t.pumpAndSettle();
    // 左导航在 SettingsScreen 里是 `const SizedBox(child: _SettingsNav())`：
    // 那块 SizedBox 是编译期常量，父级重建会命中「同一个 widget」的短路，
    // 整棵子树不进 build，高亮就一直钉在第一项上。导航自己订阅 controller
    // 之后才跟得上。
    expect(selected('memory'), isTrue);
    expect(selected('appearance'), isFalse);
    await t.tap(find.byKey(const ValueKey('tab-system')));
    await t.pumpAndSettle();
    expect(selected('system'), isTrue);
    expect(selected('memory'), isFalse);
  });

  testWidgets('inline text actions use the accent color', (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    final element = t.element(find.byKey(const ValueKey('tab-system')));
    // 设计稿 `.tbtn` 是主题色纯文字；挂在 muted（白 40%）上时，
    // 暗夜底下的「立即开启无线 adb」几乎看不见；同时浅色模式下走 tintedText 保证可读对比度。
    final s = SurfaceStyle.of(element);
    expect(
        Theme.of(element).textButtonTheme.style!.foregroundColor!.resolve({}),
        s.tintedText);
  });

  testWidgets('theme style controls update accent without live preview pane',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    int accentOf() =>
        SurfaceStyle.of(t.element(find.byType(AppearanceSettings)))
            .accent
            .toARGB32();
    final before = accentOf();
    c.setAppearance(c.appearance.copyWith(palette: 'rose'));
    await t.pumpAndSettle();
    expect(accentOf(), isNot(before));
    expect(t.takeException(), null);
  });
  testWidgets('wallpaper presets update the persisted appearance', (t) async {
    final (c, g) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    c.tab('wallpaper');
    await t.pumpAndSettle();
    expect(find.text('更改自动保存'), findsNothing);
    // Settings wallpaper section collapses into a clickable stacked-thumbnail entry
    // that opens WallpaperLibrary (which also hosts 叠加主题渐变).
    final entry = find.byKey(const ValueKey('wallpaper-setting-entry'));
    await t.ensureVisible(entry);
    await t.pumpAndSettle();
    await t.tap(entry);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallpaper-overlay')), findsOneWidget);
    expect(find.text('叠加主题渐变'), findsOneWidget);
    // Disable default dark-wallpaper carousel to inspect single-wallpaper preview in Settings.
    await t.tap(find.byKey(const ValueKey('wallpaper-carousel-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.wallpaperCarousel, isFalse);
    final dawn = find.byKey(const ValueKey('library-wallpaper-dawn'));
    await t.ensureVisible(dawn);
    await t.tap(dawn);
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('library-wallpaper-neon')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-wallpaper-precision')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('library-wallpaper-terrain')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('library-wallpaper-aurora')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('library-wallpaper-cyber')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('library-wallpaper-nebula')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('library-wallpaper-alpine')), findsOneWidget);
    expect(c.appearance.wallpaper, 'dawn');
    expect(c.appearance.mode, 'smart');
    expect(c.appearance.wallpaperOverlay, isFalse);
    expect(jsonDecode(g.saved!)['preferences']['wallpaperOverlay'], false);
    final overlayToggle = find.byKey(const ValueKey('wallpaper-overlay'));
    await t.ensureVisible(overlayToggle);
    await t.tap(overlayToggle);
    await t.pumpAndSettle();
    expect(c.appearance.wallpaperOverlay, isTrue);
    expect(jsonDecode(g.saved!)['preferences']['wallpaperOverlay'], true);
    expect(jsonDecode(g.saved!)['preferences']['wallpaper'], 'dawn');
    expect(jsonDecode(g.saved!)['preferences'], contains('wallpaperOverlay'));
    // Close WallpaperLibrary back to Settings
    await t.tap(find.byTooltip('关闭壁纸库'));
    await t.pumpAndSettle();
    final preview =
        t.getSize(find.byKey(const ValueKey('wallpaper-preview-dawn')));
    expect(preview.width / preview.height, closeTo(16 / 9, .01));
    expect(find.byType(WallpaperImage), findsWidgets);
    expect(t.takeException(), null);
  });
  testWidgets('desktop text contrast follows built-in and custom wallpapers',
      (t) async {
    final (c, g) = await launch(t);
    c.setAppearance(c.appearance.copyWith(mode: 'smart', wallpaper: 'neon'));
    await t.pumpAndSettle();
    expect(
        SurfaceStyle.of(t.element(find.byKey(const ValueKey('desktop-name'))))
            .dark,
        true);
    c.setAppearance(
        c.appearance.copyWith(mode: 'smart', wallpaper: 'precision'));
    await t.pumpAndSettle();
    expect(
        SurfaceStyle.of(t.element(find.byKey(const ValueKey('desktop-name'))))
            .dark,
        false);
    c.setAppearance(c.appearance.copyWith(mode: 'dark'));
    await t.pumpAndSettle();
    // Bare header ink follows this bright wallpaper; card mode stays dark.
    expect(
        SurfaceStyle.of(t.element(find.byKey(const ValueKey('desktop-name'))))
            .dark,
        false);
    expect(SurfaceStyle.of(t.element(find.byType(Desktop))).dark, true);
    c.openSettings();
    c.tab('wallpaper');
    g.wallpaper = const PickedWallpaper('/tmp/dark-wallpaper.jpg', .16);
    await t.pumpAndSettle();
    final entry = find.byKey(const ValueKey('wallpaper-setting-entry'));
    await t.ensureVisible(entry);
    await t.pumpAndSettle();
    await t.tap(entry);
    await t.pumpAndSettle();
    final custom = find.byKey(const ValueKey('wallpaper-import'));
    await t.ensureVisible(custom);
    await t.pumpAndSettle();
    await t.tap(custom);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关闭壁纸库'));
    await t.pumpAndSettle();
    expect(c.appearance.wallpaper, 'custom');
    expect(c.appearance.mode, 'smart');
    expect(c.appearance.wallpaperLuminance, .16);
    c.home();
    await t.pumpAndSettle();
    expect(
        SurfaceStyle.of(t.element(find.byKey(const ValueKey('desktop-name'))))
            .dark,
        true);
    expect(t.takeException(), null);
  });
  testWidgets(
      'standard theme color picker exposes swatches and full color field',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('custom-color')));
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('saturation-value-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('hue-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('color-picker-hex')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('standard-color-#F44336')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('standard-color-#F44336')));
    await t.pump();
    await t.tap(find.text('应用颜色'));
    await t.pumpAndSettle();
    expect(c.appearance.palette, 'custom');
    expect(c.appearance.custom, '#F44336');
    expect(t.takeException(), null);
  });
  test('general HVAC permission never grants seat read or write access', () {
    final n = <String, dynamic>{
      'demo': false,
      'vehicle': {'writable': true},
      'climate': {'driverHeat': 3}
    };
    final state = SeatControlState.fromNative(n, 'driverHeat');
    expect(state.writable, false);
    expect(state.level, null);
    n['vehicle'] = {
      'writable': true,
      'seatCapabilities': {
        'driverHeat': {'supported': true, 'readable': true, 'writable': false}
      }
    };
    final read = SeatControlState.fromNative(n, 'driverHeat');
    expect(read.writable, false);
    expect(read.level, 3);
    expect(SeatControlState.fromNative(n, 'passengerHeat').writable, false);
  });
  testWidgets(
      'three seat selectors route explicit levels with correct zones and match sheet width',
      (t) async {
    final (c, g) = await launch(t);
    showClimatePanel(t.element(find.byKey(const ValueKey('climate'))), c);
    await t.pumpAndSettle();
    expect(find.byType(LauncherSheet), findsOneWidget);
    expect(find.byType(SeatControls), findsOneWidget);
    for (final item in [
      ('driverHeat', 'seat-heat', 'left', 2),
      ('driverVent', 'seat-vent', 'left', 3),
      ('passengerHeat', 'seat-heat', 'right', 1)
    ]) {
      await t.ensureVisible(find.byKey(ValueKey('seat-${item.$1}-${item.$4}')));
      await t.tap(find.byKey(ValueKey('seat-${item.$1}-${item.$4}')));
      await t.pumpAndSettle();
      expect(g.commands.last, containsPair('action', item.$2));
      expect(g.commands.last, containsPair('zone', item.$3));
      expect(g.commands.last, containsPair('value', '${item.$4}'));
    }
    expect(find.text('副驾通风'), findsNothing);
    final sheet = t.widget<LauncherSheet>(find.byType(LauncherSheet));
    expect(sheet.width, closeTo(1200, .01));
    expect(t.takeException(), null);
  });
  testWidgets(
      'live unavailable seats show unknown and cannot send commands despite HVAC writable',
      (t) async {
    final (c, g) = await launch(t);
    g.state['demo'] = false;
    g.state['vehicle'] = {'writable': true};
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    showClimatePanel(t.element(find.byKey(const ValueKey('climate'))), c);
    await t.pumpAndSettle();
    // 档位键在暗夜是自绘的 OutlinedButton，经典/蓝玻璃走统一的 ChoiceButton，
    // 两者都通过 `onPressed == null` 表达禁用，这里按「有没有回调」判断。
    bool disabled(String key) {
      final widget = t.widget(find.byKey(ValueKey(key)));
      final onPressed = switch (widget) {
        OutlinedButton(:final onPressed) => onPressed,
        ChoiceButton(:final onPressed) => onPressed,
        _ => fail('档位键既不是 OutlinedButton 也不是 ChoiceButton：$widget'),
      };
      return onPressed == null;
    }

    for (final key in ['driverHeat', 'driverVent', 'passengerHeat']) {
      expect(find.byKey(ValueKey('seat-unknown-$key')), findsOneWidget);
      for (int level = 1; level <= 3; level++)
        expect(disabled('seat-$key-$level'), isTrue);
    }
    expect(disabled('seat-driver-off'), isTrue);
    expect(disabled('seat-passengerHeat-0'), isTrue);
    expect(t.takeException(), null);
  });

  /// 设置页里有两页是「一屏看完」的版式：外观与壁纸（f9）、仪表投屏（f38）。
  /// 它们的块都按「刚好占满一屏」排的，而实机底部常驻多媒体底栏，可视高度只有
  /// 517 画布——块间距/内边距多一点，底部就会切掉半行并挂出滚动条。
  /// 这里把「不该滚」钉死，以后再往里塞东西时会先失败。
  ScrollPosition scrollByKey(WidgetTester t, Key key) => t
      .state<ScrollableState>(find
          .descendant(of: find.byKey(key), matching: find.byType(Scrollable))
          .first)
      .position;

  testWidgets('app settings and appearance dock progress bar tabs work cleanly',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    // 底栏相关全部位于「主题外观」右侧，左侧为桌面外观；顺序与文案对齐要求。
    expect(find.text('底栏样式'), findsOneWidget);
    expect(find.text('底栏背景'), findsOneWidget);
    expect(c.appearance.dockBackground, isFalse);
    final dockBgSwitch = find.byKey(const ValueKey('dock-background-switch'));
    expect(dockBgSwitch, findsOneWidget);
    await t.tap(dockBgSwitch);
    await t.pumpAndSettle();
    expect(c.appearance.dockBackground, isTrue);
    expect(Appearance.fromJson(c.appearance.toJson()).dockBackground, isTrue);
    expect(
        t
            .widget<GlassSurface>(find.byKey(const ValueKey('dock-surface')))
            .dockBackground,
        isTrue);
    expect(find.text('底栏图标大小'), findsOneWidget);
    expect(find.text('底栏音乐控件'), findsOneWidget);
    expect(find.text('底栏快捷应用'), findsOneWidget);
    expect(find.text('进度动效'), findsOneWidget);
    expect(find.text('动效样式'), findsOneWidget);
    expect(find.text('音乐进度动态背景'), findsNothing);
    expect(find.text('进度条样式'), findsNothing);
    expect(
        find.byKey(const ValueKey('dock-shortcuts-add-slot')), findsOneWidget);
    for (final (a, b) in [
      ('主题样式', '主题风格'),
      ('主题风格', '主题配色'),
      ('主题配色', '卡片圆角'),
      ('底栏样式', '底栏图标大小'),
      ('底栏图标大小', '底栏音乐控件'),
      ('底栏音乐控件', '底栏快捷应用'),
    ]) {
      expect(t.getRect(find.text(a)).top, lessThan(t.getRect(find.text(b)).top),
          reason: '$a 应位于 $b 上方');
    }
    expect(find.byKey(const ValueKey('dock-music-progress-preview')),
        findsNothing);
    final ids = [
      for (final o in Appearance.dockMusicProgressStyleOptions) o.$1
    ];
    expect(ids, [
      'meniscusLens',
      'causticSilk',
      'crystalBevel',
      'fluid',
      'prismWave',
      'gradient',
    ]);
    for (final option in Appearance.dockMusicProgressStyleOptions) {
      expect(option.$2.contains(RegExp(r'^[ABCD]\b')), isFalse);
      expect(find.byKey(ValueKey('dock-music-progress-style-${option.$1}')),
          findsOneWidget);
    }
    expect(c.appearance.effectiveDockMusicProgressStyle, 'meniscusLens');

    // 未显式指定时，切换主题跟随主题默认。
    c.setAppearance(c.appearance.withThemeStyle('nocturne'), save: false);
    await t.pumpAndSettle();
    expect(c.appearance.effectiveDockMusicProgressStyle, 'fluid');

    // 用户显式选中任意样式后，切换主题不会覆盖已选样式，且不渲染多余预览条。
    final prismBtn =
        find.byKey(const ValueKey('dock-music-progress-style-prismWave'));
    await t.ensureVisible(prismBtn);
    await t.pumpAndSettle();
    await t.tap(prismBtn);
    await t.pumpAndSettle();
    expect(c.appearance.dockMusicProgressStyle, 'prismWave');
    expect(find.byKey(const ValueKey('dock-music-progress-style-auto')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('dock-music-progress-preview')),
        findsNothing);
    c.setAppearance(c.appearance.withThemeStyle('classic'), save: false);
    await t.pumpAndSettle();
    expect(c.appearance.effectiveDockMusicProgressStyle, 'prismWave');
    c.setAppearance(c.appearance.withThemeStyle('blueGlass'), save: false);
    await t.pumpAndSettle();
    expect(c.appearance.effectiveDockMusicProgressStyle, 'prismWave');

    // 「应用设置」合并了导航与媒体、全局底栏与开机 HOME 键，并位于「系统调试」之上。
    expect(t.getRect(find.byKey(const ValueKey('tab-dock'))).bottom,
        lessThan(t.getRect(find.byKey(const ValueKey('tab-system'))).top));
    expect(find.byKey(const ValueKey('tab-connections')), findsNothing);
    expect(find.text('关于UNI桌面'), findsOneWidget);

    c.tab('dock');
    await t.pumpAndSettle();
    expect(find.text('导航播放器'), findsOneWidget);
    expect(find.text('媒体导航联动'), findsOneWidget);
    expect(find.text('开机 HOME 键'), findsOneWidget);
    expect(find.text('系统默认桌面'), findsOneWidget);
    final leftBottom = t.getRect(find.byType(SystemDefaultHomeBlock)).bottom;
    final rightBottom = t
        .getRect(find.descendant(
            of: find.byType(BootAndHomeSettings),
            matching: find.byType(SettingBlock)))
        .bottom;
    expect(rightBottom, closeTo(leftBottom, .5), reason: '应用设置底部两栏下沿没对齐');
    expect(t.takeException(), null);
  });

  testWidgets(
      'appearance fits two columns cleanly and cluster lyrics fits one screen',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();
    const scrollKey = PageStorageKey('appearance-settings-scroll');
    final pos = scrollByKey(t, scrollKey);
    if (pos.maxScrollExtent > 0) {
      pos.jumpTo(pos.maxScrollExtent);
      await t.pumpAndSettle();
    }
    final view = t.getRect(find.byKey(scrollKey));
    final leftLastBlock = t.getRect(find.byType(RadiusSetting));
    final rightLastBlock = t.getRect(find.byType(DockShortcutsBlock));
    expect(leftLastBlock.bottom, lessThanOrEqualTo(view.bottom + .5));
    expect(rightLastBlock.bottom, lessThanOrEqualTo(view.bottom + .5));
    expect(find.text('卡片圆角'), findsOneWidget);
    expect(find.byType(WallpaperSetting), findsNothing);
    expect(find.text('主题外观'), findsOneWidget);
    expect(find.text('壁纸屏保'), findsOneWidget);

    c.tab('wallpaper');
    await t.pumpAndSettle();
    expect(find.byType(WallpaperSetting), findsOneWidget);
    expect(find.byType(ScreenSaverSettingsBlock), findsOneWidget);
    expect(find.text('桌面壁纸'), findsOneWidget);
    expect(find.text('屏保模式'), findsOneWidget);

    c.tab('cluster');
    await t.pumpAndSettle();
    for (final column in ['cluster-settings-left', 'cluster-settings-right']) {
      expect(scrollByKey(t, PageStorageKey(column)).maxScrollExtent, 0,
          reason: '$column 需要滚动');
    }
    expect(find.text('显示内容'), findsOneWidget);
    expect(find.text('材质与动效'), findsOneWidget);
    expect(t.takeException(), null);
  });

  /// 外观页放不下时必须滚，而不是把底部块裁掉；高屏够放时自动收起滚动条。
  testWidgets('appearance page scrolls when the viewport shrinks', (t) async {
    final (c, _) = await launch(t);
    t.view.physicalSize = const Size(1920, 1480);
    c.openSettings();
    await t.pumpAndSettle();
    const key = PageStorageKey('appearance-settings-scroll');
    // 高视口够放：滚动条不亮，也不该有任何可滚距离。
    expect(scrollByKey(t, key).maxScrollExtent, 0);
    expect(
        t
            .widget<Scrollbar>(find
                .descendant(
                    of: find.byType(AppearanceSettings),
                    matching: find.byType(Scrollbar))
                .first)
            .thumbVisibility,
        isFalse);

    // 高度压到 640p：内容放不下，滚起来并亮出滚动条。
    t.view.physicalSize = const Size(1920, 640);
    await t.pumpAndSettle();
    final pos = scrollByKey(t, key);
    expect(pos.maxScrollExtent, greaterThan(0), reason: '高度不够时必须能滚');
    expect(
        t
            .widget<Scrollbar>(find
                .descendant(
                    of: find.byType(AppearanceSettings),
                    matching: find.byType(Scrollbar))
                .first)
            .thumbVisibility,
        isTrue,
        reason: '能滚的时候要给出滚动条，否则用户不知道下面还有东西');

    // 滚到底，最后一块完整落在视口里——不再被裁掉半截。
    pos.jumpTo(pos.maxScrollExtent);
    await t.pumpAndSettle();
    final view = t.getRect(find.byKey(key));
    expect(t.getRect(find.byType(RadiusSetting)).bottom,
        lessThanOrEqualTo(view.bottom + .5));
    expect(t.getRect(find.byType(DockShortcutsBlock)).bottom,
        lessThanOrEqualTo(view.bottom + .5));
    expect(find.text('卡片圆角'), findsOneWidget);
    expect(t.takeException(), null);
  });

  /// 液态玻璃与暗夜都在主题块下放 1 颗子开关，因此块高与下沿完全一致；经典没有子开关，其余各块几何不变。
  testWidgets('appearance blocks keep one geometry across the three skins',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();

    List<Rect> blocks() {
      final f = find.byType(SettingBlock);
      return [
        for (var i = 0; i < f.evaluate().length; i++)
          if (t.getRect(f.at(i)).width > 400) t.getRect(f.at(i))
      ];
    }

    c.setAppearance(c.appearance.copyWith(themeStyle: 'nocturne'), save: false);
    await t.pumpAndSettle();
    final base = blocks();
    final baseMode = t.getRect(find.byKey(const ValueKey('mode-system')));
    final basePalette = t.getRect(find.byKey(const ValueKey('palette-mint')));
    expect(base.length, 7);

    c.setAppearance(c.appearance.copyWith(themeStyle: 'blueGlass'),
        save: false);
    await t.pumpAndSettle();
    final glassBlocks = blocks();
    expect(glassBlocks.length, base.length);
    for (var i = 0; i < base.length; i++) {
      expect(glassBlocks[i], base[i], reason: 'blueGlass 第 $i 块与暗夜不一致');
    }
    expect(t.getRect(find.byKey(const ValueKey('mode-system'))), baseMode);
    expect(t.getRect(find.byKey(const ValueKey('palette-mint'))), basePalette);

    c.setAppearance(c.appearance.copyWith(themeStyle: 'classic'), save: false);
    await t.pumpAndSettle();
    expect(blocks().length, base.length);
    expect(find.byKey(const ValueKey('capability-switch-row')), findsNothing);
    expect(t.takeException(), null);
  });

  /// 「主题配色」六颗色块：五套预设 + 自定义，不再叠多余勾号；选中态由卡片高亮与文字强调表达。
  testWidgets('palette block shows six dots without redundant check icons',
      (t) async {
    final (c, _) = await launch(t);
    c.openSettings();
    await t.pumpAndSettle();

    for (final id in ['mint', 'blue', 'violet', 'amber', 'rose']) {
      expect(find.byKey(ValueKey('palette-$id')), findsOneWidget,
          reason: '$id 那颗球不见了');
    }
    expect(find.byKey(const ValueKey('custom-color')), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);

    bool isSelected(String id) =>
        t.widget<ChoiceButton>(find.byKey(ValueKey('palette-$id'))).selected;

    expect(isSelected('mint'), isTrue);
    for (final id in ['blue', 'violet', 'amber', 'rose']) {
      expect(isSelected(id), isFalse, reason: '$id 不是当前色板却为选中态');
    }

    await t.tap(find.byKey(const ValueKey('palette-amber')));
    await t.pumpAndSettle();
    expect(c.appearance.palette, 'amber');
    expect(isSelected('amber'), isTrue);
    expect(isSelected('mint'), isFalse);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(t.takeException(), null);
  });
}
