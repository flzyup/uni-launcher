import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/theme/liquid_backdrop.dart';
import 'package:uni_launcher/theme/wallpaper_brightness.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';

/// Degraded glass: the backdrop filter is suspended, so legibility comes from
/// the scrim (SurfaceStyle.stillGlassAlpha) instead.
SurfaceStyle _style(bool dark) => SurfaceStyle.from(
    Appearance(
        themeStyle: 'blueGlass',
        mode: dark ? 'dark' : 'light',
        glass: true),
    dark,
    lowPower: true);

Color _gray(double level) {
  final channel = (level * 255).round();
  return Color.fromARGB(255, channel, channel, channel);
}

Color _veiled(SurfaceStyle s, Color backdrop) => Color.alphaBlend(
    s.stillGlassVeil.withValues(alpha: s.stillGlassAlpha(srgbLuma(backdrop))),
    backdrop);

const _orange = Color(0xFFCA683A);

Future<Color> _centerPixel(GlobalKey boundary, WidgetTester t) async =>
    (await t.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary)
          .toImage();
      final data =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final index = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
      final result = Color.fromARGB(
          255, data.getUint8(index), data.getUint8(index + 1),
          data.getUint8(index + 2));
      image.dispose();
      return result;
    }))!;

const _card = GlassSurface(
    card: true,
    radius: 0,
    shadow: false,
    padding: EdgeInsets.zero,
    child: SizedBox.expand());

void main() {
  test('brightness level ignores one bright tile', () {
    final grid = WallpaperBrightness(10, 1,
        Float32List.fromList([.1, .1, .1, .1, .1, .1, .1, .1, .1, 1]));
    expect(grid.level(const Rect.fromLTRB(0, 0, 10, 1)), closeTo(.1, .001));
    expect(grid.level(const Rect.fromLTRB(9, 0, 10, 1)), 1);
  });

  for (final dark in [true, false]) {
    test('still glass scrim keeps muted ink readable in $dark', () {
      final s = _style(dark);
      for (var step = 0; step <= 20; step++) {
        final level = step / 20;
        expect(contrastRatio(s.muted, _veiled(s, _gray(level))),
            greaterThanOrEqualTo(4.5),
            reason: 'backdrop level $level');
      }
      // 壁纸本身够暗（深色墨水）或够亮（浅色墨水）时保持全透。
      expect(s.stillGlassAlpha(dark ? .2 : .9), 0);
      // 最坏情况压暗到和实时滤镜同一个水平。
      final worst = _veiled(s, _gray(dark ? 1 : 0));
      final live = LiquidBackdrop.of(dark).apply(_gray(dark ? 1 : 0));
      expect(
          (worst.computeLuminance() - live.computeLuminance()).abs(),
          lessThan(.02));
    });
  }

  for (final dark in [true, false]) {
    testWidgets(
        'degraded $dark glass stays translucent and readable over flat backdrops',
        (t) async {
      final s = _style(dark);
      final boundary = GlobalKey();
      Future<Color> pixel(
          {required bool card, required Color backdrop}) async {
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(s),
            home: Center(
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(fit: StackFit.expand, children: [
                          ColoredBox(color: backdrop),
                          if (card) _card else GlassSurface(sheet: true, radius: 0, shadow: false, padding: EdgeInsets.zero, child: const SizedBox.expand()),
                        ]))))));
        await t.pumpAndSettle();
        return _centerPixel(boundary, t);
      }

      for (final backdrop in [Colors.black, Colors.white, _orange]) {
        // 浮层背后是桌面内容，卡片背后是壁纸，没有亮度信息时都按最坏情况兜底。
        for (final card in [true, false]) {
          final p = await pixel(card: card, backdrop: backdrop);
          for (final ink in [s.text, s.muted, s.tintedText]) {
            expect(contrastRatio(ink, p), greaterThanOrEqualTo(4.5),
                reason: 'card=$card ink=$ink over $backdrop');
          }
        }
      }
      // 通透而不是实底：压暗之后橙色背景的颜色差仍然透得上来。
      final tinted = await pixel(card: true, backdrop: _orange);
      expect(tinted.r - tinted.g, greaterThan(dark ? .04 : .08));
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final dark in [true, false]) {
    testWidgets('degraded $dark card reads the wallpaper under itself',
        (t) async {
      final s = _style(dark);
      final sceneKey = GlobalKey(), boundary = GlobalKey();
      Future<Color> render(double level) async {
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(s),
            home: RepaintBoundary(
                key: boundary,
                child: Stack(key: sceneKey, fit: StackFit.expand, children: [
              const ColoredBox(color: _orange),
              WallpaperBrightnessScope(
                      brightness: WallpaperBrightness(4, 3,
                          Float32List.fromList(List.filled(12, level))),
                      photo: true,
                      canvas: Colors.black,
                      sceneKey: sceneKey,
                      child: Center(
                          child: SizedBox.square(
                              dimension: 120, child: _card))),
            ]))));
        await t.pumpAndSettle();
        return _centerPixel(boundary, t);
      }

      // 壁纸这一块对当前墨水是安全的：玻璃全透，看到的就是背景本身。
      final clear = await render(dark ? .1 : 1);
      expect((clear.r - _orange.r).abs(), lessThan(.03));
      expect((clear.g - _orange.g).abs(), lessThan(.03));
      // 壁纸这一块对当前墨水是危险的：压暗到文字可读。
      final dim = await render(dark ? 1 : 0);
      for (final ink in [s.text, s.muted]) {
        expect(contrastRatio(ink, dim), greaterThanOrEqualTo(4.5),
            reason: '$ink');
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
