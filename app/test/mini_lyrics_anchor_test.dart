import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/lyrics_view.dart';

/// 迷你歌词窗（卡片稿子档、铺满播放页共用）：当前行必须固定停在窗口的
/// 同一行上——奇数行正好居中，偶数行略偏下。
///
/// 2026-11-27 用户截图反馈：唱到最后一句时当前行滑到了窗口最底下，
/// 看着像歌词要掉出去。原因是窗口起点被 `clamp(0, total - count)` 夹住，
/// 曲尾没有下文可填就把当前行顶到了底部。改成固定槽位后，曲首/曲中/曲尾
/// 三处当前行的位置必须完全一样。
void main() {
  const texts = [
    '第零句',
    '第一句',
    '第二句',
    '第三句',
    '第四句',
    '第五句',
    '第六句',
    '第七句',
    '第八句',
  ];
  final timeline = jsonEncode({
    'v': 1,
    'lines': [
      for (var i = 0; i < texts.length; i++)
        {'t': i * 3000, 'd': 3000, 'x': texts[i]}
    ]
  });

  Future<double> activeCenter(WidgetTester t, int positionMs, int line) async {
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 420,
            height: 320,
            child: LyricsView(
              media: {
                'title': '固定槽位',
                'artist': '测试',
                'lyrics': texts.join('\n'),
                'lyricTimeline': timeline,
                'positionMs': positionMs,
                'durationMs': 24000,
                'positionKnown': true,
                'playing': false,
              },
              mini: true,
              visibleLines: 5,
              lineHeight: 29,
              activeLineHeight: 41,
              fontSize: 17.5,
              activeFontSize: 25,
            ),
          ),
        ),
      ),
    ));
    // The lyric window now has a short switch transition. Anchor invariants
    // describe its settled slot, not the intentional incoming offset.
    await t.pumpAndSettle();
    final rect = t.getRect(find.byKey(ValueKey('lyric-line-$line-active')));
    return rect.center.dy;
  }

  testWidgets('曲首 / 曲中 / 曲尾，当前行都停在同一高度', (t) async {
    final first = await activeCenter(t, 0, 0);
    final middle = await activeCenter(t, 12000, 4);
    final last = await activeCenter(t, 24000, 8);
    expect(middle, closeTo(first, .5));
    expect(last, closeTo(first, .5), reason: '唱到最后一句时当前行不能掉到窗口底部');
  });

  testWidgets('5 行窗口当前行居中：上方 2 行、下方 2 行', (t) async {
    final active = await activeCenter(t, 12000, 4);
    final above = t.getRect(find.byKey(const ValueKey('lyric-line-3-idle')));
    final below = t.getRect(find.byKey(const ValueKey('lyric-line-5-idle')));
    expect(active - above.bottom, greaterThan(0));
    expect(below.top - active, greaterThan(0));
    // 两行普通 + 当前行 + 两行普通：当前行的中心正好是整窗的垂直中心。
    expect(active, closeTo(t.getRect(find.byType(LyricsView)).center.dy, .5));
  });

  testWidgets('换句时每句只渲染一次并连续插值字号', (t) async {
    Widget view(int positionMs) => MaterialApp(
          theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 320,
              child: LyricsView(
                media: {
                  'title': '单层轨道',
                  'artist': '测试',
                  'lyricTimeline': timeline,
                  'positionMs': positionMs,
                  'durationMs': 24000,
                  'positionKnown': true,
                  'playing': false,
                },
                mini: true,
                visibleLines: 5,
                lineHeight: 29,
                activeLineHeight: 41,
                fontSize: 17.5,
                activeFontSize: 25,
              ),
            ),
          ),
        );

    await t.pumpWidget(view(12000));
    await t.pumpAndSettle();
    await t.pumpWidget(view(15000));
    await t.pump(const Duration(milliseconds: 180));

    expect(find.text('第四句'), findsOneWidget);
    expect(find.text('第五句'), findsOneWidget);
    final oldStyle = t.widget<Text>(find.text('第四句')).style!;
    final newStyle = t.widget<Text>(find.text('第五句')).style!;
    expect(oldStyle.fontSize, inExclusiveRange(17.5, 25));
    expect(newStyle.fontSize, inExclusiveRange(17.5, 25));
    expect(
      find.descendant(
        of: find.byType(LyricsView),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
  });

  testWidgets('过长的当前歌词自动换成两行且不显示省略号', (t) async {
    const longLine = '岁月留给我太多悲伤遗憾和那些始终没有说出口的话';
    final longTimeline = jsonEncode({
      'v': 1,
      'lines': [
        {'t': 0, 'd': 3000, 'x': '上一句'},
        {'t': 3000, 'd': 3000, 'x': longLine},
        {'t': 6000, 'd': 3000, 'x': '下一句'},
      ]
    });

    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: Scaffold(
        body: SizedBox(
          width: 320,
          height: 180,
          child: LyricsView(
            media: {
              'title': '长歌词换行',
              'artist': '测试',
              'lyricTimeline': longTimeline,
              'positionMs': 3000,
              'durationMs': 9000,
              'positionKnown': true,
              'playing': false,
            },
            mini: true,
            visibleLines: 3,
            lineHeight: 29,
            activeLineHeight: 41,
            fontSize: 17.5,
            activeFontSize: 25,
            textAlign: TextAlign.start,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final activeText = t.widget<Text>(find.text(longLine));
    expect(activeText.maxLines, 2);
    expect(activeText.softWrap, isTrue);
    expect(activeText.overflow, TextOverflow.clip);
    expect(t.getSize(find.text(longLine)).height, greaterThan(25 * 1.5));
    expect(t.getSize(find.text(longLine)).width, lessThan(320));
    expect(t.takeException(), isNull);
  });

  testWidgets('邻近当前行的字号和行距呈波浪式柔和递减', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: Scaffold(
        body: SizedBox(
          width: 420,
          height: 360,
          child: LyricsView(
            media: {
              'title': '波浪歌词',
              'artist': '测试',
              'lyrics': texts.join('\n'),
              'lyricTimeline': timeline,
              'positionMs': 12000,
              'durationMs': 24000,
              'positionKnown': true,
              'playing': false,
            },
            mini: true,
            visibleLines: 7,
            lineHeight: 30,
            activeLineHeight: 52,
            fontSize: 15,
            activeFontSize: 29,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final cur = t.widget<Text>(find.text('第四句')).style!.fontSize!;
    final nearNext = t.widget<Text>(find.text('第五句')).style!.fontSize!;
    final midNext = t.widget<Text>(find.text('第六句')).style!.fontSize!;
    final farNext = t.widget<Text>(find.text('第七句')).style!.fontSize!;
    expect(cur, greaterThan(nearNext));
    expect(nearNext, greaterThan(midNext));
    expect(midNext, greaterThan(farNext));

    final curDy = t.getCenter(find.text('第四句')).dy;
    final nearDy = t.getCenter(find.text('第五句')).dy;
    final midDy = t.getCenter(find.text('第六句')).dy;
    final farDy = t.getCenter(find.text('第七句')).dy;
    expect(nearDy - curDy, greaterThan(midDy - nearDy));
    expect(midDy - nearDy, greaterThan(farDy - midDy));
  });

  testWidgets('中英文混排换行当前歌词不被下一句或容器底部裁切', (t) async {
    const wrappedLine = '如愿以偿 - 陈淑桦 (Chan Sarah)';
    const nextLine = '人世间怎么看怎么沧桑';
    final mixedTimeline = jsonEncode({
      'v': 1,
      'lines': [
        {'t': 0, 'd': 5000, 'x': wrappedLine},
        {'t': 5000, 'd': 5000, 'x': nextLine},
      ]
    });

    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: Scaffold(
        body: SizedBox(
          width: 340,
          height: 130,
          child: LyricsView(
            media: {
              'title': '如愿以偿',
              'artist': '陈淑桦',
              'lyricTimeline': mixedTimeline,
              'positionMs': 1000,
              'durationMs': 10000,
              'positionKnown': true,
              'playing': false,
            },
            mini: true,
            visibleLines: 3,
            lineHeight: 27,
            activeLineHeight: 48,
            fontSize: 15.2,
            activeFontSize: 29.4,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final activeRect = t.getRect(find.text(wrappedLine));
    final nextRect = t.getRect(find.text(nextLine));
    final viewRect = t.getRect(find.byType(LyricsView));
    expect(activeRect.height, greaterThan(29.4 * 1.8), reason: '应完整折成两行');
    expect(nextRect.top, greaterThanOrEqualTo(activeRect.bottom - 1),
        reason: '下一句不能压在换行后的第二行上');
    expect(activeRect.bottom, lessThanOrEqualTo(viewRect.bottom),
        reason: '换行后的第二行不能超出歌词窗底部');
  });
}
