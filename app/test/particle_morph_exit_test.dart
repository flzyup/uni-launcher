import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/widgets/spatial_lyrics_view.dart';

void main() {
  test('last particle glyph is gone by the end of the line and stays gone', () {
    const last = 1.0;
    final mid = particleMorphDisperseT(0.5, last);
    final atEnd = particleMorphDisperseT(1.0, last);
    final past = particleMorphDisperseT(particleMorphExitU, last);

    expect(mid, 0);
    expect(particleMorphGlyphSolid(atEnd), 0);
    expect(past, 1);
    expect(particleMorphGlyphSolid(past), 0);

    var previous = 0.0;
    for (var u = 0.0; u <= particleMorphExitU; u += 0.05) {
      final now = particleMorphDisperseT(u, last);
      expect(now, greaterThanOrEqualTo(previous));
      previous = now;
    }
  });

  test('a line wider than the stage shrinks to fit inside it', () {
    expect(particleMorphLineFit(400, 1000), 1);
    final fit = particleMorphLineFit(2000, 1000);
    expect(fit, closeTo(0.44, 0.001));
    expect(fit * 2000, lessThanOrEqualTo(1000 * 0.88 + 0.01));
  });

  test('earlier characters leave before the last character', () {
    const u = 0.55;
    expect(
      particleMorphDisperseT(u, 0),
      greaterThan(particleMorphDisperseT(u, 1)),
    );
    expect(particleMorphGlyphSolid(particleMorphDisperseT(u, 1)), 1);
  });
}
