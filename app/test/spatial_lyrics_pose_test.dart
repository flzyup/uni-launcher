import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/lyric_timeline.dart';
import 'package:uni_launcher/widgets/spatial_lyrics_view.dart';

void main() {
  group('sentencePose', () {
    test('active line sits on the focal plane at full strength', () {
      final pose = sentencePose(0);
      expect(pose.scale, 1);
      expect(pose.dy, 0);
      expect(pose.opacity, 1);
      expect(pose.blur, 0);
    });

    test('unsung lines sink below the active line and keep receding', () {
      var lastScale = double.infinity;
      var lastDy = 0.0;
      var lastOpacity = 1.0;
      for (var z = 0.0; z <= 3.0; z += .25) {
        final pose = sentencePose(z);
        expect(pose.dy, greaterThanOrEqualTo(0));
        expect(pose.scale, lessThanOrEqualTo(lastScale));
        expect(pose.dy, greaterThanOrEqualTo(lastDy));
        expect(pose.opacity, lessThanOrEqualTo(lastOpacity));
        lastScale = pose.scale;
        lastDy = pose.dy;
        lastOpacity = pose.opacity;
      }
    });

    test('lines above mirror the ones below and lean the other way', () {
      for (var z = .25; z <= 3; z += .25) {
        final below = sentencePose(z);
        final above = sentencePose(-z);
        expect(above.scale, closeTo(below.scale, 1e-9));
        expect(above.opacity, closeTo(below.opacity, 1e-9));
        expect(above.blur, closeTo(below.blur, 1e-9));
        expect(above.dy, closeTo(-below.dy, 1e-9));
        expect(above.tilt, closeTo(-below.tilt, 1e-9));
      }
      expect(sentencePose(1).tilt, lessThan(0));
      expect(sentencePose(-1).tilt, greaterThan(0));
      // 后仰角有上限：再远的行也不会躺平到读不出来。
      expect(sentencePose(3).tilt.abs(), lessThan(math.pi / 2));
    });
  });

  group('glyph wave', () {
    test('cursor maps sung characters onto token slots', () {
      const lengths = [1, 1, 2, 1];
      expect(glyphTokenCursor(lengths, 0), 0);
      expect(glyphTokenCursor(lengths, 2.5), closeTo(2.25, 1e-9));
      expect(glyphTokenCursor(lengths, 5), 4);
      expect(glyphTokenCursor(lengths, 99), 4);
    });

    test('whitespace in the timeline does not advance the cursor', () {
      const fill = LyricWordFill(
          completed: '夜 色 ', currentWord: '漫过', wordProgress01: .5);
      expect(glyphFilledChars(fill), 3);
    });

    test('stripped punctuation and full-width spaces do not shift token cursor', () {
      const creditFill = LyricWordFill(
        completed: '钟镇涛 - ',
        currentWord: '你',
        wordProgress01: .5,
      );
      expect(glyphFilledChars(creditFill), closeTo(3.5, 1e-9));

      const punctFill = LyricWordFill(
        completed: '如果，\u3000',
        currentWord: '你也',
        wordProgress01: .5,
      );
      expect(glyphFilledChars(punctFill), closeTo(3.0, 1e-9));
    });

    test('bump peaks on the sung token and its slope is antisymmetric', () {
      expect(glyphWaveBump(0), 1);
      expect(glyphWaveSlope(0), closeTo(0, 1e-9));
      for (var d = .25; d <= 2; d += .25) {
        expect(glyphWaveBump(d), closeTo(glyphWaveBump(-d), 1e-9));
        expect(glyphWaveSlope(-d), closeTo(-glyphWaveSlope(d), 1e-9));
      }
      final steepest = glyphWaveTurn * glyphWaveSlope(-1 / math.sqrt(2));
      expect(steepest, greaterThan(.15));
      expect(steepest, lessThan(.3));
    });
  });

  group('corridorPose', () {
    test('active line sits centered at full scale with zero yaw or blur', () {
      final pose = corridorPose(0);
      expect(pose.scale, 1);
      expect(pose.dx, 0);
      expect(pose.dy, 0);
      expect(pose.yaw, 0);
      expect(pose.opacity, 1);
      expect(pose.blur, 0);
    });

    test('upcoming lines enter from back-right while past lines retreat up-left', () {
      final next = corridorPose(1);
      final prev = corridorPose(-1);
      expect(next.dx, greaterThan(0));
      expect(next.dy, greaterThan(0));
      expect(next.yaw, lessThan(0));
      expect(next.blur, lessThan(1.0));
      expect(prev.dx, lessThan(0));
      expect(prev.dy, lessThan(0));
      expect(prev.yaw, greaterThan(0));
      expect(prev.opacity, lessThan(next.opacity));

      final far = corridorPose(3);
      expect(far.scale, lessThan(corridorPose(2).scale));
      expect(far.dy - corridorPose(2).dy, lessThan(corridorPose(2).dy - next.dy));
      expect(corridorPose(2).opacity, greaterThan(.3));
      expect(far.opacity, 0.0);
    });
  });

  group('spatialLyricAffineMatrix', () {
    test('stays strictly 2D affine with no perspective entries', () {
      for (final rx in [0.0, .25, .96, -.80]) {
        for (final ry in [0.0, -.32, .42]) {
          final m = spatialLyricAffineMatrix(
            dx: 12,
            dy: -18,
            scale: 1.15,
            rx: rx,
            ry: ry,
          );
          expect(m.entry(3, 0), 0.0);
          expect(m.entry(3, 1), 0.0);
          expect(m.entry(3, 2), 0.0);
          expect(m.entry(3, 3), 1.0);
          expect(m.entry(0, 0), greaterThan(0.0));
          expect(m.entry(1, 1), greaterThan(0.0));
        }
      }
    });
  });
}
