import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/lyric_timeline.dart';
import 'package:uni_launcher/model/lyrics.dart';
import 'package:uni_launcher/model/minus_one_layout.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/spatial_lyrics_view.dart';

final String _wordTimedPayload = jsonEncode({
  'v': 1,
  'lines': [
    {
      't': 1000,
      'd': 2400,
      'x': '夜色漫过',
      'w': [
        [1000, 600, '夜'],
        [1600, 600, '色'],
        [2200, 600, '漫'],
        [2800, 600, '过'],
      ],
    },
    {
      't': 5000,
      'd': 2400,
      'x': '星河万里',
      'w': [
        [5000, 600, '星'],
        [5600, 600, '河'],
        [6200, 600, '万'],
        [6800, 600, '里'],
      ],
    },
    {
      't': 9000,
      'd': 2000,
      'x': '夜色漫过',
      'w': [
        [9000, 500, '夜'],
        [9500, 500, '色'],
        [10000, 500, '漫'],
        [10500, 500, '过'],
      ],
    },
  ],
});

/// Returns the index of the glyph tile on [lineIdx] currently exhibiting the
/// strongest 3D wave scale (`m[0,0]`) in `MinusOneLyricStyle.glyphCloud3d`.
int _peakGlyphIndex(WidgetTester tester, int lineIdx, int tokenCount) {
  var bestIdx = -1;
  var bestScale = -1.0;
  for (var i = 0; i < tokenCount; i++) {
    final node = find.byKey(ValueKey('glyph-node-$lineIdx-$i'));
    expect(node, findsOneWidget);
    final transform = tester.widget<Transform>(
      find.descendant(of: node, matching: find.byType(Transform)),
    );
    final sx = transform.transform.entry(0, 0);
    if (sx > bestScale) {
      bestScale = sx;
      bestIdx = i;
    }
  }
  return bestIdx;
}

