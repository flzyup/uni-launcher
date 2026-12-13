import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/dock_music_progress_background.dart';
import 'fake_gateway.dart';

/// 底栏音乐条那一块：暗夜深色走烟雾流体，其余一律细渐变填充。
///
/// 2026-11-13 实车反馈「拨开关还是老进度条」——原因是流体被帧预算降级
/// （`SurfaceStyle.lowPower`）一并关掉了，而用户看到的现象正是「和另外两套皮肤
/// 一样的进度条」。这里把几条都钉住：暗夜深色即使降级也要出流体；浅色就是
/// 原来的进度条、相当于关掉烟雾流动（2026-11-19 用户定的），只是刀口颜色跟着
/// 主题色走；其他皮肤仍是细渐变。
void main() {
  Future<CustomPainter> painterOf(WidgetTester t, Appearance look) async {
    t.view.physicalSize = const Size(1600, 96);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'positionMs': 60000,
      'durationMs': 269000,
      'playing': true,
      'canNext': true,
      'canPrevious': true,
      'canToggle': true,
    };
    final c = LauncherController(g);
    await c.initialize();
    c.setAppearance(look, save: false);
    final style = SurfaceStyle.from(look, true,
        lowPower: look.themeStyle == 'nocturne' && _lowPower);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: Scaffold(
            body: SizedBox(
                width: 1600, height: 96, child: BottomDock(controller: c)))));
    // 等 shader 那一次异步加载落定。
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    final found =
        find.byKey(const ValueKey('dock-music-progress'), skipOffstage: false);
    final painter = t.widget<CustomPaint>(found).painter!;
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
    return painter;
  }

  testWidgets('暗夜降级时仍然画烟雾流体（不被帧预算关掉）', (t) async {
    _lowPower = true;
    final painter = await painterOf(
        t, const Appearance(mode: 'dark', themeStyle: 'nocturne'));
    expect(painter.runtimeType.toString(), '_FluidPainter');
  });

  testWidgets('暗夜正常档也是流体', (t) async {
    _lowPower = false;
    final painter = await painterOf(
        t, const Appearance(mode: 'dark', themeStyle: 'nocturne'));
    expect(painter.runtimeType.toString(), '_FluidPainter');
  });

  testWidgets('暗夜浅色就是原来的进度条（烟雾不生效）', (t) async {
    _lowPower = false;
    final painter = await painterOf(
        t, const Appearance(mode: 'light', themeStyle: 'nocturne'));
    expect(painter.runtimeType.toString(), '_DockMusicProgressPainter');
  });

  testWidgets('其他皮肤浅色仍是细渐变', (t) async {
    _lowPower = false;
    final painter = await painterOf(
        t, const Appearance(mode: 'light', themeStyle: 'classic'));
    expect(painter.runtimeType.toString(), '_DockMusicProgressPainter');
  });

  testWidgets('液态玻璃深浅模式均采用动态垂直水波浪与棱镜散射进度样式', (t) async {
    _lowPower = false;
    for (final mode in ['light', 'dark']) {
      t.view.physicalSize = const Size(1600, 96);
      t.view.devicePixelRatio = 1;
      final g = FakeGateway();
      g.state['media'] = {
        ...(g.state['media'] as Map<String, dynamic>),
        'positionMs': 110000,
        'durationMs': 269000,
        'playing': true,
        'canNext': true,
        'canPrevious': true,
        'canToggle': true,
      };
      final c = LauncherController(g);
      await c.initialize();
      final look = Appearance(mode: mode, themeStyle: 'blueGlass');
      c.setAppearance(look, save: false);
      final style = SurfaceStyle.from(look, mode == 'dark');
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(style),
          home: Scaffold(
              body: SizedBox(
                  width: 1600, height: 96, child: BottomDock(controller: c)))));
      // Advance multiple frames to exercise dynamic vertical wave, wandering
      // light beam, and prismatic color ray scattering across retarget cycles.
      for (var i = 0; i < 24; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
      final found = find.byKey(const ValueKey('dock-music-progress'),
          skipOffstage: false);
      final painter = t.widget<CustomPaint>(found).painter!;
      expect(painter.runtimeType.toString(), '_LiquidGlassShaderPainter');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await g.dispose();
    }
  });

  testWidgets('四种液态玻璃样式 A/B/C/D 与跨主题自选样式均正确映射到对应着色器或画笔', (t) async {
    _lowPower = false;
    final expected = <(String, String)>[
      ('prismWave', '_LiquidGlassShaderPainter'),
      ('meniscusLens', '_LiquidGlassShaderPainter'),
      ('causticSilk', '_LiquidGlassShaderPainter'),
      ('crystalBevel', '_LiquidGlassShaderPainter'),
      ('fluid', '_FluidPainter'),
      ('gradient', '_DockMusicProgressPainter'),
    ];
    for (final (styleId, painterName) in expected) {
      final base = const Appearance(mode: 'light', themeStyle: 'classic')
          .copyWith(dockMusicProgressStyle: styleId)
          .withThemeStyle('blueGlass');
      expect(base.effectiveDockMusicProgressStyle, styleId);
      final painter = await painterOf(t, base);
      expect(painter.runtimeType.toString(), painterName,
          reason: 'style=$styleId');
    }
  });

  testWidgets('进度效果预览按 0% 到 100% 单向缓慢递增循环，低功耗下经典流光仍走动且不倒退', (t) async {
    DockMusicProgressBackground.animatePreviewInWidgetTests = true;
    addTearDown(() =>
        DockMusicProgressBackground.animatePreviewInWidgetTests = false);
    final style = SurfaceStyle.from(
        const Appearance(mode: 'dark', themeStyle: 'classic'), true,
        lowPower: true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: const Scaffold(
            body: Center(
                child: SizedBox(
                    width: 480,
                    height: 46,
                    child: DockMusicProgressBackground(
                        enabled: true,
                        progressStyle: 'gradient',
                        explicitStyle: true,
                        previewMode: true,
                        media: {
                          'playing': true,
                          'positionMs': 142000,
                          'durationMs': 245000,
                        },
                        child: SizedBox.expand()))))));

    double readProgress() {
      final paint = t.widget<CustomPaint>(
          find.byKey(const ValueKey('dock-music-progress')));
      return (paint.painter! as dynamic).drive.progress as double;
    }

    final samples = <double>[];
    for (var i = 0; i < 260; i++) {
      await t.pump(const Duration(milliseconds: 50));
      samples.add(readProgress());
    }
    var wraps = 0;
    for (var i = 1; i < samples.length; i++) {
      if (samples[i] < samples[i - 1]) {
        // 仅允许在接近 100% 时从头回到 0%，不允许中途平滑倒退。
        expect(samples[i - 1], greaterThan(.85));
        expect(samples[i], lessThan(.15));
        wraps++;
      } else {
        expect(samples[i], greaterThanOrEqualTo(samples[i - 1]));
      }
    }
    expect(samples.toSet().length, greaterThan(10));
    expect(wraps, greaterThanOrEqualTo(1));
  });
}

bool _lowPower = false;
