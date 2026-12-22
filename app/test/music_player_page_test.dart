import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/widgets/audio_spectrum.dart';
import 'package:uni_launcher/widgets/card_content.dart';
import 'package:uni_launcher/widgets/desktop.dart';
import 'package:uni_launcher/widgets/launcher_dialog.dart';
import 'package:uni_launcher/widgets/lyrics_view.dart';
import 'package:uni_launcher/widgets/marquee_text.dart';
import 'package:uni_launcher/widgets/media_artwork.dart';
import 'fake_gateway.dart';

void main() {
  /// 铺满档的卡片：网格把它归一成 12×6 再交给卡片自己排。
  Widget host(LauncherController c,
      {Appearance look = const Appearance(mode: 'dark')}) {
    final s = SurfaceStyle.from(look, true);
    return MaterialApp(
        theme: launcherTheme(s),
        home: Scaffold(
            body: SizedBox(
                width: 1600,
                height: 760,
                child: CardContent(
                    card: const LauncherCard(
                        'm-full', 'music', '音乐', 0, 0, 12, 6, 0),
                    controller: c))));
  }

  Future<LauncherController> ready(WidgetTester t, FakeGateway g) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    final c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(host(c));
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('铺满档：封面 / 歌名三行 / 歌词 / 频谱 / 控制键 / 换音源', (t) async {
    final g = FakeGateway();
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'collection': '环线',
      'lyrics': '[00:00]第一句\n[00:04]第二句\n[00:08]第三句',
      'positionMs': 5000,
      'durationMs': 269000,
      'positionKnown': true,
      'canNext': true,
      'canPrevious': true,
      'canToggle': true,
      'canSeek': true,
    };
    final c = await ready(t, g);
    expect(find.byKey(const ValueKey('music-player-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-player-artist')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-player-album')), findsOneWidget);
    for (final tag in ['VIP', 'SQ', 'Hi-Res']) {
      expect(find.byKey(ValueKey('music-quality-$tag')), findsNothing,
          reason: tag);
    }
    expect(find.text('昼夜电台'), findsOneWidget);
    expect(find.text('环线'), findsOneWidget);
    expect(
        t.widget<MarqueeText>(find.byKey(const ValueKey('music-player-title')))
            .style
            .fontSize,
        Design.px(48));
    expect(
        t.widget<MarqueeText>(find.byKey(const ValueKey('music-player-artist')))
            .style
            .fontSize,
        Design.px(26));
    expect(
        t.widget<MarqueeText>(find.byKey(const ValueKey('music-player-album')))
            .style
            .fontSize,
        Design.px(22));
    expect(find.byKey(const ValueKey('music-player-lyrics')), findsOneWidget);
    // 封面走同一个 MediaArtwork：真会话送来的 artwork 会替换掉占位。
    expect(find.byType(MediaArtwork), findsOneWidget);
    expect(find.byKey(const ValueKey('music-player-spectrum')), findsOneWidget);
    // 稿子左侧的音量滑条换成了频谱；画法跟设置走（不再写死成 bars）。
    expect(t.widget<AudioSpectrum>(find.byType(AudioSpectrum)).style, isNull);
    expect(find.byKey(const ValueKey('media-app-picker')), findsOneWidget);
    expect(find.byKey(const ValueKey('media-seek')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('music-player-next')));
    await t.pump();
    expect(g.commands.last['action'], 'next');
    await t.tap(find.byKey(const ValueKey('music-player-toggle')));
    await t.pump();
    expect(g.commands.last['action'], 'toggle-play');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满档：歌名 / 歌手 / 专辑超出唱盘宽度时跑马灯', (t) async {
    final g = FakeGateway();
    final c = await ready(t, g);
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'title': '超长的歌曲名称' * 8,
      'artist': '超长的歌手名称' * 8,
      'collection': '超长的专辑名称' * 8,
    };
    g.stream.add(Map.of(g.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    for (final key in [
      'music-player-title',
      'music-player-artist',
      'music-player-album',
    ]) {
      final field = find.byKey(ValueKey(key));
      expect(find.descendant(of: field, matching: find.byType(ClipRect)),
          findsOneWidget,
          reason: key);
      expect(find.byKey(ValueKey('marquee-paint-$key')), findsOneWidget,
          reason: key);
      expect(
          t.getSize(field).width,
          closeTo(
              t
                  .getSize(find.byKey(const ValueKey('music-player-vinyl')))
                  .width,
              2));
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满档：收藏 / 播放模式在控制键行两端（按音源能力画）', (t) async {
    final g = FakeGateway();
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'actionCaps': {'favorite': true, 'playMode': true},
      'favorited': true,
      'playMode': 'REPEAT_ONE',
    };
    final c = await ready(t, g);
    expect(find.byKey(const ValueKey('music-player-title')), findsOneWidget);
    // 标题行不再挂按钮（2026-12-03 挪到下面控制键那一行）。
    expect(find.byKey(const ValueKey('music-player-title-row')), findsNothing);
    expect(find.byKey(const ValueKey('music-favorite-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsOneWidget);
    // 五颗键同一行：纵向中心齐平；收藏在最左、播放模式在最右。
    Offset at(String key) => t.getCenter(find.byKey(ValueKey(key)));
    final fav = at('music-favorite-button');
    final prev = at('music-player-previous');
    final next = at('music-player-next');
    final mode = at('music-play-mode-button');
    expect((fav.dy - prev.dy).abs(), lessThan(1));
    expect((mode.dy - next.dy).abs(), lessThan(1));
    expect(fav.dx, lessThan(prev.dx));
    expect(mode.dx, greaterThan(next.dx));
    // 两侧比中间松：收藏 / 播放模式跟传输键明显拉开，不挤在一起。
    // （右列 724 宽装不下「两侧宽于中间」的极端比例，这里取中间间距的 0.8 倍作下限。）
    expect(prev.dx - fav.dx, greaterThan((next.dx - prev.dx) * .8),
        reason: 'fav=$fav prev=$prev next=$next mode=$mode');
    // 左右对称：收藏到上一首 ≈ 下一首到播放模式。
    expect(((prev.dx - fav.dx) - (mode.dx - next.dx)).abs(), lessThan(1));
    // 三态：已收藏 → 实心心形；单曲循环 → repeat_one。
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('music-favorite-button')),
            matching: find.byIcon(Icons.favorite)),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('music-play-mode-button')),
            matching: find.byIcon(Icons.repeat_one)),
        findsOneWidget);
    // 点一下要真发命令，不能是「亮了但点了没反应」的按钮。
    await t.tap(find.byKey(const ValueKey('music-favorite-button')));
    await t.pump();
    expect(g.commands.last['action'], 'favorite-toggle');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满档：音源不支持收藏 / 播放模式时不画这两个按钮', (t) async {
    final g = FakeGateway();
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'actionCaps': {'favorite': false, 'playMode': false},
    };
    final c = await ready(t, g);
    expect(find.byKey(const ValueKey('music-favorite-button')), findsNothing);
    expect(find.byKey(const ValueKey('music-play-mode-button')), findsNothing);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('没有可用会话时播放控制与进度条都是禁用的', (t) async {
    final g = FakeGateway();
    g.state['demo'] = false;
    g.state['media'] = {'available': false, 'playing': false};
    final c = await ready(t, g);
    final before = g.commands.length;
    await t.tap(find.byKey(const ValueKey('music-player-next')));
    await t.tap(find.byKey(const ValueKey('music-player-previous')));
    await t.tap(find.byKey(const ValueKey('music-player-toggle')));
    await t.pump();
    expect(g.commands.length, before,
        reason: '禁用态不该发命令：${g.commands.skip(before).toList()}');
    expect(t.widget<Slider>(find.byKey(const ValueKey('media-seek'))).onChanged,
        isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('频谱画法跟随设置；浅色空态刻度单独压深一档', (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    AudioSpectrumPainter painted() => t
        .widget<CustomPaint>(find.byKey(const ValueKey('audio-spectrum-paint')))
        .painter! as AudioSpectrumPainter;

    // 设置里换成「频带轮廓」，铺满档跟着换（以前这里写死成 bars）。
    const dark = Appearance(mode: 'dark', spectrumStyle: 'outline');
    await t.pumpWidget(host(c, look: dark));
    await t.pumpAndSettle();
    expect(t.widget<AudioSpectrum>(find.byType(AudioSpectrum)).style, isNull);
    expect(painted().style, 'outline');
    // 暗夜：空态刻度仍用皮肤自己的 edge。
    expect(painted().edge, SurfaceStyle.from(dark, true).edge);

    // 浅色空态刻度使用可见的墨色，不依赖主题边线原本是白色还是深色。
    const light = Appearance(mode: 'light', spectrumStyle: 'segments');
    await t.pumpWidget(host(c, look: light));
    await t.pumpAndSettle();
    final s = SurfaceStyle.from(light, true);
    expect(painted().style, 'segments');
    expect(painted().edge.a, closeTo(.44, .01));
    expect(contrastRatio(painted().edge, s.contrastBase),
        greaterThanOrEqualTo(1.5));
    expect(contrastRatio(painted().edge, s.contrastBase),
        greaterThan(contrastRatio(s.edge, s.contrastBase)));

    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('桌面点音乐卡：底栏服务在跑也不弹旧的媒体面板', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    // 车上的常态：底栏服务在跑、可见、已授权。以前这里会 presentGlobalPanel('media')，
    // 于是弹出另一套 1040 宽的旧弹层（用户 2026-11-13 实车反馈）。
    g.state['globalDock'] = {
      'enabled': true,
      'allowed': true,
      'running': true,
      'visible': true,
    };
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('m', 'music', '音乐', 0, 0, 4, 4, 0)];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')));
    await t.pumpAndSettle();
    expect(c.focusedCard.value, isNull);
    expect(c.musicDialogOpen, isTrue);
    expect(c.page, 0);
    expect(
        g.commands.map((e) => e['action']), isNot(contains('show-dock-panel')));
    // 播放器在壳层上，不铺进某一页，也不是底栏那套旧弹层。
    expect(find.byKey(const ValueKey('music-player-global')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-focus-m')), findsNothing);
    expect(find.byType(LauncherSheet), findsNothing);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('点卡片 → 整页只剩这张卡（头部与底栏仍在）→ 收起回原页', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [
      const LauncherCard('m', 'music', '音乐', 0, 0, 4, 4, 0),
      const LauncherCard('t', 'trafficLight', '红绿灯', 0, 8, 4, 2, 0),
    ];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('t')), findsOneWidget,
        reason: '先确认另一张卡在网格里');
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')));
    await t.pumpAndSettle();
    expect(c.focusedCard.value, isNull);
    expect(c.page, 0);
    // 播放器盖住桌面，另一张卡仍挂着但不吃触摸。头部和底栏留在外面。
    expect(find.byKey(const ValueKey('music-player-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('t')).hitTestable(), findsNothing);
    expect(find.byType(Header), findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-dock')), findsOneWidget);
    final player = t.getRect(find.byKey(const ValueKey('music-player-global')));
    expect(player.top, greaterThan(t.getRect(find.byType(Header)).bottom - 1));
    expect(
        player.bottom,
        lessThan(t.getRect(find.byKey(const ValueKey('bottom-dock'))).top + 1));
    // 收起后播放器从树上卸掉，两张卡都还在。
    await t.tap(find.byKey(const ValueKey('card-focus-close')));
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isFalse);
    expect(find.byKey(const ValueKey('music-player-title')), findsNothing);
    expect(find.byKey(const ValueKey('music-player-vinyl'), skipOffstage: false),
        findsNothing);
    expect(find.byKey(const ValueKey('t')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满档：频谱横跨内容区，封面低于标题，右上角两个按钮同一套', (t) async {
    final g = FakeGateway();
    final c = await ready(t, g);
    final spectrum =
        t.getRect(find.byKey(const ValueKey('music-player-spectrum')));
    final progress =
        t.getRect(find.byKey(const ValueKey('music-player-progress')));
    final lyrics =
        t.getRect(find.byKey(const ValueKey('music-player-lyric-stage')));
    final title = t.getRect(find.byKey(const ValueKey('music-player-title')));
    final artist = t.getRect(find.byKey(const ValueKey('music-player-artist')));
    final album = t.getRect(find.byKey(const ValueKey('music-player-album')));
    final cover = t.getRect(find.byKey(const ValueKey('music-player-vinyl')));
    final source = t.getRect(find.byKey(const ValueKey('media-app-picker')));
    final close = t.getRect(find.byKey(const ValueKey('card-focus-close')));
    // 歌名在封面下面，歌词列比封面更高，频谱淡在歌词下沿。
    expect(title.top, greaterThan(cover.bottom + 16));
    expect(title.left, closeTo(cover.left, 12));
    expect(title.center.dx, closeTo(cover.center.dx, 2));
    expect(album.bottom, closeTo(spectrum.bottom, 2));
    expect((artist.top - title.bottom) - (album.top - artist.bottom),
        lessThan(2));
    expect(lyrics.left, greaterThan(cover.right));
    expect(lyrics.height, greaterThan(cover.height));
    expect(spectrum.top, greaterThan(lyrics.top));
    expect(spectrum.bottom, lessThanOrEqualTo(lyrics.bottom + 1));
    expect(spectrum.bottom, lessThan(progress.top));
    final lyricText =
        t.getRect(find.byKey(const ValueKey('music-player-lyrics')));
    expect(lyricText.bottom, lessThanOrEqualTo(spectrum.top + 1),
        reason: '歌词停在频谱上方，不画到频谱后面');
    // 右边和封面右侧那条空隙同一宽度；左边离开歌词分割线，不贴着起笔。
    final gutter = lyrics.left - cover.right;
    expect(gutter, greaterThan(20));
    expect(spectrum.left - lyrics.left, closeTo(Design.px(32), 1.5));
    expect(lyrics.right - spectrum.right, closeTo(gutter, 1.5));
    // 进度条以上的封面和歌词比时间轴更往里收。
    expect(cover.left, greaterThan(progress.left + 36));
    expect(lyrics.right, lessThan(progress.right - 36));
    // 频谱下沿和进度条之间留出明显空隙。
    expect(progress.top - spectrum.bottom, greaterThan(40));
    // 换音源和收起同一高度、同一基线，并排靠在右上角。
    expect(close.height, closeTo(source.height, 1));
    expect(close.center.dy, closeTo(source.center.dy, 1));
    expect(close.left, greaterThan(source.right));
    expect(close.left - source.right, lessThan(24));
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('大卡档（stage）：频谱下沿同样压着进度条时间数字', (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('m', 'music', '音乐', 0, 0, 10, 6, 0)];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    final spectrum =
        t.getRect(find.byKey(const ValueKey('music-player-spectrum')));
    final progress =
        t.getRect(find.byKey(const ValueKey('music-player-progress')));
    // 舞台内部是固定 1176×720，各尺寸只差缩放比；原来封面到频谱给 100 画布，
    // 频谱下沿比时间数字低 71 画布（6×5 / 10×6 折算后一致），收到 29 才对齐。
    expect(spectrum.bottom, closeTo(progress.bottom, 1.5));
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满档歌词只占 5 行，中间高亮行明显大于普通行', (t) async {
    final g = FakeGateway();
    const texts = [
      '第零句',
      '第一句',
      '第二句',
      '第三句',
      '第四句',
      '第五句',
      '第六句',
      '第七句',
      '第八句'
    ];
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'lyrics': texts.join('\n'),
      'positionMs': 9000,
      'durationMs': 203000,
      'positionKnown': true,
    };
    final c = await ready(t, g);
    final view =
        t.widget<LyricsView>(find.byKey(const ValueKey('music-player-lyrics')));
    expect(view.visibleLines!, greaterThan(5),
        reason: '右侧整列给歌词之后，铺满页要比原来的 5 行更高');
    // 2026-12-07：普通行维持 21，当前行按用户要求对齐卡片 4×4 档（33.8）。
    // 两者不是同一套缩放，比例自然比原来的 1.6 更高（33.8 / 17.5 ≈ 1.93）。
    expect(view.fontSize, Design.px(21));
    expect(view.activeFontSize, 33.8);
    expect(view.activeFontSize! / view.fontSize!, inInclusiveRange(1.85, 2.0));
    // 歌词居中（用户 2026-12-03）：这一列 724 宽、歌句只占三分之一，
    // 左对齐时右边整片空着，看着像「歌词挤在左边」。
    expect(view.textAlign, TextAlign.center,
        reason: '铺满页歌词改为居中，不再贴左');
    // 高亮行的行高要容得下它自己的字号（Text 高度约 1.16 倍），否则会被裁。
    expect(view.activeLineHeight!, greaterThan(view.activeFontSize! * 1.16));
    final rows = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('lyric-line-'));
    expect(rows, findsAtLeastNWidgets(6));
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('两张音乐卡：点第 2 页那张，铺满的也是它，收起仍停在第 2 页', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    c.cards = [
      const LauncherCard('m1', 'music', '音乐', 0, 0, 4, 4, 0),
      const LauncherCard('m2', 'music', '音乐', 1, 0, 4, 4, 1),
    ];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    await c.switchPage(1);
    await t.pumpAndSettle();
    expect(c.page, 1);

    // 用户 2026-11-15 反馈的「每次返回都回首页」：以前这里固定取 cards 里第一张
    // 音乐卡（m1，在第 1 页），于是先把桌面翻回第一屏再铺满。
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')).last);
    await t.pumpAndSettle();
    expect(c.focusedCard.value, isNull);
    expect(c.musicDialogOpen, isTrue);
    expect(c.page, 1, reason: '不该把桌面翻到别的页');

    await t.tap(find.byKey(const ValueKey('card-focus-close')));
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isFalse);
    expect(c.page, 1, reason: '收起后停在音乐卡所在的这一页');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满时按返回键（back）收起，不用非点右上角箭头', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('m', 'music', '音乐', 0, 0, 4, 4, 0)];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')));
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isTrue);
    expect(c.focusedCard.value, isNull);

    c.back();
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isFalse);
    expect(find.byKey(const ValueKey('music-player-title')), findsNothing);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('铺满时点空白收起，点功能键不收起', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('m', 'music', '音乐', 0, 0, 4, 4, 0)];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    // 播放器四周留白，点上去要收起。
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')));
    await t.pumpAndSettle();
    final rect = t.getRect(find.byKey(const ValueKey('music-player-global')));
    await t.tapAt(Offset(rect.left + 8, rect.center.dy));
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isFalse, reason: '点空白要收起');

    // 再打开一次，点播放/暂停键：内层手势先赢，播放器不该跟着收。
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('music-player-toggle')));
    await t.pumpAndSettle();
    expect(c.musicDialogOpen, isTrue, reason: '点功能键不收起');
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('隐藏的音乐卡和关掉的播放器都不留在树上', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    c.cards = [
      const LauncherCard('m0', 'music', '音乐', 0, 0, 4, 4, 0),
      const LauncherCard('clock', 'clock', '时钟', 1, 0, 4, 2, 1),
    ];
    c.pageCount = 2;
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    await c.switchPage(0);
    await t.pumpAndSettle();
    expect(c.page, 0);
    expect(find.byKey(const ValueKey('music-card-open-panel')), findsOneWidget);

    await c.switchPage(1);
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('music-card-open-panel'), skipOffstage: false),
        findsNothing,
        reason: '不在画上的那一页要把音乐卡拆掉，不能在后台继续订媒体');

    await t.tap(find.byKey(const ValueKey('music-info')));
    await t.pumpAndSettle();
    expect(c.page, 1);
    expect(c.focusedCard.value, isNull);
    expect(find.byKey(const ValueKey('music-player-vinyl')), findsOneWidget);
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'title': '后台不该再刷这张卡',
    };
    g.stream.add(Map.of(g.state));
    await t.pump();
    expect(find.byKey(const ValueKey('music-player-vinyl')), findsOneWidget);

    c.dismissMusicDialog();
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('music-player-vinyl'), skipOffstage: false),
        findsNothing);
    expect(
        find.byKey(const ValueKey('music-card-open-panel'), skipOffstage: false),
        findsNothing);

    await c.switchPage(0);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('music-card-open-panel')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
  });

  testWidgets('音乐弹窗点启用频谱会申请权限，弹窗保持打开', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('xyz.i4o.uni.launcher/spectrum-control');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'status') {
        return {
          'granted': false,
          'available': false,
          'status': 'permission-required',
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    addTearDown(() async {
      c.dispose();
      await g.dispose();
    });
    c.openMusicDialog();
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(const Appearance(mode: 'dark'), true)),
        home: Scaffold(
            body: SizedBox(
                width: 1600,
                height: 760,
                child: GlobalMusicPlayer(controller: c)))));
    await t.pump();
    await t.pump();
    expect(c.musicDialogOpen, isTrue);
    expect(find.byKey(const ValueKey('enable-audio-spectrum')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('enable-audio-spectrum')));
    await t.pump();
    expect(c.musicDialogOpen, isTrue);
    expect(find.byKey(const ValueKey('music-player-global')), findsOneWidget);
    expect(calls.where((method) => method == 'permission').length, 1);
  });

  testWidgets('方案B来源图标：播控栏右侧纯图标、无文字无角标、按实际播放源跳转', (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final g = FakeGateway();
    g.state['demo'] = false;
    g.state['integrationPreferences'] = {
      'mediaPackage': 'com.tencent.qqmusiccar',
    };
    g.state['apps'] = [
      {
        'package': 'com.netease.cloudmusic.iot',
        'label': '网易云音乐',
        'enabled': true,
        'isMusic': true,
      },
      {
        'package': 'com.tencent.qqmusiccar',
        'label': 'QQ音乐',
        'enabled': true,
        'isMusic': true,
      },
    ];
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'source': 'com.netease.cloudmusic.iot',
    };
    final c = LauncherController(g);
    await c.initialize();
    addTearDown(() async {
      c.dispose();
      await g.dispose();
    });
    await t.pumpWidget(host(c));
    await t.pump(const Duration(milliseconds: 120));

    final btn = find.byKey(const ValueKey('music-player-source-app'));
    expect(btn, findsOneWidget);
    // 无文字、无箭头角标
    expect(find.descendant(of: btn, matching: find.byType(Text)), findsNothing);
    expect(
        find.descendant(
            of: btn, matching: find.byIcon(Icons.open_in_new_rounded)),
        findsNothing);
    expect(
        find.descendant(
            of: btn, matching: find.byIcon(Icons.north_east_rounded)),
        findsNothing);
    // 与播放键同轴居中且位于最右侧
    final btnCenter = t.getCenter(btn);
    final playCenter = t.getCenter(find.byKey(const ValueKey('music-player-toggle')));
    expect((btnCenter.dy - playCenter.dy).abs(), lessThan(1));
    expect(btnCenter.dx, greaterThan(playCenter.dx));

    // 点击优先跳转实际活跃播放源，而不是 prefs['mediaPackage']
    await t.tap(btn);
    await t.pump();
    expect(g.commands.last['action'], 'launch-app');
    expect(g.commands.last['value'], 'com.netease.cloudmusic.iot');

    // 原车蓝牙音源走 open-native-media-source
    g.state['media'] = {
      ...(g.state['media'] as Map<String, dynamic>),
      'carSourceType': 2,
      'source': 'com.android.bluetooth',
    };
    g.stream.add(Map.of(g.state));
    await t.pump();
    await t.tap(btn);
    await t.pump();
    expect(g.commands.last['action'], 'open-native-media-source');
    expect(g.commands.last['value'], 'bluetooth');

    // 演示态隐藏来源图标
    g.state['demo'] = true;
    g.stream.add(Map.of(g.state));
    await t.pump();
    expect(btn, findsNothing);

    await t.pumpWidget(const SizedBox());
  });
}
