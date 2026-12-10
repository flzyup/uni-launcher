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
}
