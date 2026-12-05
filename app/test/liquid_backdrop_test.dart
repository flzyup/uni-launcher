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
                              dock: dock,
                              radius: 0,
                              shadow: false,
                              padding: EdgeInsets.zero,
                              child: child),
                        ]))))));
        await t.pumpAndSettle();
        // In lowPower mode, BackdropFilter is disabled to protect 820A GPU budget.
        expect(find.byType(BackdropFilter), findsNothing);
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
      expect(await render(dock: true), menu);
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
          // Opaque milk paint erases this color difference. Verify real raster
          // output, rather than just asserting an opacity constant.
          expect(pixel.r - pixel.g, greaterThan(dark ? .10 : .20));
        }
      }
      expect(t.takeException(), isNull);
    });
  }
}
