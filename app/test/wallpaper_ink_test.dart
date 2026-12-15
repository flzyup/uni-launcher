import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/theme/wallpaper_brightness.dart';
import 'package:uni_launcher/widgets/scene_background.dart';

void main() {
  testWidgets('dock ink follows the shore under each control, not the whole photo',
      (t) async {
    // 雪山晴岚：整图偏亮，底栏左侧是暗岸，右侧是亮水面。
    const appearance = Appearance(wallpaper: 'alpine', mode: 'light');
    expect(appearance.backgroundIsDark(false), isFalse);

    t.view.physicalSize = const Size(800, 450);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final scene = GlobalKey();
    // 16:9 grid so BoxFit.cover does not crop the dark shore off the left.
    const columns = 32, rows = 18;
    final levels = Float32List(columns * rows);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        levels[y * columns + x] = x < 8 ? 0.18 : 0.62;
      }
    }
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(appearance, false)),
      home: Center(
        child: SizedBox(
        width: 640,
        height: 360,
        child: Stack(
          key: scene,
          fit: StackFit.expand,
          children: [
            WallpaperBrightnessScope(
              brightness: WallpaperBrightness(columns, rows, levels),
              photo: true,
              canvas: const Color(0xFF000000),
              sceneKey: scene,
              child: Stack(children: [
                Positioned(
                  left: 8,
                  top: 300,
                  width: 72,
                  height: 40,
                  child: WallpaperInk(
                    appearance: appearance,
                    child: const SizedBox.expand(
                        child: Text('nav', key: ValueKey('nav'))),
                  ),
                ),
                Positioned(
                  left: 360,
                  top: 300,
                  width: 72,
                  height: 40,
                  child: WallpaperInk(
                    appearance: appearance,
                    child: const SizedBox.expand(
                        child: Text('lake', key: ValueKey('lake'))),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
      ),
    ));
    await t.pumpAndSettle();

    final nav = DefaultTextStyle.of(t.element(find.byKey(const ValueKey('nav'))))
        .style
        .color!;
    final lake =
        DefaultTextStyle.of(t.element(find.byKey(const ValueKey('lake'))))
            .style
            .color!;
    expect(nav.computeLuminance(), greaterThan(.7),
        reason: 'dark shore needs light ink');
    expect(lake.computeLuminance(), lessThan(.3),
        reason: 'bright water keeps dark ink');
  });
}
