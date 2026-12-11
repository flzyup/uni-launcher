import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/climate_panel.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/liquid_material.dart';
import 'package:uni_launcher/widgets/liquid_press.dart';
import 'package:uni_launcher/widgets/seat_controls.dart';
import 'package:uni_launcher/widgets/setting_block.dart';
import 'package:uni_launcher/widgets/spec_panel.dart';
import 'fake_gateway.dart';

/// Verifies that shared controls strictly follow the active theme
/// (`classic`, `blueGlass` / Liquid Glass, `nocturne`) in both light and dark
/// modes without leaking Nocturne gradients or borders into other themes.
void main() {
  Widget host(SurfaceStyle style, Widget child) => MaterialApp(
        theme: launcherTheme(style),
        home: Scaffold(body: Center(child: child)),
      );

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';

    testWidgets('DesignSwitch follows active skin ($mode)', (t) async {
      for (final skin in ['classic', 'blueGlass', 'nocturne']) {
        final s = SurfaceStyle.from(
            Appearance(themeStyle: skin, mode: mode), dark);
        await t.pumpWidget(host(
            s,
            Column(mainAxisSize: MainAxisSize.min, children: [
              DesignSwitch(
                  key: const ValueKey('sw-on'), value: true, onChanged: (_) {}),
              DesignSwitch(
                  key: const ValueKey('sw-off'),
                  value: false,
                  onChanged: (_) {}),
            ])));
        await t.pumpAndSettle();

        BoxDecoration trackOf(String key) {
          final ac = t.widget<AnimatedContainer>(find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(AnimatedContainer)));
          return ac.decoration! as BoxDecoration;
        }

        final onDeco = trackOf('sw-on');
        final offDeco = trackOf('sw-off');
        final liquidCount = find
            .descendant(
                of: find.byKey(const ValueKey('sw-on')),
                matching: find.byType(LiquidMaterial))
            .evaluate()
            .length;

        if (skin == 'nocturne') {
          expect(onDeco.gradient, isNotNull,
              reason: 'nocturne ON switch should use accentFill gradient');
          expect(onDeco.color, isNull);
          expect(liquidCount, 0);
        } else if (skin == 'classic') {
          expect(onDeco.gradient, isNull,
              reason: 'classic switch must not leak nocturne gradient');
          expect(onDeco.color, s.accent);
          expect(offDeco.color, s.soft);
          expect(liquidCount, 0);
        } else {
          expect(onDeco.gradient, isNull,
              reason: 'liquidGlass switch must not leak nocturne gradient');
          expect(liquidCount, 1,
              reason: 'liquidGlass switch should wrap in LiquidMaterial');
          expect(offDeco.color, Colors.transparent);
        }
      }
    });

    testWidgets('Shared action and panel controls match active skin ($mode)',
        (t) async {
      for (final skin in ['classic', 'blueGlass', 'nocturne']) {
        final s = SurfaceStyle.from(
            Appearance(themeStyle: skin, mode: mode), dark);
        await t.pumpWidget(host(
            s,
            Column(mainAxisSize: MainAxisSize.min, children: [
              DesignSmallAction('刷新', onPressed: () {}),
              SpecStepButton(icon: Icons.add, label: '加', onTap: () {}),
              DesignCircleButton(
                  icon: Icons.close,
                  label: '关闭',
                  size: Design.dz(36),
                  iconSize: Design.dz(15),
                  onTap: () {}),
              DesignPlayButton(
                  key: const ValueKey('shared-play-btn'),
                  playing: true,
                  size: Design.dz(44),
                  onTap: () {}),
              DesignCardActionButton(
                  key: const ValueKey('shared-card-action'),
                  height: Design.dz(44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: () {},
                  child: const Text('打开')),
              IconAction(
                  key: const ValueKey('soft-icon'),
                  icon: Icons.close,
                  label: '软按钮',
                  soft: true,
                  onTap: () {}),
              IconAction(
                  key: const ValueKey('unframed-icon'),
                  icon: Icons.play_arrow,
                  label: '无框',
                  framed: false,
                  onTap: () {}),
              SettingRow(
                  key: const ValueKey('tile-row'),
                  label: '系统入口',
                  tile: true,
                  onTap: () {}),
              ChoiceButton(
                  key: const ValueKey('nav-unselected'),
                  kind: ChoiceKind.nav,
                  selected: false,
                  onPressed: () {},
                  child: const Text('外观')),
            ])));
        await t.pumpAndSettle();

        int liquidIn(Finder f) => find
            .descendant(of: f, matching: find.byType(LiquidMaterial))
            .evaluate()
            .length;

        final expectLiquid = skin == 'blueGlass' ? 1 : 0;
        expect(liquidIn(find.byType(DesignSmallAction)), expectLiquid,
            reason: '$skin DesignSmallAction');
        expect(liquidIn(find.byType(SpecStepButton)), expectLiquid,
            reason: '$skin SpecStepButton');
        expect(liquidIn(find.byType(DesignCircleButton)), expectLiquid,
            reason: '$skin DesignCircleButton');
        expect(liquidIn(find.byKey(const ValueKey('shared-play-btn'))),
            expectLiquid,
            reason: '$skin DesignPlayButton');
        expect(liquidIn(find.byKey(const ValueKey('shared-card-action'))),
            expectLiquid,
            reason: '$skin DesignCardActionButton');
        if (skin == 'nocturne') {
          final playDeco = t
              .widget<DecoratedBox>(find
                  .descendant(
                      of: find.byKey(const ValueKey('shared-play-btn')),
                      matching: find.byType(DecoratedBox))
                  .first)
              .decoration as BoxDecoration;
          expect(playDeco.gradient, isNotNull);
        } else if (skin == 'classic') {
          final playDeco = t
              .widget<DecoratedBox>(find
                  .descendant(
                      of: find.byKey(const ValueKey('shared-play-btn')),
                      matching: find.byType(DecoratedBox))
                  .first)
              .decoration as BoxDecoration;
          expect(playDeco.gradient, isNull);
          expect(playDeco.color, s.accent);
        }
        expect(liquidIn(find.byKey(const ValueKey('soft-icon'))), expectLiquid,
            reason: '$skin framed soft IconAction');
        expect(liquidIn(find.byKey(const ValueKey('unframed-icon'))), 0,
            reason: '$skin unframed IconAction stays frameless');
        expect(liquidIn(find.byKey(const ValueKey('tile-row'))), expectLiquid,
            reason: '$skin tile SettingRow');

        if (skin == 'blueGlass') {
          // Nested normal-state controls in Liquid Glass must still paint
          // visible capsule optics (fill + overhead specular/contour rim).
          final btnOptics = find
              .descendant(
                  of: find.byType(DesignSmallAction),
                  matching: find.byType(CustomPaint))
              .evaluate()
              .map((e) => (e.widget as CustomPaint).painter)
              .whereType<LiquidOpticsPainter>()
              .toList();
          expect(btnOptics, isNotEmpty,
              reason: 'Nested Liquid Glass normal button ($mode) must paint optics');
          expect(btnOptics.first.control, isTrue);

          // Circular buttons must pass circular borderRadius to LiquidPress
          // so the touch light never draws a rectangular border on press.
          final playPress = t.widget<LiquidPress>(find.descendant(
              of: find.byKey(const ValueKey('shared-play-btn')),
              matching: find.byType(LiquidPress)));
          expect(playPress.borderRadius, BorderRadius.circular(Design.dz(22)));
          final circlePress = t.widget<LiquidPress>(find.descendant(
              of: find.byType(DesignCircleButton),
              matching: find.byType(LiquidPress)));
          expect(
              circlePress.borderRadius, BorderRadius.circular(Design.dz(18)));
        }

        // Unselected ChoiceKind.nav must never draw a box border in any skin.
        if (skin == 'nocturne') {
          final box = t.widget<DecoratedBox>(find
              .descendant(
                  of: find.byKey(const ValueKey('nav-unselected')),
                  matching: find.byType(DecoratedBox))
              .first);
          expect((box.decoration as BoxDecoration).border, isNull);
        } else {
          final btn = t.widget<OutlinedButton>(find.descendant(
              of: find.byKey(const ValueKey('nav-unselected')),
              matching: find.byType(OutlinedButton)));
          expect(btn.style?.side?.resolve({}), BorderSide.none);
          expect(btn.style?.backgroundColor?.resolve({}), Colors.transparent);
        }
      }
    });
  }

  testWidgets('All Apps header controls have breathing room inside glass sheet',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway(), c = LauncherController(g);
    await c.initialize();
    c.setAppearance(const Appearance(themeStyle: 'blueGlass', mode: 'light'),
        save: false);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await t.tap(find.byKey(const ValueKey('all-apps')));
    await t.pumpAndSettle();

    final sheet = t.getRect(find.byKey(const ValueKey('apps-page-material')));
    final backBtn = t.getRect(find.ancestor(
        of: find.byIcon(Icons.arrow_back_ios_new),
        matching: find.byType(DesignCircleButton)));
    final sysToggle = t.getRect(find.byKey(const ValueKey('apps-show-system')));

    expect(backBtn.left - sheet.left, greaterThanOrEqualTo(24));
    expect(backBtn.top - sheet.top, greaterThanOrEqualTo(18));
    expect(sheet.right - sysToggle.right, greaterThanOrEqualTo(24));
    expect(sysToggle.top - sheet.top, greaterThanOrEqualTo(18));
    expect(t.takeException(), null);
  });

  testWidgets(
      'switching themes in settings keeps horizontal layout rock steady across frames',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway(), c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    c.openSettings();
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final blockRect = t.getRect(find.byType(SettingBlock).first);
    final navRect = t.getRect(find.byKey(const ValueKey('tab-appearance')));
    // 右栏最后一个开关位按皮肤换能力：暗夜是「流光边缘」，其余是「实时玻璃
    // 效果」。两者占同一个格子、同一个右边界，所以换皮时这里不该有位移。
    // 换皮那一帧状态和已建好的树可能不同步，按「谁在树上取谁」来量。
    Rect capSwitchRect() {
      const nocturne = ValueKey('border-beam-switch');
      const glass = ValueKey('glass-switch');
      final finder = find.byKey(nocturne).evaluate().isNotEmpty
          ? find.byKey(nocturne)
          : find.byKey(glass);
      return t.getRect(finder);
    }
    final switchRect = capSwitchRect();

    for (final skin in ['nocturne', 'classic', 'blueGlass', 'nocturne']) {
      await t.tap(find.byKey(ValueKey('theme-style-$skin')));
      for (int i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 25));
        expect(t.getRect(find.byType(SettingBlock).first).left,
            closeTo(blockRect.left, .1),
            reason: '$skin frame $i SettingBlock left shifted');
        expect(t.getRect(find.byType(SettingBlock).first).right,
            closeTo(blockRect.right, .1),
            reason: '$skin frame $i SettingBlock right shifted');
        expect(t.getRect(find.byKey(const ValueKey('tab-appearance'))).left,
            closeTo(navRect.left, .1),
            reason: '$skin frame $i nav left shifted');
        expect(
            capSwitchRect().right,
            closeTo(switchRect.right, .1),
            reason: '$skin frame $i switch right shifted');
      }
      await t.pumpAndSettle();
    }
    expect(t.takeException(), null);
  });

  testWidgets(
      'wallpaper rail keeps every preset and opens the library from view-all',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway(), c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    c.openSettings();
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // 桌面壁纸设置收拢为折叠缩略图入口，点击直接打开壁纸库弹窗编辑全部预设与轮播池。
    expect(find.byKey(const ValueKey('wallpaper-setting-entry')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallpaper-collapsed-stack')),
        findsOneWidget);
    expect(find.text('壁纸库'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('wallpaper-setting-entry')));
    await t.pumpAndSettle();
    for (final preset in wallpaperPresets) {
      expect(find.byKey(ValueKey('library-wallpaper-${preset.id}')),
          findsOneWidget);
    }
    expect(find.byKey(const ValueKey('library-wallpaper-custom')),
        findsOneWidget);
    await t.tap(find.byTooltip('关闭壁纸库'));
    await t.pumpAndSettle();

    // Palette swatches share identical accent color across all 3 skins while
    // adapting material styling (flat-satin classic, optical rim liquidGlass, 3D orb nocturne).
    final accents = <Color>{};
    for (final skin in ['classic', 'blueGlass', 'nocturne']) {
      c.setAppearance(
          Appearance(themeStyle: skin, mode: 'light', palette: 'mint'),
          save: false);
      await t.pumpAndSettle();
      final dot = t.widget<Container>(find
          .descendant(
              of: find.byKey(const ValueKey('dot-mint')),
              matching: find.byType(Container))
          .first);
      final deco = dot.decoration! as BoxDecoration;
      final style =
          SurfaceStyle.of(t.element(find.byKey(const ValueKey('dot-mint'))));
      accents.add(style.accent);
      if (skin == 'classic') {
        expect(deco.boxShadow, isNull);
        expect((deco.gradient! as LinearGradient).colors.last, style.accent);
      } else if (skin == 'blueGlass') {
        expect(deco.boxShadow, isNotEmpty);
        expect((deco.border! as Border).top.width, closeTo(1.2, .01));
      } else {
        expect(deco.boxShadow, isNotEmpty);
        expect((deco.gradient! as LinearGradient).colors.length, 3);
      }
    }
    expect(accents.length, 1,
        reason: 'All 3 themes must resolve identical vibrant accent color');

    // 入口要真的通到当前壁纸库：分类页签、本地导入、当前壁纸名都在。
    c.setAppearance(
        c.appearance.copyWith(themeStyle: 'blueGlass', mode: 'light'),
        save: false);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
        find.byKey(const ValueKey('wallpaper-setting-entry')), 200,
        scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const ValueKey('wallpaper-setting-entry')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallpaper-tab-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallpaper-import')), findsOneWidget);

    // Nocturne light sheet popup stays translucent glass instead of ~95% solid white.
    expect(Nocturne.veilLight.a, lessThan(.80));
    expect(Nocturne.veilDeep.a, lessThan(.75));
  });

  testWidgets(
      'climate panel modes and seat controls match active theme and stay high contrast in light & dark',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway(), c = LauncherController(g);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    for (final skin in ['classic', 'blueGlass', 'nocturne']) {
      for (final dark in [false, true]) {
        c.setAppearance(
            Appearance(themeStyle: skin, mode: dark ? 'dark' : 'light'),
            save: false);
        await t.pumpWidget(LauncherApp(controller: c));
        await t.pumpAndSettle();
        showClimatePanel(t.element(find.byKey(const ValueKey('climate'))), c);
        await t.pumpAndSettle();

        // Climate mode pills unify on ChoiceButton in all 3 skins.
        expect(
            t.widget(find.byKey(const ValueKey('climate-mode-ac'))),
            isA<ChoiceButton>(),
            reason: '$skin/${dark ? 'dark' : 'light'} climate-mode-ac');

        // Seat buttons match active skin (LiquidMaterial only in blueGlass).
        final seatStep = find.byKey(const ValueKey('seat-driverHeat-1'));
        expect(seatStep, findsOneWidget);
        final hasLiquid = find
            .ancestor(of: seatStep, matching: find.byType(LiquidMaterial))
            .evaluate()
            .length;
        // Inside LauncherSheet (which has 1 LiquidMaterial in blueGlass), seat
        // button adds its own nested LiquidMaterial -> >= 2 in blueGlass, 0 elsewhere.
        expect(hasLiquid >= 2, skin == 'blueGlass',
            reason: '$skin/${dark ? 'dark' : 'light'} seat button LiquidMaterial');

        // Seat chip and footer text keep >= 4.5:1 contrast against the panel base.
        final s = SurfaceStyle.of(t.element(find.byType(SeatControls)));
        final panelBg = dark ? const Color(0xFF223041) : const Color(0xFFE6EDF2);
        for (final key in [
          'seat-chip-driverVent',
          'seat-chip-driverHeat',
          'seat-footer-driverVent',
          'seat-footer-driverHeat',
        ]) {
          final text = t.widget<Text>(find
              .descendant(
                  of: find.byKey(ValueKey(key)), matching: find.byType(Text))
              .first);
          expect(contrastRatio(text.style!.color!, panelBg),
              greaterThanOrEqualTo(4.5),
              reason: '$skin/${dark ? 'dark' : 'light'} $key (${text.style!.color}) vs $panelBg (s.dark=${s.dark})');
        }

        Navigator.of(t.element(find.byType(SeatControls))).pop();
        await t.pumpAndSettle();
      }
    }
    expect(t.takeException(), null);
  });
}
