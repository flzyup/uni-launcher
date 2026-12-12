import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/liquid_press.dart';
import 'package:uni_launcher/widgets/lyrics_view.dart';
import 'package:uni_launcher/widgets/media_artwork.dart';
import 'package:uni_launcher/widgets/music_action_buttons.dart';

import 'fake_gateway.dart';

/// 音乐卡的「收藏 / 播放模式」两个按钮（移植自 CarDesk 音乐卡）。
///
/// 关键约束有三条：
/// 1. 播放器**不支持**的能力 → 按钮根本不画（亮一个点了没反应的按钮比没有更糟）；
/// 2. 收藏态是**三态**：已收藏 / 未收藏 / 不知道，图标与颜色都不同；
/// 3. 播放模式显示的是**当前模式**，点一下切到下一个（顺序 → 单曲 → 随机）。
void main() {
  Future<LauncherController> pumpMusicCard(
      WidgetTester tester, Map<String, dynamic> media,
      {int w = 4, int h = 4, bool settle = true}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state = {
      ...g.state,
      'demo': false,
      'media': {...g.state['media'] as Map<String, dynamic>, ...media},
    };
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [LauncherCard('music-1', 'music', '正在播放', 0, 0, w, h, 0)];
    await tester.pumpWidget(LauncherApp(controller: c));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // 歌名横滚是一条无限循环的动画，pumpAndSettle 会一直等下去。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    return c;
  }

  testWidgets('unsupported player gets no action buttons',
      (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': false, 'playMode': false},
    });
    expect(find.byKey(const ValueKey('music-favorite-button')), findsNothing);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
    // 歌名本身还在
    expect(find.byKey(const ValueKey('music-card-title')), findsOneWidget);
  });

  testWidgets('missing actionCaps hides both buttons', (tester) async {
    await pumpMusicCard(tester, {'title': '向海而行'});
    expect(find.byKey(const ValueKey('music-favorite-button')), findsNothing);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
  });

  testWidgets('favorite button shows outline heart when not favorited',
      (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': false},
      'favorited': false,
    });
    final button = find.byKey(const ValueKey('music-favorite-button'));
    expect(button, findsOneWidget);
    expect(
        find.descendant(of: button, matching: find.byIcon(Icons.favorite_border)),
        findsOneWidget);
    expect(find.byIcon(Icons.favorite), findsNothing);
    // 播放模式不支持 → 不画
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
  });

  testWidgets('favorite button shows filled heart when favorited',
      (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': false},
      'favorited': true,
    });
    final button = find.byKey(const ValueKey('music-favorite-button'));
    expect(
        find.descendant(of: button, matching: find.byIcon(Icons.favorite)),
        findsOneWidget);
    expect(find.byIcon(Icons.favorite_border), findsNothing);
  });

  testWidgets('unknown favorite state still shows an outline heart',
      (tester) async {
    // 「不知道」与「未收藏」在界面上要分得开：都是空心心形，但不知道时颜色更弱。
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': false},
      'favorited': null,
    });
    final button = find.byKey(const ValueKey('music-favorite-button'));
    expect(
        find.descendant(of: button, matching: find.byIcon(Icons.favorite_border)),
        findsOneWidget);
    expect(find.byIcon(Icons.favorite), findsNothing);
  });

  testWidgets('favorite button sends the favorite-toggle command',
      (tester) async {
    final g = FakeGateway();
    g.state = {
      ...g.state,
      'demo': false,
      'media': {
        ...g.state['media'] as Map<String, dynamic>,
        'actionCaps': {'favorite': true, 'playMode': false},
        'favorited': false,
      },
    };
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('music-1', 'music', '正在播放', 0, 0, 4, 4, 0)];
    await tester.pumpWidget(LauncherApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('music-favorite-button')));
    await tester.pumpAndSettle();
    expect(g.commands.any((c) => c['action'] == 'favorite-toggle'), isTrue);
  });

  testWidgets('play mode button reflects the current mode', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': false, 'playMode': true},
      'playMode': 'SHUFFLE',
    }, w: 4, h: 5);
    final button = find.byKey(const ValueKey('music-play-mode-button'));
    expect(button, findsOneWidget);
    expect(find.descendant(of: button, matching: find.byIcon(Icons.shuffle)),
        findsOneWidget);
    expect(find.byIcon(Icons.repeat), findsNothing);
  });

  testWidgets('play mode button falls back to repeat when unknown',
      (tester) async {
    // 模式未知时画「顺序」：此时点一下就是切到顺序播放。
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': false, 'playMode': true},
      'playMode': null,
    }, w: 4, h: 5);
    final button = find.byKey(const ValueKey('music-play-mode-button'));
    expect(find.descendant(of: button, matching: find.byIcon(Icons.repeat)),
        findsOneWidget);
  });

  testWidgets('play mode button sends the play-mode-toggle command',
      (tester) async {
    final g = FakeGateway();
    g.state = {
      ...g.state,
      'demo': false,
      'media': {
        ...g.state['media'] as Map<String, dynamic>,
        'actionCaps': {'favorite': false, 'playMode': true},
        'playMode': 'REPEAT_ALL',
      },
    };
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('music-1', 'music', '正在播放', 0, 0, 4, 5, 0)];
    await tester.pumpWidget(LauncherApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('music-play-mode-button')));
    await tester.pumpAndSettle();
    expect(g.commands.any((c) => c['action'] == 'play-mode-toggle'), isTrue);
  });

  testWidgets('4×4 在底部控制栏显示收藏、上一首/播放/下一首与播放顺序', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    });
    expect(find.byKey(const ValueKey('music-card-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-favorite-button')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('music-play-mode-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-card-info-actions')), findsNothing);
    expect(find.byKey(const ValueKey('music-card-transport-previous')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('music-card-transport-play')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('music-card-transport-next')), findsOneWidget);

    final heart =
        tester.getCenter(find.byKey(const ValueKey('music-favorite-button')));
    final prev = tester
        .getCenter(find.byKey(const ValueKey('music-card-transport-previous')));
    final play = tester
        .getCenter(find.byKey(const ValueKey('music-card-transport-play')));
    final next = tester
        .getCenter(find.byKey(const ValueKey('music-card-transport-next')));
    final mode =
        tester.getCenter(find.byKey(const ValueKey('music-play-mode-button')));
    final lyrics =
        tester.getRect(find.byKey(const ValueKey('music-card-lyrics')));
    final spectrum =
        tester.getRect(find.byKey(const ValueKey('audio-spectrum-paint')));
    final seek = tester.getRect(find.byKey(const ValueKey('media-seek')));
    final row =
        tester.getRect(find.byKey(const ValueKey('music-card-controls')));
    expect(heart.dx, lessThan(prev.dx));
    expect(prev.dx, lessThan(play.dx));
    expect(play.dx, lessThan(next.dx));
    expect(next.dx, lessThan(mode.dx));
    expect(heart.dy, closeTo(play.dy, 2));
    expect(prev.dy, closeTo(play.dy, 2));
    expect(next.dy, closeTo(play.dy, 2));
    expect(mode.dy, closeTo(play.dy, 2));
    expect(play.dx, closeTo(row.center.dx, 2));
    expect(spectrum.bottom, lessThan(seek.top));
    expect(seek.bottom, lessThan(play.dy));
    expect(play.dy, greaterThan(lyrics.bottom));
  });

  testWidgets('4×6 收藏和播放模式分列传输键两侧', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'SHUFFLE',
    }, w: 4, h: 6);
    final heart =
        tester.getCenter(find.byKey(const ValueKey('music-favorite-button')));
    final mode = tester
        .getCenter(find.byKey(const ValueKey('music-play-mode-button')));
    final play = tester
        .getCenter(find.byKey(const ValueKey('music-card-transport-play')));
    expect(heart.dx, lessThan(play.dx));
    expect(play.dx, lessThan(mode.dx));
    expect(heart.dy, closeTo(play.dy, 2));
    expect(mode.dy, closeTo(play.dy, 2));
    final row =
        tester.getRect(find.byKey(const ValueKey('music-card-controls')));
    expect(play.dx, closeTo(row.center.dx, 2));
  });

  testWidgets('3 行卡的频谱在底部且进度条在歌曲信息与控制按钮之间不显示时间', (tester) async {
    await pumpMusicCard(tester, const {}, w: 4, h: 3);
    final spectrum =
        tester.getRect(find.byKey(const ValueKey('audio-spectrum-paint')));
    final metadata =
        tester.getRect(find.byKey(const ValueKey('music-card-metadata')));
    final seek = tester.getRect(find.byKey(const ValueKey('media-seek')));
    final play =
        tester.getRect(find.byKey(const ValueKey('music-card-compact-play')));
    expect(metadata.bottom, lessThanOrEqualTo(seek.top + 1));
    expect(seek.bottom, lessThanOrEqualTo(play.top + 1));
    expect(play.bottom, lessThan(spectrum.top));
    expect(find.text('--:--'), findsNothing);
  });

  testWidgets('4×6 频谱上方歌词撑满，进度与时间在频谱与控制按钮之间', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
    }, w: 4, h: 6);
    final spectrum =
        tester.getRect(find.byKey(const ValueKey('audio-spectrum-paint')));
    final seek = tester.getRect(find.byKey(const ValueKey('media-seek')));
    final lyrics =
        tester.getRect(find.byKey(const ValueKey('music-card-lyrics')));
    final play = tester
        .getRect(find.byKey(const ValueKey('music-card-transport-play')));
    expect(spectrum.bottom, lessThan(seek.top));
    expect(seek.bottom, lessThan(play.top));
    expect(seek.top - spectrum.bottom, inInclusiveRange(4, 28));
    // 歌词按可用高度自适应增加行数并撑满中间空域，底部贴近统一边距到达频谱上方。
    expect(spectrum.top - lyrics.bottom, inInclusiveRange(12, 32));
    final lyricView = tester.widget<LyricsView>(find.byType(LyricsView));
    expect(lyricView.visibleLines, greaterThan(5));
  });

  testWidgets('两个按钮按 1.5 倍基准尺寸绘制', (tester) async {
    // 4×2 走两行档：scale 固定 1，按钮尺寸就是基准 × 放大倍数。
    // （4×3 的三行档从 2026-11-27 起不挂这两颗键：右侧那列扣掉封面只剩
    // 一百出头，两颗键会把「午夜立交」挤成「立交」。）
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    }, w: 4, h: 2);
    // 这里量到的是**画布单位**（桌面画布 1600 宽），不是 1920 视口的物理像素：
    // 47.5 = Design.px(38) × 1.5。放到 1920 的真机上再乘 1.2 倍。
    final expected = Design.px(38) * MusicActionButtons.sizeFactor;
    expect(expected, 47.5, reason: '基准 38 画布单位放大 1.5 倍');
    // 2026-12-07 起 4×2 只画收藏，播放模式那颗不再出现（用户要求）。
    final size = tester.getSize(find.byKey(const ValueKey('music-favorite-button')));
    expect(size.width, closeTo(expected, .5), reason: '收藏键宽度');
    expect(size.height, closeTo(expected, .5), reason: '收藏键高度');
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
  });

  testWidgets('放大后各版式都不溢出', (tester) async {
    // RenderFlex 溢出在 flutter_test 里会直接判失败，这里逐个版式过一遍：
    // 4×1（一格档，自己画歌名没有按钮）/ 4×2 两行档 / 4×3 / 4×4 稿子 f1 / 8×6 大卡。
    for (final size in const [
      (4, 1),
      (4, 2),
      (4, 3),
      (5, 3),
      (4, 4),
      (5, 4),
      (5, 5),
      (8, 6),
    ]) {
      await pumpMusicCard(tester, {
        'actionCaps': {'favorite': true, 'playMode': true},
        'favorited': true,
        'playMode': 'REPEAT_ONE',
      }, w: size.$1, h: size.$2);
      expect(tester.takeException(), isNull, reason: '${size.$1}×${size.$2} 版式');
    }
  });

  // 小卡（4×1 / 4×2）的收藏键落在播放键左边那块留白里：曲目信息那一列本来就
  // 窄，键挂在歌名后面会把歌手挤成省略号；靠右反而正好填掉一颗圆键的空白。
  testWidgets('4×1 只画收藏，贴在播放键左侧', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    }, w: 4, h: 1);
    final heart = find.byKey(const ValueKey('music-favorite-button'));
    final play = find.byKey(const ValueKey('music-card-compact-play'));
    // 2026-12-07 用户要求：一行 / 两行高的矮卡只留收藏，播放模式不画
    // （纵向本来就紧，两颗并排会把曲目列吃掉一截）。
    expect(heart, findsOneWidget);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
    expect(tester.getCenter(heart).dx, lessThan(tester.getCenter(play).dx));
    // 落在播放键的中线上，看着是一组传输键
    expect((tester.getCenter(heart).dy - tester.getCenter(play).dy).abs(),
        lessThan(2.0));
    // 曲目名与歌手都还在，没被键挤掉
    expect(find.byKey(const ValueKey('music-card-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-card-artist')), findsOneWidget);
  });

  testWidgets('4×2 含收藏与上一首/播放/下一首且进度条在歌曲信息与控制按钮之间不显示时间',
      (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    }, w: 4, h: 2);
    final heart = find.byKey(const ValueKey('music-favorite-button'));
    final prev = find.byKey(const ValueKey('music-card-transport-previous'));
    final play = find.byKey(const ValueKey('music-card-compact-play'));
    final next = find.byKey(const ValueKey('music-card-transport-next'));
    final metadata = find.byKey(const ValueKey('music-card-metadata'));
    final seek = find.byKey(const ValueKey('media-seek'));
    // 各一颗，不能歌名行一颗、控制行又一颗
    expect(heart, findsOneWidget);
    expect(prev, findsOneWidget);
    expect(play, findsOneWidget);
    expect(next, findsOneWidget);
    expect(seek, findsOneWidget);
    expect(find.text('--:--'), findsNothing);
    // 2026-12-07 起 4×2 也只画收藏，播放模式不出现。
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('music-card-title-row')),
            matching: heart),
        findsNothing);
    final metadataRect = tester.getRect(metadata);
    final seekRect = tester.getRect(seek);
    final heartRect = tester.getRect(heart);
    final prevRect = tester.getRect(prev);
    final playRect = tester.getRect(play);
    final nextRect = tester.getRect(next);
    expect(metadataRect.bottom, lessThanOrEqualTo(seekRect.top + 1));
    expect(seekRect.bottom, lessThanOrEqualTo(playRect.top + 1));
    expect(heartRect.center.dx, lessThan(prevRect.center.dx));
    expect(prevRect.center.dx, lessThan(playRect.center.dx));
    expect(playRect.center.dx, lessThan(nextRect.center.dx));
    expect((heartRect.center.dy - playRect.center.dy).abs(), lessThan(2.0));
    expect((prevRect.center.dy - playRect.center.dy).abs(), lessThan(2.0));
    expect((nextRect.center.dy - playRect.center.dy).abs(), lessThan(2.0));
    expect(prevRect.left - heartRect.right, greaterThanOrEqualTo(18.0));
    expect(playRect.left - prevRect.right, greaterThanOrEqualTo(16.0));
    expect(nextRect.left - playRect.right, greaterThanOrEqualTo(16.0));
  });

  testWidgets('4×3 也在封面右侧展示收藏与上一首/播放/下一首按钮', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
    }, w: 4, h: 3);
    final cover = tester.getRect(find.byType(MediaArtwork).first);
    final heart = tester.getRect(find.byKey(const ValueKey('music-favorite-button')));
    final prev =
        tester.getRect(find.byKey(const ValueKey('music-card-transport-previous')));
    final play =
        tester.getRect(find.byKey(const ValueKey('music-card-compact-play')));
    final next =
        tester.getRect(find.byKey(const ValueKey('music-card-transport-next')));
    expect(heart.left, greaterThan(cover.right));
    expect(heart.center.dx, lessThan(prev.center.dx));
    expect(prev.center.dx, lessThan(play.center.dx));
    expect(play.center.dx, lessThan(next.center.dx));
    expect(play.bottom, lessThanOrEqualTo(cover.bottom + 4));
  });

  testWidgets('3 格宽的一格档只画收藏，不画播放模式', (tester) async {
    // 3 格宽是 CardSpec.minW 允许的最小档，曲目列被封面和播放键吃到只剩几十
    // 画布，再挂一颗播放模式歌名就没了。两行档（3×2）走 4×2 那套版式，不在此列。
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    }, w: 3, h: 1);
    expect(find.byKey(const ValueKey('music-favorite-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
  });

  testWidgets('4×1 长歌名改成横向滚动，短歌名不滚', (tester) async {
    // MarqueeText 只在超出容器宽度时才起滚动。一格档文字宽度是先算出来的，
    // 键加进来之后余量变窄——长歌名靠横滚兜住，不靠缩字。
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'title': '沿着环线一直开到天亮再回家',
    }, w: 4, h: 1, settle: false);
    expect(find.byKey(const ValueKey('marquee-paint-music-card-title')),
        findsOneWidget,
        reason: '长歌名要横滚');

    await pumpMusicCard(tester, {'title': '午夜立交'}, w: 4, h: 1);
    expect(find.byKey(const ValueKey('marquee-paint-music-card-title')),
        findsNothing,
        reason: '短歌名不滚');
  });

  testWidgets('小卡的收藏键仍按音源能力决定画不画', (tester) async {
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': false, 'playMode': false},
    }, w: 4, h: 1);
    expect(find.byKey(const ValueKey('music-favorite-button')), findsNothing);
    // 键不画，播放键还在
    expect(find.byKey(const ValueKey('music-card-compact-play')), findsOneWidget);
  });

  testWidgets('两列档：收藏贴左、播放模式贴右、播放键居中', (tester) async {
    // 用户 2026-11-27 定的版式：两颗动作键从歌名旁边拆开，分列传输键两侧，
    // 传输键靠两个等宽空槽居中。5×5 起改走大卡档（铺满页版式）后，两列档
    // 只剩 9 格宽以上的 4 行矮卡，高度只够中间那颗播放键。
    await pumpMusicCard(tester, {
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    }, w: 9, h: 4);
    final heart =
        tester.getCenter(find.byKey(const ValueKey('music-favorite-button')));
    final mode = tester
        .getCenter(find.byKey(const ValueKey('music-play-mode-button')));
    final play =
        tester.getCenter(find.byKey(const ValueKey('music-card-transport-play')));

    // 一行的顺序：收藏 → 播放 → 播放模式
    expect(heart.dx, lessThan(play.dx));
    expect(play.dx, lessThan(mode.dx));

    // 同一水平线
    expect(heart.dy, closeTo(play.dy, 1));
    expect(mode.dy, closeTo(play.dy, 1));

    // 播放键居中：正好在整行的水平中点，两侧留白相等
    final row =
        tester.getRect(find.byKey(const ValueKey('music-card-controls')));
    expect(play.dx, closeTo(row.center.dx, 1));
    expect(heart.dx - row.left, closeTo(row.right - mode.dx, 1.5));
  });

  testWidgets('稿子档三颗传输键的间距与铺满页同比例', (tester) async {
    // 用户 2026-11-28：「这三个图标的间距也跟铺满页的图标间距统一一下」。
    // 铺满页是侧键 54 / 键距 44（比值 .815）；卡片原来写死 dz(10)，挤成一坨。
    await pumpMusicCard(tester, const {}, w: 3, h: 6);
    final prev = tester
        .getRect(find.byKey(const ValueKey('music-card-transport-previous')));
    final play =
        tester.getRect(find.byKey(const ValueKey('music-card-transport-play')));
    final next =
        tester.getRect(find.byKey(const ValueKey('music-card-transport-next')));
    expect((play.left - prev.right) / prev.width, closeTo(44 / 54, .02));
    expect(next.left - play.right, closeTo(play.left - prev.right, .5));
  });

  testWidgets('各尺寸音乐卡片统一使用主题播放与圆形控制按钮及按压反馈', (tester) async {
    for (final (w, h, playKey) in [
      (4, 2, 'music-card-compact-play'),
      (4, 3, 'music-card-compact-play'),
      (4, 4, 'music-card-transport-play'),
      (4, 6, 'music-card-transport-play'),
    ]) {
      final c = await pumpMusicCard(tester, {
        'available': true,
        'playing': true,
        'canToggle': true,
        'canPrevious': true,
        'canNext': true,
      }, w: w, h: h);

      final playFinder = find.byKey(ValueKey(playKey));
      final prevFinder =
          find.byKey(const ValueKey('music-card-transport-previous'));
      final nextFinder =
          find.byKey(const ValueKey('music-card-transport-next'));
      expect(tester.widget(playFinder), isA<DesignPlayButton>(),
          reason: '$w×$h play button');
      expect(tester.widget(prevFinder), isA<DesignCircleButton>(),
          reason: '$w×$h previous button');
      expect(tester.widget(nextFinder), isA<DesignCircleButton>(),
          reason: '$w×$h next button');

      for (final target in [playFinder, prevFinder, nextFinder]) {
        expect(
            find.descendant(of: target, matching: find.byType(LiquidPress)),
            findsOneWidget);
        final ink = tester.widget<InkWell>(
            find.descendant(of: target, matching: find.byType(InkWell)));
        expect(ink.highlightColor, isNotNull);
        expect(ink.hoverColor, isNotNull);
        expect(ink.splashColor, isNotNull);
        expect(ink.overlayColor, isNotNull);
      }

      // 整卡点击进入播放器保持静默（enableFeedback: false），避免点击音像误触。
      final cardInk = tester.widget<InkWell>(
          find.byKey(const ValueKey('music-card-open-panel')));
      expect(cardInk.enableFeedback, isFalse);
      expect(cardInk.highlightColor, isNotNull);

      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await (c.gateway as FakeGateway).dispose();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
