import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/spec_panel.dart';
import 'package:uni_launcher/widgets/liquid_material.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/screens/settings_screen.dart';
import 'fake_gateway.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('glass backdrop is stable throughout page reveal in $dark',
        (t) async {
      final animation = AnimationController(vsync: t, value: .1);
      final boundary = GlobalKey();
      final style = SurfaceStyle.from(
          Appearance(
              themeStyle: 'blueGlass',
              mode: dark ? 'dark' : 'light',
              glass: true),
          dark,
          lowPower: false);
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(style),
          home: Center(
              child: RepaintBoundary(
                  key: boundary,
                  child: SizedBox(
                      width: 160,
                      height: 160,
                      child: Stack(fit: StackFit.expand, children: [
                        const ColoredBox(color: Color(0xFFCA683A)),
                        LiquidReveal(
                            opacity: animation,
                            child: const GlassSurface(
                                radius: 0,
                                shadow: false,
                                padding: EdgeInsets.all(30),
                                child: GlassSurface(
                                    padding: EdgeInsets.zero,
                                    child: Center(child: Text('设置'))))),
                      ]))))));
      final samples = <Color>[];
      for (final value in [.1, .5, .99, 1.0]) {
        animation.value = value;
        await t.pump();
        // The material's only live sample must have no opacity ancestor.
        final blur = find.byKey(const ValueKey('liquid-live-backdrop'));
        expect(blur, findsOneWidget);
        expect(
            find.ancestor(
                of: blur,
                matching: find.byWidgetPredicate(
                    (w) => w is FadeTransition && w.opacity.value < 1)),
            findsNothing);
        samples.add((await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
          final bytes =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final index = (80 * image.width + 15) * 4;
          final color = Color.fromARGB(255, bytes.getUint8(index),
              bytes.getUint8(index + 1), bytes.getUint8(index + 2));
          image.dispose();
          return color;
        }))!);
      }
      expect(samples.toSet(), hasLength(1),
          reason: 'Completing fade must not replace glass with milk/black');
      await t.pumpWidget(const SizedBox());
      animation.dispose();
    });

    testWidgets('settings shell keeps live material outside page fade in $dark',
        (t) async {
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 1;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      final gateway = FakeGateway();
      final c = LauncherController(gateway);
      await c.initialize();
      c.setAppearance(
          Appearance(themeStyle: 'blueGlass', mode: dark ? 'dark' : 'light'));
      await t.pumpWidget(LauncherApp(controller: c));
      await t.pump(const Duration(milliseconds: 500));
      await c.openSettings();
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      final settings = find.byType(SettingsScreen);
      expect(find.ancestor(of: settings, matching: find.byType(LiquidReveal)),
          findsOneWidget);
      expect(
          find.ancestor(
              of: settings,
              matching: find.byWidgetPredicate(
                  (w) => w is FadeTransition && w.opacity.value < 1)),
          findsNothing);
      await t.pump(const Duration(milliseconds: 150));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await gateway.dispose();
    });

    testWidgets('menu, dock and nested panel glass stay consistent in $dark',
        (t) async {
      final style = SurfaceStyle.from(
          Appearance(
              themeStyle: 'blueGlass',
              mode: dark ? 'dark' : 'light',
              glass: true),
          dark,
          lowPower: true);
      final boundary = GlobalKey();
      Future<Color> render(
          {bool sheet = false,
          bool card = false,
          bool dock = false,
          int groups = 0,
          Color backdrop = const Color(0xFFCA683A)}) async {
        Widget child = const SizedBox.expand();
        for (var i = 0; i < groups; i++) {
          child = SpecPanel(child: child);
        }
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(style),
            home: Center(
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(fit: StackFit.expand, children: [
                          ColoredBox(color: backdrop),
                          GlassSurface(
                              sheet: sheet,
                              card: card,
                              dock: dock,
                              radius: 0,
                              shadow: false,
                              padding: EdgeInsets.zero,
                              child: child),
                        ]))))));
        await t.pumpAndSettle();
        // 底栏不铺色板，壁纸直接透出来，所以没有磨砂层。
        // 其余表面降档仍保留同一层 BackdropFilter，只是挂起采样。
        if (!dock) expect(find.byType(BackdropFilter), findsWidgets);
        return (await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final index = (60 * image.width + 60) * 4;
          final result = Color.fromARGB(255, data.getUint8(index),
              data.getUint8(index + 1), data.getUint8(index + 2));
          image.dispose();
          return result;
        }))!;
      }

      final menu = await render(sheet: true);
      // 底栏背景就是后面的壁纸，中心像素应是垫底的颜色，而不是磨砂板。
      expect(await render(dock: true), const Color(0xFFCA683A));
      expect(await render(), menu);
      for (final background in [
        Colors.black,
        Colors.white,
        const Color(0xFFCA683A)
      ]) {
        final pixel = await render(groups: 2, backdrop: background);
        for (final foreground in [style.text, style.muted, style.tintedText]) {
          expect(contrastRatio(foreground, pixel), greaterThanOrEqualTo(4.5));
        }
      }

      // 降级不退成实底：卡片压暗之后，橙色背景的颜色差仍然透得上来；
      // 没有亮度信息时按最坏情况压暗，94% 磨砂底下这个差值是负的。
      final tinted = await render(card: true, backdrop: const Color(0xFFCA683A));
      expect(tinted.r - tinted.g, greaterThan(dark ? .04 : .08),
          reason: 'quality fallback turned the glass into a solid block');
      expect(t.takeException(), isNull);
    });
  }
  for (final dark in [false, true]) {
    testWidgets(
        'regular $dark material preserves backdrop color and readable ink',
        (t) async {
      final style = SurfaceStyle.from(
          Appearance(
              themeStyle: 'blueGlass',
              mode: dark ? 'dark' : 'light',
              glass: true),
          dark);
      final boundary = GlobalKey();
      for (final color in [
        Colors.black,
        Colors.white,
        const Color(0xFFCA683A)
      ]) {
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(style),
            home: Center(
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(fit: StackFit.expand, children: [
                          ColoredBox(color: color),
                          const GlassSurface(
                              card: true,
                              radius: 0,
                              shadow: false,
                              padding: EdgeInsets.zero,
                              child: SizedBox.expand()),
                        ]))))));
        await t.pumpAndSettle();
        final pixel = (await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final index = (60 * image.width + 60) * 4;
          final color = Color.fromARGB(255, data.getUint8(index),
              data.getUint8(index + 1), data.getUint8(index + 2));
          image.dispose();
          return color;
        }))!;
        expect(contrastRatio(style.text, pixel), greaterThanOrEqualTo(4.5));
        expect(contrastRatio(style.muted, pixel), greaterThanOrEqualTo(4.5));
        expect(
            contrastRatio(style.tintedText, pixel), greaterThanOrEqualTo(4.5));
        if (color == const Color(0xFFCA683A)) {
          // 实时玻璃默认走降级遮罩。橙色仍透上来，不会变成实色块。
          expect(pixel.r - pixel.g, greaterThan(dark ? .04 : .08));
        }
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
      'dock background renders translucent per-theme surface when enabled while default stays transparent',
      (t) async {
    const backdrop = Color(0xFFCA683A);
    for (final theme in Appearance.themeStyles) {
      for (final dark in [true, false]) {
        final style = SurfaceStyle.from(
            Appearance(themeStyle: theme, glass: true), dark);
        final boundary = GlobalKey();
        Future<Color> sample({required bool dockBackground}) async {
          await t.pumpWidget(MaterialApp(
              theme: launcherTheme(style),
              home: Center(
                  child: RepaintBoundary(
                      key: boundary,
                      child: SizedBox(
                          width: 160,
                          height: 96,
                          child: Stack(fit: StackFit.expand, children: [
                            const ColoredBox(color: backdrop),
                            GlassSurface(
                                dock: true,
                                dockFramed: true,
                                dockBackground: dockBackground,
                                radius: 24,
                                shadow: false,
                                padding: EdgeInsets.zero,
                                child: const SizedBox.expand()),
                          ]))))));
          await t.pumpAndSettle();
          return (await t.runAsync(() async {
            final image = await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            final index = (48 * image.width + 80) * 4;
            final pixel = Color.fromARGB(255, data.getUint8(index),
                data.getUint8(index + 1), data.getUint8(index + 2));
            image.dispose();
            return pixel;
          }))!;
        }

        // 默认不开启底栏背景：保持全透，直接透出壁纸。
        expect(await sample(dockBackground: false), backdrop,
            reason: '$theme/$dark default dock should stay transparent');

        // 开启底栏背景后：拥有贴合当前主题的底色，同时不会糊成实底，壁纸仍透过显现。
        final tinted = await sample(dockBackground: true);
        expect(tinted, isNot(backdrop),
            reason: '$theme/$dark enabled dock should paint a surface');
        expect(tinted.r - tinted.g, greaterThan(.12),
            reason: '$theme/$dark enabled dock must stay translucent');
      }
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('zero-radius liquid glass card retains four-sided specular border',
      (t) async {
    for (final dark in [true, false]) {
      final styleZero = SurfaceStyle.from(
          const Appearance(themeStyle: 'blueGlass', radius: 0, glass: true),
          dark);
      final styleOne = SurfaceStyle.from(
          const Appearance(themeStyle: 'blueGlass', radius: 1, glass: true),
          dark);
      final boundary = GlobalKey();
      Future<List<double>> sampleEdges(SurfaceStyle style, double r) async {
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(style),
            home: Center(
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(fit: StackFit.expand, children: [
                          ColoredBox(color: dark ? Colors.black : Colors.white),
                          GlassSurface(
                              card: true,
                              radius: r,
                              shadow: false,
                              padding: EdgeInsets.zero,
                              child: const SizedBox.expand()),
                        ]))))));
        await t.pumpAndSettle();
        return (await t.runAsync(() async {
          final image = await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          double lum(int x, int y) {
            final index = (y * image.width + x) * 4;
            return Color.fromARGB(255, data.getUint8(index),
                    data.getUint8(index + 1), data.getUint8(index + 2))
                .computeLuminance();
          }

          double deltaFrom(double base, List<(int, int)> pts) => pts
              .map((p) => (lum(p.$1, p.$2) - base).abs())
              .reduce(math.max);

          final interior = lum(60, 60);
          final result = [
            deltaFrom(interior, [(60, 0), (60, 1), (60, 2)]), // top
            deltaFrom(interior, [(0, 60), (1, 60), (2, 60)]), // left
            deltaFrom(interior, [(117, 60), (118, 60), (119, 60)]), // right
            deltaFrom(interior, [(60, 117), (60, 118), (60, 119)]), // bottom
          ];
          image.dispose();
          return result;
        }))!;
      }

      final edgesZero = await sampleEdges(styleZero, 0);
      final edgesOne = await sampleEdges(styleOne, 1);
      for (var i = 0; i < 4; i++) {
        expect(edgesZero[i], greaterThan(.004),
            reason: 'dark=$dark edge[$i] must remain visible at radius=0');
        expect(edgesZero[i], closeTo(edgesOne[i], .02),
            reason: 'dark=$dark edge[$i] at radius=0 should match radius=1');
      }
    }
    expect(t.takeException(), isNull);
  });
}
