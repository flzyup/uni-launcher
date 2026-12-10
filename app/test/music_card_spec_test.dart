import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/music_card_spec.dart';

void main() {
  group('分档（第③步放宽后）', () {
    // (w, h, 期望档位, minH, 是否卡头, 是否外层进度, 频谱高)
    const cases = [
      (4, 1, MusicCardLayout.bare, 0.0, false, false, 0.0),
      (4, 2, MusicCardLayout.compact, 190.0, false, false, 0.0),
      (3, 3, MusicCardLayout.standard, 290.0, false, false, 40.0),
      // 4×3 是「宽而矮」：塞歌词窗只剩 1.2 行、文字互相压（实测 2026-11-27），
      // 所以 h = 3 一律留在标准档，这条是回归保护。
      (4, 3, MusicCardLayout.standard, 290.0, false, false, 40.0),
      (5, 3, MusicCardLayout.standard, 290.0, false, false, 40.0),
      // 放宽：3 列起、4 行起就上稿子档（原来只认 w == 4）。
      (3, 4, MusicCardLayout.draft, 320.0, false, false, 34.0),
      (4, 4, MusicCardLayout.draft, 320.0, false, false, 34.0),
      (5, 4, MusicCardLayout.draft, 320.0, false, false, 34.0),
      (4, 6, MusicCardLayout.draft, 320.0, false, false, 64.0),
      // 5 格宽仍是稿子档（用户 2026-11-28：「5×5 和 5×6 也沿用 4×5 / 4×6 的
      // 界面」）——大卡档门槛从 5 格宽回调到 6 格宽。
      (5, 5, MusicCardLayout.draft, 320.0, false, false, 34.0),
      (5, 6, MusicCardLayout.draft, 320.0, false, false, 64.0),
      // 6 格宽起走大卡档。
      (6, 5, MusicCardLayout.stage, 320.0, false, false, 0.0),
      (7, 5, MusicCardLayout.stage, 320.0, false, false, 0.0),
      (7, 6, MusicCardLayout.stage, 320.0, false, false, 0.0),
      // 很宽的矮卡（9 格宽、4 行）仍然走两列档：舞台版式会缩成中间一小条。
      (9, 4, MusicCardLayout.twoColumn, 320.0, false, true, 58.0),
      // 大卡档：整块换成铺满页那套版式（卡头/外层进度/频谱都不由卡片画）。
      (8, 5, MusicCardLayout.stage, 320.0, false, false, 0.0),
      (8, 6, MusicCardLayout.stage, 320.0, false, false, 0.0),
      (10, 6, MusicCardLayout.stage, 320.0, false, false, 0.0),
    ];

    for (final (w, h, layout, minH, heading, progress, spectrum) in cases) {
      test('$w×$h', () {
        final spec = solveMusicCard(w: w, h: h);
        expect(spec.layout, layout);
        expect(spec.minHeight, minH);
        expect(spec.heading, heading);
        expect(spec.outerProgress, progress);
        expect(spec.spectrumHeight, spectrum);
        expect(spec.minWidth, layout == MusicCardLayout.bare ? 0 : 340);
      });
    }
  });

  test('封面尺寸：一格档吃满高度，标准档跟卡高联动，稿子档按宽度缩', () {
    const box = Size(442, 482);
    // 一格档吃满卡高，上限 Design.px(120) = 100。
    expect(solveMusicCard(w: 4, h: 1).cover(const Size(400, 80)), 80);
    expect(solveMusicCard(w: 4, h: 1).cover(const Size(400, 300)),
        closeTo(100, .001));
    // 两行档取消卡头后封面吃满可用高度（宽 × .40 / px(220) 封顶）。
    expect(solveMusicCard(w: 4, h: 2).cover(box), closeTo(176.8, .01));
    // 标准档：min(卡高, 卡宽 × .45, px(260)=216.67) —— 与两行档统一顶部边距并给右侧操作键与进度条留宽。
    expect(solveMusicCard(w: 5, h: 3).cover(box), closeTo(198.9, .01));
    // 4×3 窄框 283×204 → 283 × .45 = 127.35。
    expect(solveMusicCard(w: 4, h: 3).cover(const Size(283, 204)),
        closeTo(127.35, .01));
    // 两列档：min(宽 × .42, 高 × .62, px(480)=400) —— 左列吃满、又给歌名
    // 和标签留出下方三成高度。9×4 是现在唯一还走两列档的形态。
    expect(solveMusicCard(w: 9, h: 4).cover(const Size(605, 617)),
        closeTo(254.1, .01));
    // 两列档同样尺寸的内容框 1010×770 → min(424.2, 477.4, 400) = 400。
    expect(solveMusicCard(w: 9, h: 4).cover(const Size(1010, 770)),
        closeTo(400, .01));
    // 12×4 的内容框 1550×463 → 高度主导：463 × .62 = 287.06。
    expect(solveMusicCard(w: 12, h: 4).cover(const Size(1550, 463)),
        closeTo(287.06, .01));
    // 稿子档：442 宽是 1:1，窄卡收到 .62，宽卡封顶 1.25。
    expect(solveMusicCard(w: 4, h: 4).cover(box), closeTo(150, .001));
    expect(solveMusicCard(w: 4, h: 4).cover(const Size(200, 300)),
        closeTo(93, .001));
    expect(solveMusicCard(w: 4, h: 4).cover(const Size(900, 600)),
        closeTo(187.5, .001));
  });

  test('圆角：只有稿子档用 22 乘缩放，其余沿用卡片圆角的 .93', () {
    const box = Size(442, 482);
    expect(solveMusicCard(w: 4, h: 4).radius(25, box), closeTo(22, .001));
    expect(solveMusicCard(w: 5, h: 3).radius(25, box), closeTo(23.25, .001));
  });

  test('歌词只出现在稿子档与两列档', () {
    expect(solveMusicCard(w: 4, h: 3).lyrics, isFalse);
    expect(solveMusicCard(w: 3, h: 4).lyrics, isTrue);
    expect(solveMusicCard(w: 4, h: 4).lyrics, isTrue);
    // 5 格宽是稿子档，歌词照常自己排；6 格宽起才交给舞台。
    expect(solveMusicCard(w: 5, h: 5).lyrics, isTrue);
    expect(solveMusicCard(w: 9, h: 4).lyrics, isTrue);
    expect(solveMusicCard(w: 6, h: 5).lyrics, isFalse);
    expect(solveMusicCard(w: 8, h: 6).lyrics, isFalse);
  });

  group('歌词行数：1~5 行', () {
    const box = Size(442, 482);
    final draft = solveMusicCard(w: 4, h: 4);

    test('上限是 5 行（用户 2026-11-27 定）', () {
      // 41 + 29 × 4 = 157 正好 5 行；再高也是 5 行。
      expect(draft.lyricLinesFor(157, box), 5);
      expect(draft.lyricLinesFor(400, box), 5);
      expect(MusicCardSpec.maxLyricLines, 5);
    });

    test('窗口被压矮时按实际高度放行数，最低 1 行', () {
      // 编辑态卡顶压了 64 画布的拖动条，4×4 / 5×4 的歌词窗只剩 70~90。
      // 硬塞 3 行（41k + 29k×2）会压出黄黑溢出条，所以下限从 3 收到 1。
      expect(draft.lyricLinesFor(70, box), 2);
      expect(draft.lyricLinesFor(41, box), 1);
      expect(draft.lyricLinesFor(20, box), 1);
      expect(draft.lyricLinesFor(0, box), 1);
    });

    test('中间高度按行高反推', () {
      expect(draft.lyricLinesFor(41 + 29 * 2, box), 3);
      expect(draft.lyricLinesFor(41 + 29 * 3, box), 4);
    });

    test('两列档的整行歌词：行高 44，同样夹 1~5', () {
      final two = solveMusicCard(w: 9, h: 4);
      expect(two.fullLyricLinesFor(44 * 5), 5);
      expect(two.fullLyricLinesFor(44 * 9), 5);
      expect(two.fullLyricLinesFor(44 * 2), 2);
      expect(two.fullLyricLinesFor(44), 1);
      expect(two.fullLyricLinesFor(0), 1);
    });
  });

  group('传输键：宽度 5 格起（稿子档 3 格起），高度 4 行起给三颗', () {
    test('标准 / 两列档 4 格宽没有，稿子档 3 格宽就有', () {
      // 标准档（h = 3）：键要和频谱并排，4 格宽会挤掉频谱。
      expect(solveMusicCard(w: 4, h: 3).transport, isFalse);
      expect(solveMusicCard(w: 5, h: 3).transport, isTrue);
      // 稿子档 h ≥ 4：键独占歌词下方一行，3 格宽起就有。
      expect(solveMusicCard(w: 3, h: 5).transport, isTrue);
      expect(solveMusicCard(w: 3, h: 6).transport, isTrue);
      expect(solveMusicCard(w: 4, h: 6).transport, isTrue);
      expect(solveMusicCard(w: 4, h: 4).transport, isTrue);
      expect(solveMusicCard(w: 5, h: 4).transport, isTrue);
      // 6 格宽起是 stage：键由舞台那套版式画，卡片这一层的 transport 不参与。
      // 5 格宽是稿子档，键照常给（跟 4×5 / 4×6 一致）。
      expect(solveMusicCard(w: 5, h: 5).transport, isTrue);
      expect(solveMusicCard(w: 5, h: 6).transport, isTrue);
      expect(solveMusicCard(w: 6, h: 5).transport, isFalse);
      expect(solveMusicCard(w: 7, h: 6).transport, isFalse);
      expect(solveMusicCard(w: 8, h: 6).transport, isFalse);
      // 两列档（很宽的矮卡）仍要三键，宽度门槛 5 格。
      expect(solveMusicCard(w: 9, h: 4).transport, isTrue);
    });

    test('稿子档 4 行起给三颗，标准 / 两列档只给单颗播放键', () {
      expect(solveMusicCard(w: 5, h: 3).fullTransport, isFalse);
      expect(solveMusicCard(w: 9, h: 4).fullTransport, isFalse);
      expect(solveMusicCard(w: 4, h: 4).fullTransport, isTrue);
      expect(solveMusicCard(w: 5, h: 4).fullTransport, isTrue);
      expect(solveMusicCard(w: 3, h: 5).fullTransport, isTrue);
      expect(solveMusicCard(w: 4, h: 6).fullTransport, isTrue);
      expect(solveMusicCard(w: 5, h: 5).fullTransport, isTrue);
      expect(solveMusicCard(w: 4, h: 5).fullTransport, isTrue);
    });

    test('播放顺序按钮在 4 行及以上显示', () {
      expect(solveMusicCard(w: 4, h: 4).showPlayMode, isTrue);
      expect(solveMusicCard(w: 5, h: 4).showPlayMode, isTrue);
      expect(solveMusicCard(w: 4, h: 5).showPlayMode, isTrue);
      expect(solveMusicCard(w: 4, h: 6).showPlayMode, isTrue);
    });
  });

  test('铺满档不走 solver', () {
    // 铺满档（12×6）走 _MusicCardFull；但 12 格宽的矮卡（12×1~12×5）必须
    // 落回普通分档——稿子 f5 那套塞不进四五行，实测溢出 49~309 px。
    expect(() => solveMusicCard(w: 12, h: 6), throwsAssertionError);
    expect(solveMusicCard(w: 12, h: 1).layout, MusicCardLayout.bare);
    expect(solveMusicCard(w: 12, h: 2).layout, MusicCardLayout.compact);
    expect(solveMusicCard(w: 12, h: 3).layout, MusicCardLayout.standard);
    // 12×4 走两列档：稿子档排出来右边整片空（2026-11-27 出图确认）。
    expect(solveMusicCard(w: 12, h: 4).layout, MusicCardLayout.twoColumn);
    // 12×5 起走大卡档：两列档在这么宽的卡上，歌名挤左下、歌词飘右上，
    // 中间一大片空（用户 2026-11-28 截图）。
    expect(solveMusicCard(w: 12, h: 5).layout, MusicCardLayout.stage);
  });
}