void main() {
  group('LyricPlaybackClock & resolveLyricActiveLine', () {
    test('clamps sub-threshold native re-anchor jitter during normal playback',
        () {
      final clock = LyricPlaybackClock();
      const track = 'netease|Song A|Artist A';
      const sig = 'sig-v1';

      // Anchor at 1000ms @ t=10000; extrapolate to t=11850 -> 2850ms.
      final s1 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 1000,
          'sampledAtMs': 10000,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 11850,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s1.positionMs, 2850);
      expect(s1.backwardSeek, isFalse);

      // Coarse 1s session update re-anchors native backward to 2000ms @ t=11900 (-850ms).
      final s2 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 2000,
          'sampledAtMs': 11900,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 11920,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s2.positionMs, 2850);
      expect(s2.backwardSeek, isFalse);

      // Once wall-clock extrapolation catches up (t=12900 -> 3000ms), advances smoothly.
      final s3 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 2000,
          'sampledAtMs': 11900,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 12900,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s3.positionMs, 3000);
      expect(s3.backwardSeek, isFalse);
    });

    test('allows intentional backward seek, restart-to-zero, and paused scrub',
        () {
      final clock = LyricPlaybackClock();
      const track = 'netease|Song A|Artist A';
      const sig = 'sig-v1';

      clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 8200,
          'sampledAtMs': 20000,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 20200,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(clock.positionMs, 8400);

      // Active user seek back to 2100ms (>= 1500ms backward delta).
      final seek = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 2100,
          'sampledAtMs': 20300,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 20310,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(seek.positionMs, 2110);
      expect(seek.backwardSeek, isTrue);

      // Pause with -310ms native drift holds 2110ms without backward twitch.
      final paused = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 1800,
          'sampledAtMs': 20400,
          'durationMs': 180000,
          'playing': false,
          'positionKnown': true,
        }),
        nowMs: 20400,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(paused.positionMs, 2110);
      expect(paused.backwardSeek, isFalse);

      // Unrelated telemetry rebuild while still paused at same anchor holds 2110ms.
      final pausedIdle = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 1800,
          'sampledAtMs': 20400,
          'durationMs': 180000,
          'playing': false,
          'positionKnown': true,
        }),
        nowMs: 21000,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(pausedIdle.positionMs, 2110);
      expect(pausedIdle.backwardSeek, isFalse);

      // User scrubs backward by 600ms while paused -> honored immediately.
      final pausedScrub = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 1200,
          'sampledAtMs': 21200,
          'durationMs': 180000,
          'playing': false,
          'positionKnown': true,
        }),
        nowMs: 21200,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(pausedScrub.positionMs, 1200);
      expect(pausedScrub.backwardSeek, isTrue);

      // Resume to 1200ms @ t=22000, advance to 1250ms, then restart track to 0ms (< 1500ms).
      clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 1200,
          'sampledAtMs': 22000,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 22050,
        trackSignature: track,
        lyricSignature: sig,
      );
      final restart = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 0,
          'sampledAtMs': 22100,
          'durationMs': 180000,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 22110,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(restart.positionMs, 10);
      expect(restart.backwardSeek, isTrue);
    });

    test('duplicate chorus lines match nearest forward occurrence and never regress',
        () {
      final lyrics = Lyrics.parse(
        '[00:01.00]主歌一\n'
        '[00:05.00]副歌重句\n'
        '[00:10.00]主歌二\n'
        '[00:15.00]过渡句\n'
        '[00:20.00]副歌重句\n',
      );

      // Just before second chorus at 19.8s (activeAt=3), early liveLine '副歌重句'
      // must pick index 4 (second chorus), NOT index 1 (first chorus).
      final resolved = resolveLyricActiveLine(
        lyrics: lyrics,
        timelineKnown: true,
        positionMs: 19800,
        liveLine: '副歌重句',
        currentActive: 3,
        allowBackward: false,
      );
      expect(resolved, 4);

      // Once at index 4, a lagging liveLine ('过渡句', index 3) cannot pull active backward.
      final held = resolveLyricActiveLine(
        lyrics: lyrics,
        timelineKnown: true,
        positionMs: 20200,
        liveLine: '过渡句',
        currentActive: 4,
        allowBackward: false,
      );
      expect(held, 4);
    });

    test('LyricTimeline.parse preserves trailing spaces in word tokens', () {
      final parsed = LyricTimeline.parse(jsonEncode({
        'v': 1,
        'lines': [
          {
            't': 0,
            'd': 1000,
            'x': '钟镇涛 - 你是',
            'w': [
              [0, 200, '钟'],
              [200, 200, '镇'],
              [400, 200, '涛 '],
              [600, 200, '- '],
              [800, 100, '你'],
              [900, 100, '是'],
            ],
          }
        ],
      }));
      expect(parsed.lines.single.words.map((w) => w.text).toList(),
          ['钟', '镇', '涛 ', '- ', '你', '是']);
      expect(parsed.lines.single.wordFillAt(850).completed, '钟镇涛 - ');
    });
  });

  group('SpatialLyricsView glyphCloud3d playback stability', () {
    testWidgets(
        '3D word-by-word wave never jumps backward on re-anchor jitter or lagging lyricLine, '
        'yet rewinds immediately on intentional seek, track switch, and lyric refresh',
        (tester) async {
      var fakeNowMs = 50000;

      Widget host(Map<String, dynamic> media) => MaterialApp(
            theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(
                body: SizedBox(
                  width: 1600,
                  height: 720,
                  child: SpatialLyricsView(
                    media: media,
                    style: MinusOneLyricStyle.glyphCloud3d,
                    nowMs: () => fakeNowMs,
                  ),
                ),
              ),
            ),
          );

      // 1) Normal playback reaches 2500ms ('漫', token index 2 of line 0).
      fakeNowMs = 51500;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲A',
        'artist': '歌手甲',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'playing': true,
        'positionKnown': true,
        'positionMs': 1000,
        'sampledAtMs': 50000,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(_peakGlyphIndex(tester, 0, 4), 2);

      // 2) Native re-anchors backward by -800ms (1700ms -> '色' token 1) while playing:
      //    3D glyph wave must NOT jump backward from token 2 to token 1.
      fakeNowMs = 51600;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲A',
        'artist': '歌手甲',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'playing': true,
        'positionKnown': true,
        'positionMs': 1700,
        'sampledAtMs': 51600,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(_peakGlyphIndex(tester, 0, 4), 2);

      // 3) Advance across line boundary into line 1 (5900ms -> '河', token 1 of line 1),
      //    even while stale lyricLine still reports line 0 ('夜色漫过', which also matches
      //    duplicate line 2!) and native later jitters back to 4800ms (-1100ms across line boundary).
      fakeNowMs = 55800;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲A',
        'artist': '歌手甲',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'lyricLine': '夜色漫过',
        'playing': true,
        'positionKnown': true,
        'positionMs': 1700,
        'sampledAtMs': 51600,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
      expect(_peakGlyphIndex(tester, 1, 4), 1);

      // Cross-boundary backward jitter (-1100ms to 4800ms): must stay on line 1 token 1!
      fakeNowMs = 55900;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲A',
        'artist': '歌手甲',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'lyricLine': '夜色漫过',
        'playing': true,
        'positionKnown': true,
        'positionMs': 4800,
        'sampledAtMs': 55900,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
      expect(_peakGlyphIndex(tester, 1, 4), 1);

      // 4) Intentional user backward seek to 1200ms ('夜', token 0 of line 0),
      //    even when stale lyricLine still says '星河万里': must rewind immediately!
      fakeNowMs = 56000;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲A',
        'artist': '歌手甲',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'lyricLine': '星河万里',
        'playing': true,
        'positionKnown': true,
        'positionMs': 1200,
        'sampledAtMs': 56000,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-0-0')), findsOneWidget);
      expect(_peakGlyphIndex(tester, 0, 4), 0);

      // 5) Track switch while paused + subsequent word-timed lyric refresh:
      //    starts with plain LRC at 5800ms, then refreshes to word-timed timeline at 5800ms.
      fakeNowMs = 60000;
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲B',
        'artist': '歌手乙',
        'lyrics': '[00:01.00]夜色漫过\n[00:05.00]星河万里',
        'lyricTimeline': '',
        'playing': false,
        'positionKnown': true,
        'positionMs': 5800,
        'sampledAtMs': 60000,
        'durationMs': 200000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);

      // Word-timed timeline resolves asynchronously at 5800ms ('河', token 1 of line 1).
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲B',
        'artist': '歌手乙',
        'lyrics': '[00:01.00]夜色漫过\n[00:05.00]星河万里',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'playing': false,
        'positionKnown': true,
        'positionMs': 5800,
        'sampledAtMs': 60000,
        'durationMs': 200000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
      expect(_peakGlyphIndex(tester, 1, 4), 1);

      // Paused slider scrub back to 1100ms ('夜', token 0 of line 0).
      await tester.pumpWidget(host({
        'source': 'com.netease.cloudmusic.iot',
        'title': '测试曲B',
        'artist': '歌手乙',
        'lyrics': '[00:01.00]夜色漫过\n[00:05.00]星河万里',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineWords': true,
        'playing': false,
        'positionKnown': true,
        'positionMs': 1100,
        'sampledAtMs': 60500,
        'durationMs': 200000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-0-0')), findsOneWidget);
      expect(_peakGlyphIndex(tester, 0, 4), 0);
      expect(tester.takeException(), isNull);
    });

    test('absorbs forward-anchor clock lag (-1827ms) without triggering backwardSeek',
        () {
      final clock = LyricPlaybackClock();
      const track = 'com.uestcit.jimu.music|Losin\' The Love|Joy Enriquez';
      const sig = 'netease|Losin\' The Love';

      // Initial anchor at 33337ms @ t=614838; extrapolated 155469ms later -> 188806ms.
      final s1 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 33337,
          'sampledAtMs': 614838,
          'durationMs': 281835,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 770307,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s1.positionMs, 188806);
      expect(s1.backwardSeek, isFalse);

      // JimuMusicSession re-syncs PlaybackState forward (186979 > 33337) with -1827ms lag.
      final s2 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 186979,
          'sampledAtMs': 770307,
          'durationMs': 281835,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 770350,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s2.positionMs, 188806);
      expect(s2.backwardSeek, isFalse);

      // Once wall-clock extrapolation from new anchor catches up, advances normally.
      final s3 = clock.sample(
        MediaTimeline.fromJson({
          'positionMs': 186979,
          'sampledAtMs': 770307,
          'durationMs': 281835,
          'playing': true,
          'positionKnown': true,
        }),
        nowMs: 772500,
        trackSignature: track,
        lyricSignature: sig,
      );
      expect(s3.positionMs, 189172);
      expect(s3.backwardSeek, isFalse);
    });

    testWidgets(
        'glyphCloud3d stays on current sentence when forward anchor lags -1827ms or timeline upgrades',
        (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var fakeNowMs = 10000;
      Widget host(Map<String, dynamic> media) => MaterialApp(
            theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(
                body: SizedBox(
                  width: 1920,
                  height: 700,
                  child: SpatialLyricsView(
                    media: media,
                    style: MinusOneLyricStyle.glyphCloud3d,
                    nowMs: () => fakeNowMs,
                  ),
                ),
              ),
            ),
          );

      // Anchor at 1000ms @ 10000ms; advance to 5600ms -> line 1 ('星河万里').
      await tester.pumpWidget(host({
        'source': 'com.uestcit.jimu.music',
        'title': '测试漂移',
        'artist': '歌手',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineLabel': '网易云音乐',
        'lyricTimelineWords': true,
        'playing': true,
        'positionKnown': true,
        'positionMs': 1000,
        'sampledAtMs': 10000,
        'durationMs': 180000,
      }));
      fakeNowMs = 14600;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('glyph-char-0-0')), findsNothing);

      // Native forward-anchor re-sync lags -1827ms behind extrapolated 5600ms (3773 > 1000):
      // must NOT snap back to line 0 ('夜色漫过') and replay line 1.
      fakeNowMs = 14650;
      await tester.pumpWidget(host({
        'source': 'com.uestcit.jimu.music',
        'title': '测试漂移',
        'artist': '歌手',
        'lyricTimeline': _wordTimedPayload,
        'lyricTimelineLabel': '网易云音乐',
        'lyricTimelineWords': true,
        'playing': true,
        'positionKnown': true,
        'positionMs': 3773,
        'sampledAtMs': 14600,
        'durationMs': 180000,
      }));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('glyph-char-0-0')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
