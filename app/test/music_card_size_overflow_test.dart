import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/model/music_card_spec.dart';

import 'fake_gateway.dart';

/// 音乐卡不能溢出：编辑态与「12 格宽的矮卡」两处都是实车/预览里踩过的坑
/// （2026-11-27 用户截图：4×4、5×4 出黄黑溢出条，12×1~12×5 版式整块错位）。
///
/// 1. 编辑态在卡顶压了一条 64 画布的拖动条，内容区比网格算出来的矮一截；
///    稿子档原来硬塞 3 行歌词（约 90~123 画布），窗口只剩七十来画布就顶破。
/// 2. `w ≥ 12` 原本无条件走铺满档（稿子 f5 的大封面 + 大歌词），矮卡塞不进去。
///    现在只有 12×6 才是铺满，其余按普通分档，很宽的矮卡（w ≥ 9 且 h ≥ 4）
///    走两列档。
Future<LauncherController> pumpMusicCard(
    WidgetTester t, int w, int h, bool editing, Size screen) async {
  t.view.physicalSize = screen;
  t.view.devicePixelRatio = 1;
  final g = FakeGateway();
  g.state = {
    ...g.state,
    'demo': false,
    'media': {
      ...g.state['media'] as Map<String, dynamic>,
      'actionCaps': {'favorite': true, 'playMode': true},
    },
  };
  final c = LauncherController(g);
  await c.initialize();
  await c.switchPage(0);
  c.cards = [LauncherCard('m', 'music', '音乐', 0, 0, w, h, 0)];
  await t.pumpWidget(LauncherApp(controller: c));
  await t.pump(const Duration(milliseconds: 300));
  if (editing) {
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 300));
  }
  return c;
}

void main() {
  // 车机 1600×900 画布：卡片按网格算出来的高度最小的一档。
  const screen = Size(1600, 900);

  for (final (w, h) in const [(4, 4), (5, 4), (4, 5), (5, 5)]) {
    testWidgets('编辑态 $w×$h 不出溢出条', (t) async {
      final c = await pumpMusicCard(t, w, h, true, screen);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });
  }

  for (final h in [1, 2, 3, 4, 5, 6]) {
    testWidgets('12×$h 不出溢出条', (t) async {
      for (final editing in [false, true]) {
        final c = await pumpMusicCard(t, 12, h, editing, screen);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        c.dispose();
      }
    });
  }

  // 大卡档（w ≥ 8 且 h ≥ 5）：整块是播放页那套版式，按 980×600 排好后等比
  // 缩进卡里。窄卡（8 格）的高度余量最小，编辑态又被拖动条压掉 53 画布，
  // 这两处最容易顶破，一并扫一遍。
  for (final (w, h) in const [(8, 5), (8, 6), (10, 5), (12, 5)]) {
    testWidgets('大卡档 $w×$h 不出溢出条', (t) async {
      for (final editing in [false, true]) {
        final c = await pumpMusicCard(t, w, h, editing, screen);
        expect(t.takeException(), isNull);
        if (!editing) {
          // 播放页那套控制键应该在卡里出现（不是两列档的三键）。
          expect(find.byKey(const ValueKey('music-player-toggle')),
              findsOneWidget);
        }
        await t.pumpWidget(const SizedBox());
        c.dispose();
      }
    });
  }

  test('12 格宽：只有 12×6 是铺满，其余回落到普通分档', () {
    expect(() => solveMusicCard(w: 12, h: 6), throwsAssertionError);
    expect(solveMusicCard(w: 12, h: 1).layout, MusicCardLayout.bare);
    expect(solveMusicCard(w: 12, h: 2).layout, MusicCardLayout.compact);
    expect(solveMusicCard(w: 12, h: 3).layout, MusicCardLayout.standard);
    // 很宽的矮卡走两列档：稿子档排出来右边整片空（出图确认过）。
    expect(solveMusicCard(w: 12, h: 4).layout, MusicCardLayout.twoColumn);
    // 12×5 起走大卡档（铺满页版式缩放居中）。
    expect(solveMusicCard(w: 12, h: 5).layout, MusicCardLayout.stage);
  });

  // 用户 2026-11-28：3×5 起稿子档的传输键不再和频谱挤同一行，改成歌词
  // 下面单独一排。编辑态内容区被拖动条压掉 53 画布，最容易顶破，一起扫。
  for (final (w, h) in const [(3, 5), (3, 6), (4, 5), (4, 6)]) {
    testWidgets('$w×$h 歌词下有三颗传输键、不溢出', (t) async {
      for (final editing in [false, true]) {
        final c = await pumpMusicCard(t, w, h, editing, screen);
        expect(t.takeException(), isNull);
        for (final key in const [
          'music-card-transport-previous',
          'music-card-transport-play',
          'music-card-transport-next',
        ])
          expect(find.byKey(ValueKey(key)), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        c.dispose();
      }
    });
  }
}
