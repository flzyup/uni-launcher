import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/screens/settings_screen.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/climate_panel.dart';
import 'package:uni_launcher/widgets/dock_nav_icons.dart';
import 'package:uni_launcher/widgets/file_transfer_popup.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/launcher_dialog.dart';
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
    final closeBtn = t.getRect(find.byKey(const ValueKey('apps-close')));
    final pills = t.getRect(find.byKey(const ValueKey('apps-disabled')));
    final title = t.getRect(find.text('全部应用'));

    expect(find.byKey(const ValueKey('apps-show-system')), findsNothing);
    expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing,
        reason: '全部应用属弹窗式全屏层，使用右上角 X 关闭而非左上角返回键');
    expect(title.left - sheet.left, greaterThanOrEqualTo(24));
    expect(title.top - sheet.top, greaterThanOrEqualTo(18));
    expect(closeBtn.left, greaterThan(pills.right));
    expect(closeBtn.center.dy, closeTo(title.center.dy, 4));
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
      }
      await t.pumpAndSettle();
      if (skin == 'nocturne') {
        expect(find.byKey(const ValueKey('border-beam-switch')), findsOneWidget);
        expect(find.byKey(const ValueKey('glass-switch')), findsNothing);
      } else if (skin == 'blueGlass') {
        expect(find.byKey(const ValueKey('glass-switch')), findsOneWidget);
        expect(find.byKey(const ValueKey('border-beam-switch')), findsNothing);
      } else {
        expect(find.byKey(const ValueKey('glass-switch')), findsNothing);
        expect(find.byKey(const ValueKey('border-beam-switch')), findsNothing);
      }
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
    c.tab('wallpaper');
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
    expect(find.byKey(const ValueKey('wallpaper-import')), findsOneWidget);
    await t.tap(find.byTooltip('关闭壁纸库'));
    await t.pumpAndSettle();

    // Palette swatches live on 主题外观; wallpaper entry lives on 壁纸屏保.
    c.tab('appearance');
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
    c.tab('wallpaper');
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
        find.byKey(const ValueKey('wallpaper-setting-entry')), 200,
        scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const ValueKey('wallpaper-setting-entry')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('wallpaper-tab-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallpaper-import')), findsOneWidget);

    // Nocturne light sheet/page popups use high-opacity cool frosted surface
    // (no blur on Nocturne) so underlying map labels and lyrics cannot bleed through.
    expect(Nocturne.veilLight.a, greaterThanOrEqualTo(.94));
    expect(Nocturne.veilDeep.a, greaterThanOrEqualTo(.92));
    expect(Nocturne.pageLight.a, greaterThanOrEqualTo(.94));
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

  testWidgets(
      'nocturne buttons unify radius & crisp tint while light links keep >= 4.5 contrast in all 3 skins',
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
        final mode = dark ? 'dark' : 'light';
        c.setAppearance(Appearance(themeStyle: skin, mode: mode, radius: 24),
            save: false);
        await t.pumpWidget(LauncherApp(controller: c));
        await t.pumpAndSettle();
        c.openSettings();
        await t.pumpAndSettle();

        final s = SurfaceStyle.of(
            t.element(find.byType(AppearanceSettings)));
        for (final label in ['日夜联动']) {
          final txt = t.widget<Text>(find.text(label));
          expect(txt.style?.color, s.tintedText,
              reason: '$skin/$mode $label accent ink');
          expect(contrastRatio(txt.style!.color!, s.contrastBase),
              greaterThanOrEqualTo(4.5),
              reason: '$skin/$mode $label contrast');
        }
        c.tab('wallpaper');
        await t.pumpAndSettle();
        final wallpaperInk = t.widget<Text>(find.text('壁纸库'));
        expect(wallpaperInk.style?.color, s.tintedText,
            reason: '$skin/$mode 壁纸库 accent ink');
        expect(contrastRatio(wallpaperInk.style!.color!, s.contrastBase),
            greaterThanOrEqualTo(4.5),
            reason: '$skin/$mode 壁纸库 contrast');
        c.tab('appearance');
        await t.pumpAndSettle();

        if (skin == 'nocturne') {
          final styleDecor = t
              .widget<DecoratedBox>(find
                  .descendant(
                      of: find.byKey(const ValueKey('theme-style-nocturne')),
                      matching: find.byType(DecoratedBox))
                  .first)
              .decoration as BoxDecoration;
          final modeDecor = t
              .widget<DecoratedBox>(find
                  .descendant(
                      of: find.byKey(ValueKey('mode-$mode')),
                      matching: find.byType(DecoratedBox))
                  .first)
              .decoration as BoxDecoration;
          final paletteDecor = t
              .widget<DecoratedBox>(find
                  .descendant(
                      of: find.byKey(const ValueKey('palette-mint')),
                      matching: find.byType(DecoratedBox))
                  .first)
              .decoration as BoxDecoration;

          expect(styleDecor.borderRadius, BorderRadius.circular(s.controlRadius),
              reason: 'nocturne/$mode 主题样式 corner radius matches controlRadius');
          expect(modeDecor.borderRadius, BorderRadius.circular(s.controlRadius),
              reason: 'nocturne/$mode 主题风格 corner radius matches controlRadius');
          expect(
              paletteDecor.borderRadius, BorderRadius.circular(s.controlRadius),
              reason: 'nocturne/$mode 主题配色 corner radius matches controlRadius');
          // 主题样式已与主题风格统一走 ChoiceKind.filled，两者选中态装饰完全一致；
          // 仅主题配色色卡保持 tinted（无外发光）。
          expect(styleDecor.gradient, modeDecor.gradient,
              reason: 'nocturne/$mode 主题样式 matches 主题风格 ChoiceKind.filled');
          expect(paletteDecor.boxShadow, isNull,
              reason: 'nocturne/$mode palette choice must not cast blurry glow');
        }
      }
    }
    expect(t.takeException(), null);
  });

  testWidgets(
      'back buttons, close X actions, and all-apps enabled tab follow active theme',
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

    for (final skin in Appearance.themeStyles) {
      c.setAppearance(Appearance(themeStyle: skin, mode: 'dark', glass: true),
          save: false);
      c.openSettings();
      await t.pumpWidget(LauncherApp(controller: c));
      await t.pumpAndSettle();

      final backBtn = t.widget<DesignCircleButton>(
          find.byKey(const ValueKey('settings-back')));
      final backStyle = SurfaceStyle.of(
          t.element(find.byKey(const ValueKey('settings-back'))));
      expect(backBtn.borderRadius, BorderRadius.circular(backStyle.controlRadius),
          reason: '$skin settings back button uses themed controlRadius');

      c.home();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('all-apps')));
      await t.pumpAndSettle();

      expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
      final appsClose = t.widget<IconAction>(find.byKey(const ValueKey('apps-close')));
      expect(appsClose.icon, Icons.close);
      expect(appsClose.soft, isTrue);
      final appsStyle =
          SurfaceStyle.of(t.element(find.byKey(const ValueKey('apps-enabled'))));

      final enabledBox = t.widget<AnimatedContainer>(find.descendant(
          of: find.byKey(const ValueKey('apps-enabled')),
          matching: find.byType(AnimatedContainer)));
      final enabledDecor = enabledBox.decoration! as BoxDecoration;
      if (appsStyle.liquidGlass) {
        expect(enabledDecor.border, isNotNull,
            reason: 'liquidGlass enabled tab keeps themed accent border');
      } else if (appsStyle.nocturne) {
        expect(enabledDecor.gradient, isNotNull,
            reason: 'nocturne enabled tab uses accent gradient fill');
      } else {
        expect(enabledDecor.color, appsStyle.accent,
            reason: 'classic enabled tab uses accent fill');
      }
      // Second tap on dock all-apps toggles All Apps off without stacking.
      await t.tap(find.byKey(const ValueKey('all-apps')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('apps-panel')), findsNothing);
    }

    // Fallback recents toggles on/off without stacking and closes via top-right X.
    g.state['globalDock'] = {
      ...(g.state['globalDock'] as Map),
      'recentsReady': true,
    };
    g.stream.add(Map.of(g.state));
    await t.pump();
    c.onOpenRecentsRequested?.call();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('recents-page-material')), findsOneWidget);
    c.onOpenRecentsRequested?.call();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('recents-page-material')), findsNothing);

    c.onOpenRecentsRequested?.call();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('recents-page-material')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('recent-tasks-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('recents-page-material')), findsNothing);

    // Opening All Apps while fallback recents is open replaces recents cleanly.
    c.onOpenRecentsRequested?.call();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('all-apps')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('recents-page-material')), findsNothing);
    expect(find.byKey(const ValueKey('apps-panel')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('apps-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('apps-panel')), findsNothing);

    // Close buttons across music player, vehicle, file transfer, climate, and compact sheets
    // all share IconAction(icon: Icons.close, soft: true).
    c.setAppearance(
        const Appearance(themeStyle: 'blueGlass', mode: 'dark', glass: true),
        save: false);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('music-info')));
    await t.pumpAndSettle();
    final musicClose =
        t.widget<IconAction>(find.byKey(const ValueKey('card-focus-close')));
    expect(musicClose.icon, Icons.close);
    expect(musicClose.soft, isTrue);
    await t.tap(find.byKey(const ValueKey('card-focus-close')));
    await t.pumpAndSettle();

    final s = SurfaceStyle.from(c.appearance, true);
    await t.pumpWidget(host(
        s,
        Builder(
            builder: (context) => TextButton(
                  onPressed: () => showVehiclePanel(context, c),
                  child: const Text('open-vehicle'),
                ))));
    await t.pumpAndSettle();
    await t.tap(find.text('open-vehicle'));
    await t.pumpAndSettle();
    final vehicleClose = t.widget<IconAction>(find.ancestor(
        of: find.byTooltip('关闭车辆信息'), matching: find.byType(IconAction)));
    expect(vehicleClose.icon, Icons.close);
    expect(vehicleClose.soft, isTrue);
    await t.tap(find.byTooltip('关闭车辆信息'));
    await t.pumpAndSettle();

    await t.pumpWidget(host(
        s,
        Builder(
            builder: (context) => Column(mainAxisSize: MainAxisSize.min, children: [
                  TextButton(
                      onPressed: () => showClimatePanel(context, c),
                      child: const Text('open-climate')),
                  TextButton(
                      onPressed: () => showFileTransferPopup(context, c),
                      child: const Text('open-transfer')),
                  TextButton(
                      onPressed: () => showLauncherSheet<void>(
                            context,
                            title: '测试',
                            closeLabel: '关闭测试弹窗',
                            width: 480,
                            compact: true,
                            builder: (_) => const SizedBox(height: 80),
                          ),
                      child: const Text('open-compact')),
                ]))));
    await t.pumpAndSettle();

    for (final (trigger, tip) in [
      ('open-climate', '关闭空调'),
      ('open-transfer', '关闭传文件'),
      ('open-compact', '关闭测试弹窗'),
    ]) {
      await t.tap(find.text(trigger));
      await t.pumpAndSettle();
      final closeAction = t.widget<IconAction>(
          find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconAction)));
      expect(closeAction.icon, Icons.close, reason: '$trigger close icon');
      expect(closeAction.soft, isTrue, reason: '$trigger close soft theme surface');
      await t.tap(find.byTooltip(tip));
      await t.pumpAndSettle();
    }
    expect(t.takeException(), null);
  });

  testWidgets(
      'dock bare nav adapts to wallpaper across all 3 skins and nocturne light retains porcelain contrast',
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

    for (final skin in Appearance.themeStyles) {
      c.setAppearance(
          Appearance(
              themeStyle: skin,
              mode: 'light',
              wallpaper: 'live_starrails',
              dockBackground: false),
          save: false);
      await t.pumpWidget(LauncherApp(controller: c));
      await t.pumpAndSettle();

      final appsIcon = t.widget<NavAppsDotsIcon>(find.byType(NavAppsDotsIcon));
      expect(contrastRatio(appsIcon.color, Colors.black), greaterThanOrEqualTo(4.5),
          reason: '$skin light dock nav must flip to light ink on dark wallpaper');

      final backIcon = t.widget<NavChevronIcon>(find.byType(NavChevronIcon));
      expect(contrastRatio(backIcon.color, Colors.black), greaterThanOrEqualTo(4.5),
          reason: '$skin light dock back icon must be readable on dark wallpaper');
    }

    expect(Nocturne.surfaceOnGlass.a, greaterThanOrEqualTo(.85));
    expect(Nocturne.softOnGlass.a, greaterThanOrEqualTo(.70));
    expect(t.takeException(), null);
  });
}
