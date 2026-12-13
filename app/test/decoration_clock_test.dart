import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/border_beam.dart';
import 'package:uni_launcher/widgets/dock_music_progress_background.dart';

/// 820A 实测：底栏按 60 Hz 出透镜、实际只落 37 FPS；频谱 20 Hz、逐字歌词 30 Hz、
/// 光边 30 Hz 各自凑帧。这里钉住共享节拍的契约：一个 ticker、三档步长、
/// 透镜 30 Hz、lowPower 退到 10 Hz。
void main() {
  testWidgets('full 30 Hz, degraded 20 Hz and eco 15 Hz share one ticker',
      (t) async {
    var full = 0, degraded = 0, eco = 0;
    void onFull(Duration played, Duration dt) => full++;
    void onDegraded(Duration played, Duration dt) => degraded++;
    void onEco(Duration played, Duration dt) => eco++;
    DecorationClock.shared.add(onFull);
    DecorationClock.shared.add(onDegraded, rate: DecorationRate.degraded);
    DecorationClock.shared.add(onEco, rate: DecorationRate.eco);
    expect(DecorationClock.shared.running, isTrue);
    expect(DecorationClock.shared.clientCount, 3);
    expect(t.binding.transientCallbackCount, 1);
    await t.pump();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(full, 6);
    expect(degraded, 6);
    expect(eco, 3);
    DecorationClock.shared.remove(onFull);
    DecorationClock.shared.remove(onDegraded);
    expect(DecorationClock.shared.running, isTrue);
    DecorationClock.shared.remove(onEco);
    expect(DecorationClock.shared.running, isFalse);
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('a listener may unregister itself inside its own beat',
      (t) async {
    late void Function(Duration played, Duration dt) once;
    var calls = 0;
    once = (played, dt) {
      calls++;
      DecorationClock.shared.remove(once);
    };
    DecorationClock.shared.add(once);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(calls, 1);
    expect(DecorationClock.shared.running, isFalse);
  });

  testWidgets('liquid dock lens advances once per 33 ms beat, not per vsync',
      (t) async {
    double lensTime() =>
        (t
                .widget<CustomPaint>(
                    find.byKey(const ValueKey('dock-music-progress')))
                .painter as dynamic)
            .drive
            .time as double;
    Future<void> show({bool playing = true, bool lowPower = false}) =>
        t.pumpWidget(MaterialApp(
            theme: launcherTheme(SurfaceStyle.from(
                const Appearance(themeStyle: 'blueGlass', mode: 'dark'),
                true,
                lowPower: lowPower)),
            home: Center(
                child: SizedBox(
                    width: 400,
                    height: 72,
                    child: DockMusicProgressBackground(
                        enabled: true,
                        media: {
                          'playing': playing,
                          'positionMs': 60000,
                          'durationMs': 200000
                        },
                        child: const SizedBox.expand())))));

    await show();
    await t.pump();
    expect(t.binding.transientCallbackCount, 1);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    // 64 ms of vsyncs hold exactly one 30 Hz beat (at 48 ms).
    expect(lensTime(), closeTo(.048, .001));
    await t.pump(const Duration(milliseconds: 16));
    expect(lensTime(), closeTo(.048, .001), reason: '80 ms is still mid-beat');
    await t.pump(const Duration(milliseconds: 16));
    expect(lensTime(), closeTo(.096, .001));

    await show(playing: false);
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    expect(DecorationClock.shared.clientCount, 0);

    await show(lowPower: true);
    await t.pump();
    final settled = lensTime();
    for (var i = 0; i < 2; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(lensTime(), settled, reason: 'lowPower waits for its 100 ms step');
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(lensTime(), greaterThan(settled));
    await t.pumpWidget(const SizedBox());
    expect(t.binding.transientCallbackCount, 0);
  });
}
