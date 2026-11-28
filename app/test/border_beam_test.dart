import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/border_beam.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/page_transition.dart';

void main() {
  Widget fixture(
          {bool enabled = true,
          bool reduced = false,
          bool moving = false,
          bool animate = true,
          bool lowPower = false,
          int count = 6}) =>
      MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: DesktopMotionScope(
                  moving: moving,
                  child: TickerMode(
                      enabled: enabled,
                      child: Column(
                          children: List.generate(
                              count,
                              (i) => SizedBox(
                                  width: 200,
                                  height: 60,
                                  child: BorderBeam(
                                      radius: 25,
                                      color: Colors.cyan,
                                      lowPower: lowPower,
                                      animate: animate))))))));

  List<double> phases(WidgetTester t) => t
          .widgetList<CustomPaint>(find.descendant(
              of: find.byType(BorderBeam), matching: find.byType(CustomPaint)))
          .map((w) {
        final dynamic painter = w.painter;
        return (painter.phase as ValueNotifier<double>).value;
      }).toList();

  testWidgets('all visible cards share one ticker and stop when hidden',
      (t) async {
    await t.pumpWidget(fixture());
    await t.pump();
    await t.pump(const Duration(milliseconds: 68));
    expect(phases(t).where((p) => p >= 0), hasLength(6));
    expect(phases(t).toSet(), hasLength(1));
    List<double> offsets() => t
            .widgetList<CustomPaint>(find.descendant(
                of: find.byType(BorderBeam),
                matching: find.byType(CustomPaint)))
            .map((w) {
          final dynamic painter = w.painter;
          return painter.offset as double;
        }).toList();
    final initialOffsets = offsets();
    expect(initialOffsets.toSet(), hasLength(6));
    expect(initialOffsets.every((p) => p >= 0 && p < 1), isTrue);
    expect(t.binding.transientCallbackCount, 1);
    final previous = phases(t).first;
    await t.pump(const Duration(milliseconds: 68));
    expect(phases(t).every((p) => p != previous), isTrue);
    expect(offsets(), initialOffsets);
    await t.pumpWidget(fixture(lowPower: true));
    expect(offsets(), initialOffsets);
    await t.pumpWidget(fixture(enabled: false));
    await t.pump(const Duration(seconds: 1));
    expect(phases(t).every((p) => p == -1), isTrue);
    expect(offsets(), initialOffsets);
    expect(t.binding.transientCallbackCount, 0);
    await t.pumpWidget(fixture(moving: true));
    await t.pump(const Duration(seconds: 1));
    expect(phases(t).every((p) => p == -1), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion and background stop the clock', (t) async {
    for (final reduced in [true, false]) {
      await t.pumpWidget(fixture(reduced: reduced, animate: reduced));
      expect(phases(t).every((p) => p == -2), isTrue);
      await t.pumpAndSettle();
    }
    await t.pumpWidget(fixture());
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(phases(t).every((p) => p == -1), isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 68));
    expect(phases(t).where((p) => p >= 0), hasLength(6));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('quality downgrade keeps all beams moving at half cadence',
      (t) async {
    await t.pumpWidget(fixture());
    await t.pump();
    await t.pump(const Duration(milliseconds: 68));
    await t.pumpWidget(fixture(lowPower: true));
    final before = phases(t).first;
    await t.pump(const Duration(milliseconds: 34));
    expect(phases(t).every((p) => p == before), isTrue);
    await t.pump(const Duration(milliseconds: 34));
    expect(phases(t).every((p) => p >= 0 && p != before), isTrue);
    expect(t.binding.transientCallbackCount, 1);
    final economical = phases(t).first;
    await t.pumpWidget(fixture());
    await t.pump(const Duration(milliseconds: 34));
    expect(phases(t).every((p) => p != economical), isTrue);
    await t.pumpWidget(const SizedBox());
    expect(t.binding.transientCallbackCount, 0);
  });

  test('opt-in preference round trips and participates in theme equality', () {
    expect(Appearance.fromJson({}).borderBeam, isFalse);
    const a = Appearance(themeStyle: 'nocturne', mode: 'dark');
    final enabled = a.copyWith(borderBeam: true);
    expect(Appearance.fromJson(enabled.toJson()).borderBeam, isTrue);
    expect(SurfaceStyle.from(a, true), isNot(SurfaceStyle.from(enabled, true)));
  });

  testWidgets('beam paints do not rebuild or repaint card contents', (t) async {
    var builds = 0;
    var paints = 0;
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(
            const Appearance(
                themeStyle: 'nocturne', mode: 'dark', borderBeam: true),
            true)),
        home: Center(
            child: SizedBox(
                width: 300,
                height: 100,
                child: GlassSurface(
                    card: true,
                    child: Builder(builder: (_) {
                      builds++;
                      return CustomPaint(painter: _CountPaint(() => paints++));
                    }))))));
    final originalBuilds = builds;
    final originalPaints = paints;
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 34));
    }
    expect(phases(t).single, greaterThan(0));
    expect(builds, originalBuilds);
    expect(paints, originalPaints);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('only dark nocturne desktop cards receive beams', (t) async {
    for (final theme in Appearance.themeStyles) {
      for (final dark in [false, true]) {
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(SurfaceStyle.from(
                Appearance(
                    themeStyle: theme,
                    mode: dark ? 'dark' : 'light',
                    borderBeam: true),
                dark,
                lowPower: true)),
            home: const GlassSurface(
                card: true, child: SizedBox(width: 200, height: 60))));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byType(BorderBeam),
            theme == 'nocturne' && dark ? findsOneWidget : findsNothing);
      }
    }
    await t.pumpWidget(const SizedBox());
  });
}

class _CountPaint extends CustomPainter {
  final VoidCallback onPaint;
  _CountPaint(this.onPaint);
  @override
  void paint(Canvas canvas, Size size) => onPaint();
  @override
  bool shouldRepaint(covariant _CountPaint old) => false;
}
