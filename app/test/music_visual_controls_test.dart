import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/screens/global_dock_app.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/card_content.dart';
import 'package:uni_launcher/widgets/dock_climate_button.dart';
import 'package:uni_launcher/widgets/dock_music_progress_background.dart';
import 'package:uni_launcher/widgets/spectrum_painter.dart';
import 'package:uni_launcher/screens/settings_screen.dart';
import 'fake_gateway.dart';

void main() {
  Future<(LauncherController, FakeGateway)> setup(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final controller = LauncherController(g);
    await controller.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      controller.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    return (controller, g);
  }

  Widget host(Widget child, {Appearance a = const Appearance()}) => MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(a, true)),
      home: Scaffold(body: Center(child: child)));

  testWidgets('music body opens the fullscreen player; edit suppresses it',
      (t) async {
    final (c, _) = await setup(t);
    Future<void> card() => t.pumpWidget(host(SizedBox(
        width: 600,
        height: 400,
        child: CardContent(
            card: const LauncherCard('m', 'music', '音乐', 0, 0, 4, 3, 0),
            controller: c))));
    await card();
    await t.pumpAndSettle();
    await t.tap(find.text('午夜立交'));
    await t.pumpAndSettle();
    // 稿子 f5：点进卡片就把这张卡铺满整页（铺满层在桌面里，这里断言状态）。
    expect(c.focusedCard.value, isNotNull);
    c.unfocusCard();
    await t.pumpAndSettle();
    expect(c.focusedCard.value, isNull);
    c.editing = true;
    await card();
    await t.pumpAndSettle();
    await t.tap(find.text('午夜立交'));
    await t.pumpAndSettle();
    expect(c.focusedCard.value, isNull, reason: '编辑态不该铺满');
  });

  testWidgets(
      'dock lyrics and spectrum default off and toggle independently with wrapped lyrics',
      (t) async {
    final (c, g) = await setup(t);
    g.state['media'] = {
      ...g.state['media'] as Map,
      'lyrics': '[00:00]路灯把夜烫出一个洞\n[00:04]高架在头顶慢慢合拢',
      'positionMs': 1000,
      'positionKnown': true,
      'playing': false,
    };
    g.stream.add(Map.of(g.state));
    expect(c.appearance.dockMusicLyrics, isFalse);
    expect(c.appearance.dockMusicVisual, isFalse);
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pumpAndSettle();
    // Default OFF: song title marquee on top, artist marquee on bottom; no lyrics/spectrum.
    expect(find.byKey(const ValueKey('dock-lyrics')), findsNothing);
    expect(find.byKey(const ValueKey('dock-music-spectrum')), findsNothing);
    expect(find.byKey(const ValueKey('dock-track-marquee')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-artist-marquee')), findsOneWidget);

    // Enable dock lyrics -> upper row wraps rotating lyric without ellipsis/marquee,
    // lower row shows "歌名 - 歌手" marquee.
    c.setAppearance(c.appearance.copyWith(dockMusicLyrics: true), save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-lyrics')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-music-spectrum')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('dock-lyrics')),
            matching: find.text('路灯把夜烫出一个洞')),
        findsOneWidget);
    final lyricText = t.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('dock-lyrics')),
        matching: find.byType(Text)));
    expect(lyricText.softWrap, isTrue);
    expect(lyricText.overflow, isNot(TextOverflow.ellipsis));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('dock-track-marquee')),
            matching: find.text('午夜立交 - 昼夜电台')),
        findsOneWidget);

    // Enable dock spectrum -> spectrum renders right of playback controls and splits
    // remaining width 50/50 with media info area (artwork + lyrics + song info).
    c.setAppearance(c.appearance.copyWith(dockMusicVisual: true), save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-music-spectrum')), findsOneWidget);
    expect(find.byKey(const ValueKey('audio-spectrum-paint')), findsOneWidget);
    final infoRect = t.getRect(find.byKey(const ValueKey('dock-music-info')));
    final specRect = t.getRect(find.byKey(const ValueKey('dock-music-spectrum')));
    expect((infoRect.width - specRect.width).abs(), lessThan(2.0),
        reason: 'Media info and spectrum must equally split remaining space');

    g.state['media'] = {
      ...g.state['media'] as Map,
      'title': '新曲目',
      'artist': '新歌手',
      'lyricLine': '这是一句很长的歌词测试自动换行绝不使用省略号或跑马灯',
      'lyrics': '[00:00]这是一句很长的歌词测试自动换行绝不使用省略号或跑马灯',
    };
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('audio-spectrum-paint')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('dock-lyrics')),
            matching: find.text('这是一句很长的歌词测试自动换行绝不使用省略号或跑马灯')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('dock-track-marquee')),
            matching: find.text('新曲目 - 新歌手')),
        findsOneWidget);
  });

  testWidgets('dock subtitle always shows the artist, never the lyric line',
      (t) async {
    final (c, g) = await setup(t);
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pumpAndSettle();
    final subtitle = find.byKey(const ValueKey('dock-artist-marquee'));
    expect(subtitle, findsOneWidget);
    final artist = '${(g.state['media'] as Map)['artist']}';
    expect(find.descendant(of: subtitle, matching: find.text(artist)),
        findsOneWidget);
    g.state['media'] = {
      ...g.state['media'] as Map,
      'lyricLine': '一句歌词',
      'lyricTimeline': [
        {'t': 0, 'text': '一句歌词'}
      ],
    };
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(find.descendant(of: subtitle, matching: find.text(artist)),
        findsOneWidget);
    expect(find.descendant(of: subtitle, matching: find.text('一句歌词')),
        findsNothing);
  });

  testWidgets(
      'fan flower stays a flower; fan bars light up to the current gear; AUTO pill commands auto',
      (t) async {
    final (c, g) = await setup(t);
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic> n({bool? auto, int? fan}) => {
          'demo': false,
          'climate': const {},
          'vehicle': {
            'connected': true,
            'fields': {
              if (auto != null)
                'auto': {'valid': true, 'value': auto, 'updatedAtMs': now},
              if (fan != null)
                'fan': {'valid': true, 'value': fan, 'updatedAtMs': now},
            }
          }
        };
    // 手动风量单元：上面四瓣花、下面七根柱，整块只占一个 72 方格。
    await t.pumpWidget(
        host(DockFanCluster(controller: c, native: n(auto: false, fan: 4))));
    expect(find.byKey(const ValueKey('dock-fan-flower')), findsOneWidget);
    expect(find.text('AUTO'), findsNothing);
    // 风量柱：七档与原生 fan 一一对应，不再折成三档。
    for (var index = 1; index <= 7; index++) {
      expect(find.byKey(ValueKey('dock-fan-segment-$index')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('dock-fan-segment-8')), findsNothing);
    Color segColor(int index) =>
        ((t.widget<Container>(find.byKey(ValueKey('dock-fan-segment-$index'))))
                .decoration! as BoxDecoration)
            .color!;
    // 4 档：前 4 根亮、后 3 根暗，且暗柱仍有可见度（实车要求，不是全透明）。
    expect(segColor(4), isNot(segColor(5)));
    expect(segColor(5), segColor(7));
    expect(segColor(7).a, greaterThan(.05));
    // 1 档只亮第一根；7 档亮满。
    await t.pumpWidget(host(DockFanCluster(controller: c, native: n(fan: 1))));
    expect(segColor(1), isNot(segColor(2)));
    expect(segColor(2), segColor(7));
    await t.pumpWidget(host(DockFanCluster(controller: c, native: n(fan: 7))));
    expect(segColor(7), segColor(1));
    // 遥测缺失时没有柱被点亮。
    await t.pumpWidget(host(DockFanCluster(
        controller: c, native: {'demo': false, 'climate': const {}})));
    expect(segColor(1), segColor(7));
    // 自动空调时 dock 这一格显示「上四瓣花 + 下纯字 AUTO」（样式 2），
    // 定宽定高不挤占左右胶囊间距。
    g.state['climate'] = {...g.state['climate'] as Map, 'auto': true};
    g.stream.add(Map.of(g.state));
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-auto-pill')), findsNothing);
    expect(find.byKey(const ValueKey('dock-fan-flower')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsOneWidget);
    expect(find.text('AUTO'), findsOneWidget);
    expect(find.byTooltip('空调与座椅，自动风量'), findsOneWidget);
  });

  testWidgets(
      'dock music progress background stays inside its area and keeps climate width',
      (t) async {
    final (c, g) = await setup(t);
    final now = DateTime.now().millisecondsSinceEpoch;
    g.state['media'] = {
      ...g.state['media'] as Map,
      'playing': true,
      'positionKnown': true,
      'positionMs': 50000,
      'durationMs': 200000,
      'sampledAtMs': now
    };
    g.stream.add(Map.of(g.state));
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('dock-music-progress')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('dock-music-progress')),
            matching: find.byType(BackdropFilter)),
        findsNothing);
    final climate = t.getRect(find.byKey(const ValueKey('dock-climate-frame')));
    final music = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
    expect(climate.width, greaterThan(0));
    // 音乐区域保留可用宽度；进度背景开关不影响空调区域。
    expect(music.width, greaterThan(500));

    c.setAppearance(c.appearance.copyWith(dockMusicProgressBackground: false));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('dock-music-progress')), findsNothing);
    expect(t.getRect(find.byKey(const ValueKey('dock-climate-frame'))).width,
        climate.width);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'enabled dock spectrum sits right of controls while dock shortcuts stay independent and fold on narrow width',
      (t) async {
    final (c, g) = await setup(t);
    g.state['apps'] = [
      for (var i = 1; i <= 7; i++)
        {
          'id': 'app.$i/.Main',
          'package': 'app.$i',
          'label': '应用$i',
          'enabled': true,
          'launchable': true,
        },
    ];
    g.stream.add(Map.of(g.state));
    c.setAppearance(c.appearance.copyWith(dockMusicVisual: true), save: false);
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pumpAndSettle();

    final artwork = t.getRect(find.byKey(const ValueKey('dock-music-artwork')));
    final metadata = t.getRect(find.byKey(const ValueKey('dock-track-title')));
    final controls =
        t.getRect(find.byKey(const ValueKey('dock-music-controls')));
    final spectrum =
        t.getRect(find.byKey(const ValueKey('dock-music-spectrum')));
    final uni = t.getRect(find.byKey(const ValueKey('uni-menu')));

    // No "+" add button on the bottom dock; management lives in the UNI popup menu.
    expect(find.byKey(const ValueKey('dock-shortcuts-add')), findsNothing);

    // Left-to-right order: artwork -> song info -> playback controls -> spectrum -> UNI
    expect(artwork.right, lessThanOrEqualTo(metadata.left));
    expect(metadata.right, lessThanOrEqualTo(controls.left));
    expect(controls.right, lessThanOrEqualTo(spectrum.left));
    expect(spectrum.right, lessThanOrEqualTo(uni.left));

    // Open UNI popup menu -> "底栏快捷应用" opens the management picker directly.
    await t.tap(find.byKey(const ValueKey('uni-menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('uni-menu-dock-shortcuts')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('uni-menu-dock-shortcuts')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-shortcut-picker-save')),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dock-shortcut-option-app.1/.Main')));
    await t.tap(find.byKey(const ValueKey('dock-shortcut-picker-save')));
    await t.pumpAndSettle();
    expect(c.dockShortcutApps, ['app.1/.Main']);
    expect(find.byKey(const ValueKey('dock-shortcuts-add')), findsNothing);
    expect(find.byKey(const ValueKey('dock-shortcuts-inline')), findsOneWidget);

    // Dock shortcuts are capped at 6 and completely independent from card sharedShortcutApps.
    await c.setSharedShortcutApps(['app.7/.Main']);
    await c.setDockShortcutApps([
      'app.1/.Main',
      'app.2/.Main',
      'app.3/.Main',
    ]);
    await t.pumpAndSettle();
    expect(c.dockShortcutApps.length, 3);
    expect(c.sharedShortcutApps, ['app.7/.Main']);
    expect(c.dockShortcutApps, isNot(contains('app.7/.Main')));
    expect(find.byKey(const ValueKey('dock-shortcuts-inline')), findsOneWidget);

    // Adding 7 apps clamps cleanly to max 6; with spectrum ON at 1600px, 6 apps fold to preserve music width.
    await c.setDockShortcutApps([
      'app.1/.Main',
      'app.2/.Main',
      'app.3/.Main',
      'app.4/.Main',
      'app.5/.Main',
      'app.6/.Main',
      'app.7/.Main',
    ]);
    await t.pumpAndSettle();
    expect(c.dockShortcutApps.length, 6);
    expect(find.byKey(const ValueKey('dock-shortcuts-fold')), findsOneWidget);

    // With spectrum OFF (default), all 6 shortcuts fit inline at 1600px; on narrow 1420px they fold again.
    c.setAppearance(c.appearance.copyWith(dockMusicVisual: false), save: false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-shortcuts-inline')), findsOneWidget);

    // On a narrower width where 6 inline icons would cramp the music bar, fold into a menu button.
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(c.appearance, true)),
        home: Scaffold(
            body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                    width: 1420,
                    height: Design.px(96),
                    child: BottomDock(controller: c))))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-shortcuts-fold')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-shortcuts-inline')), findsNothing);

    // Tapping fold button opens UNI-styled popup menu listing all 6 dock shortcuts + manage entry.
    await t.tap(find.byKey(const ValueKey('dock-shortcuts-fold')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-shortcuts-popup')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-shortcut-menu-app.1/.Main')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('dock-shortcuts-manage')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dock-shortcut-menu-app.1/.Main')));
    await t.pumpAndSettle();
    expect(g.commands.last['action'], 'launch-app');
    expect(g.commands.last['value'], 'app.1/.Main');
    expect(t.takeException(), isNull);
  });

  testWidgets('liquid dock progress fills the glass height and stops ticking',
      (t) async {
    Future<void> show(
            {bool playing = true,
            bool reduceMotion = false,
            int duration = 200000,
            int position = 60000}) =>
        t.pumpWidget(host(
            MediaQuery(
                data: MediaQueryData(disableAnimations: reduceMotion),
                child: SizedBox(
                  width: 400,
                  height: 72,
                  child: DockMusicProgressBackground(
                      enabled: true,
                      media: {
                        'playing': playing,
                        'positionMs': position,
                        'durationMs': duration
                      },
                      child: const SizedBox.expand(key: ValueKey('controls'))),
                )),
            a: const Appearance(themeStyle: 'blueGlass', mode: 'dark')));

    final progress = find.byKey(const ValueKey('dock-music-progress'));
    await show();
    await t.pump(const Duration(milliseconds: 80));
    final controls = t.getRect(find.byKey(const ValueKey('controls')));
    final lens = t.getRect(progress);
    expect(lens, controls);
    expect(
        progress,
        paints
          ..rect()
          ..rect()
          ..rect()
          ..path()
          ..line()
          ..circle());
    expect(progress, paintsExactlyCountTimes(#drawRRect, 0));
    expect(t.binding.transientCallbackCount, 1);

    await show(playing: false);
    await t.pumpAndSettle();
    expect(
        progress,
        paints
          ..rect()
          ..rect()
          ..rect()
          ..path()
          ..line()
          ..circle());
    expect(t.binding.transientCallbackCount, 0);

    await show(reduceMotion: true);
    await t.pumpAndSettle();
    expect(
        progress,
        paints
          ..rect()
          ..rect()
          ..rect()
          ..path()
          ..line()
          ..circle());
    expect(t.binding.transientCallbackCount, 0);

    await show(duration: 0);
    await t.pumpAndSettle();
    expect(progress, paintsExactlyCountTimes(#drawRRect, 0));
    expect(progress, paintsExactlyCountTimes(#drawRect, 0));
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('glass climate and music frames align in both dock layouts',
      (t) async {
    final (c, _) = await setup(t);
    for (final layout in ['floating', 'full']) {
      for (final visual in [true, false]) {
        c.setAppearance(c.appearance.copyWith(dockSize: 'extraLarge'));
        c.setAppearance(c.appearance.copyWith(
            themeStyle: 'blueGlass',
            dockLayout: layout,
            dockMusicVisual: visual));
        await t.pumpWidget(GlobalDockApp(controller: c));
        await t.pump(const Duration(milliseconds: 100));
        final climate =
            t.getRect(find.byKey(const ValueKey('dock-climate-frame')));
        final music = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
        expect(climate.height, closeTo(music.height, .1),
            reason: '$layout $visual');
        expect(climate.center.dy, closeTo(music.center.dy, .1),
            reason: '$layout $visual');
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets(
      'style settings use static previews and persist by normal appearance repository',
      (t) async {
    final (c, g) = await setup(t);
    await t.pumpWidget(AnimatedBuilder(
        animation: c,
        builder: (context, _) =>
            host(SpectrumSettings(controller: c), a: c.appearance)));
    for (final style in spectrumStyleLabels.keys) {
      await t.tap(find.byKey(ValueKey('spectrum-style-$style')));
      await t.pumpAndSettle();
      expect(c.appearance.spectrumStyle, style);
      await c.persist();
      expect(jsonDecode(g.saved!)['preferences']['spectrumStyle'], style);
    }
    final restored = FakeGateway()..state['savedDesign'] = g.saved;
    final loaded = LauncherController(restored);
    await loaded.initialize();
    expect(loaded.appearance.spectrumStyle, 'outline');
    loaded.dispose();
    await restored.dispose();
    expect(const Appearance().spectrumStyle, 'segments');
    expect(
        Appearance.fromJson({'spectrumStyle': 'bars'}).spectrumStyle, 'bars');
    expect(Appearance.fromJson({'spectrumStyle': 'invalid'}).spectrumStyle,
        'bars');
    expect(const Appearance().dockMusicProgressBackground, isTrue);
    expect(
        Appearance.fromJson({'dockMusicProgressBackground': false})
            .dockMusicProgressBackground,
        isFalse);
    expect(
        Appearance.fromJson({'dockMusicProgressBackground': 'invalid'})
            .dockMusicProgressBackground,
        isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('dock music progress setting toggles and persists', (t) async {
    final (c, g) = await setup(t);
    await t.pumpWidget(AnimatedBuilder(
        animation: c,
        builder: (context, _) =>
            host(SpectrumSettings(controller: c), a: c.appearance)));
    expect(find.text('音乐进度动态背景'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dock-music-progress-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.dockMusicProgressBackground, isFalse);
    await c.persist();
    expect(jsonDecode(g.saved!)['preferences']['dockMusicProgressBackground'],
        isFalse);
    final restored = FakeGateway()..state['savedDesign'] = g.saved;
    final loaded = LauncherController(restored);
    await loaded.initialize();
    expect(loaded.appearance.dockMusicProgressBackground, isFalse);
    loaded.dispose();
    await restored.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets('dock music visual setting toggles and persists', (t) async {
    final (c, g) = await setup(t);
    await t.pumpWidget(AnimatedBuilder(
        animation: c,
        builder: (context, _) =>
            host(DockSettings(controller: c), a: c.appearance)));
    expect(find.text('底部音乐工具条'), findsOneWidget);
    // 2026-12-07 默认改为关闭：先确认默认值，点一次开、再点一次关。
    expect(c.appearance.dockMusicVisual, isFalse);
    await t.tap(find.byKey(const ValueKey('dock-music-visual-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.dockMusicVisual, isTrue);
    await t.tap(find.byKey(const ValueKey('dock-music-visual-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.dockMusicVisual, isFalse);
    await c.persist();
    expect(jsonDecode(g.saved!)['preferences']['dockMusicVisual'], isFalse);
    final restored = FakeGateway()..state['savedDesign'] = g.saved;
    final loaded = LauncherController(restored);
    await loaded.initialize();
    expect(loaded.appearance.dockMusicVisual, isFalse);
    loaded.dispose();
    await restored.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'dock lyrics center metadata, cap music bar width without spectrum, match shortcut spacing, and update dock live while editing',
      (t) async {
    final (c, g) = await setup(t);
    g.state['apps'] = [
      for (var i = 1; i <= 4; i++)
        {
          'id': 'app.$i/.Main',
          'package': 'app.$i',
          'label': '应用$i',
          'enabled': true,
          'launchable': true,
        },
    ];
    g.state['media'] = {
      ...g.state['media'] as Map,
      'title': '温暖',
      'artist': '许巍',
      'lyrics': '[00:00]我爱蓝色夜晚漫天的星光',
      'positionMs': 500,
      'positionKnown': true,
      'playing': false,
    };
    g.stream.add(Map.of(g.state));
    c.setAppearance(
        c.appearance.copyWith(dockMusicLyrics: true, dockMusicVisual: false),
        save: false);
    await t.pumpWidget(GlobalDockApp(controller: c));
    await t.pumpAndSettle();

    // 1. Lyric + song/artist block stays vertically centered inside dock-music-frame.
    final frame = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
    final metadata = t.getRect(find.byKey(const ValueKey('dock-track-title')));
    final topInset = metadata.top - frame.top;
    final bottomInset = frame.bottom - metadata.bottom;
    expect((topInset - bottomInset).abs(), lessThan(4.0),
        reason: 'Lyric and song/artist should be vertically centered');
    expect(bottomInset, greaterThanOrEqualTo(10.0),
        reason: 'Song/artist label should not hug the bottom border');

    // 2. Without spectrum, music bar respects maxWidth instead of stretching to 778px.
    expect(frame.width, lessThanOrEqualTo(540.5));
    expect(frame.width, greaterThan(500));

    // Enabling spectrum removes the cap so the spectrum gets room.
    c.setAppearance(c.appearance.copyWith(dockMusicVisual: true), save: false);
    await t.pumpAndSettle();
    final wideFrame = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
    expect(wideFrame.width, greaterThan(650));

    // Disable spectrum again and open dock shortcuts picker.
    c.setAppearance(c.appearance.copyWith(dockMusicVisual: false), save: false);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('uni-menu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('uni-menu-dock-shortcuts')));
    await t.pumpAndSettle();

    // 3. Toggling shortcuts updates BottomDock live BEFORE pressing "完成".
    await t.tap(find.byKey(const ValueKey('dock-shortcut-option-app.1/.Main')));
    await t.pumpAndSettle();
    expect(c.dockShortcutApps, ['app.1/.Main']);
    expect(find.byKey(const ValueKey('dock-shortcut-app.1/.Main')),
        findsOneWidget);

    await t.tap(find.byKey(const ValueKey('dock-shortcut-option-app.2/.Main')));
    await t.pumpAndSettle();
    expect(c.dockShortcutApps, ['app.1/.Main', 'app.2/.Main']);
    expect(find.byKey(const ValueKey('dock-shortcut-app.2/.Main')),
        findsOneWidget);

    await t.tap(find.byKey(const ValueKey('dock-shortcut-picker-save')));
    await t.pumpAndSettle();

    // 4. Shortcut button edge-to-edge gap matches left dock nav button gap (18).
    final backRect = t.getRect(find.byKey(const ValueKey('system-back')));
    final homeRect = t.getRect(find.byKey(const ValueKey('home')));
    final sc1Rect =
        t.getRect(find.byKey(const ValueKey('dock-shortcut-app.1/.Main')));
    final sc2Rect =
        t.getRect(find.byKey(const ValueKey('dock-shortcut-app.2/.Main')));
    expect(sc2Rect.left - sc1Rect.right,
        closeTo(homeRect.left - backRect.right, 0.2));
    expect(t.takeException(), isNull);
  });

  test('ambientHero spectrum painter renders distinct visuals for all 4 settings styles',
      () async {
    const levels = <double>[
      .2, .35, .5, .72, .9, .68, .44, .58, .82, .95, .7, .42,
      .28, .48, .66, .88, .74, .46, .34, .56, .79, .61, .35, .22,
    ];
    Future<List<int>> rasterize(String style) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      paintSpectrum(
        canvas,
        const Size(480, 172),
        levels: levels,
        accent: const Color(0xFF00E0C6),
        edge: const Color(0xFF31475E),
        style: style,
        ambientHero: true,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(480, 172);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      return bytes!.buffer.asUint8List();
    }

    final rendered = <String, List<int>>{};
    for (final style in spectrumStyleLabels.keys) {
      rendered[style] = await rasterize(style);
    }
    final styles = spectrumStyleLabels.keys.toList();
    for (var i = 0; i < styles.length; i++) {
      for (var j = i + 1; j < styles.length; j++) {
        expect(
          listEquals(rendered[styles[i]], rendered[styles[j]]),
          isFalse,
          reason:
              'ambientHero style "${styles[i]}" must differ visually from "${styles[j]}"',
        );
      }
    }
  });
}
