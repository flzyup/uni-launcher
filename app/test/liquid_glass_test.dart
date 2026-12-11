import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/liquid_material.dart';

void main() {
  testWidgets('Android glass keeps one stable backdrop sampling topology',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final style = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: const Scaffold(
            body: SizedBox(
                width: 320,
                height: 180,
                child: GlassSurface(child: SizedBox.expand())))));
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(
        find.byWidgetPredicate((w) =>
            w is BackdropFilter &&
            w.key.toString().contains('liquid-edge-lens')),
        findsNothing);

    // Rebuilding the card must reuse the composed backdrop filter. Recreating
    // it on every media tick used to force Skia to reallocate the backdrop
    // texture, which showed up as random one-frame speckles on software GLES.
    final firstFilter =
        t.widget<BackdropFilter>(find.byType(BackdropFilter).first).filter;
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: const Scaffold(
            body: SizedBox(
                width: 320,
                height: 180,
                child: GlassSurface(child: Text('rebuilt'))))));
    final secondFilter =
        t.widget<BackdropFilter>(find.byType(BackdropFilter).first).filter;
    expect(identical(firstFilter, secondFilter), isTrue);

    // A late fragment-program completion must not replace the visible Android
    // filter graph. This was the one-frame corruption seen on the 820A.
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(BackdropFilter), findsOneWidget);

    // Toggling AdaptiveQuality lowPower on Android must keep the exact same
    // composed ImageFilter instance so Skia never reallocates backdrop textures.
    final lowPowerStyle = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true,
        lowPower: true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(lowPowerStyle),
        home: const Scaffold(
            body: SizedBox(
                width: 320,
                height: 180,
                child: GlassSurface(child: Text('low-power'))))));
    await t.pumpAndSettle();
    final lowPowerFilter =
        t.widget<BackdropFilter>(find.byType(BackdropFilter).first).filter;
    expect(identical(firstFilter, lowPowerFilter), isTrue);
    expect(t.widget<BackdropFilter>(find.byType(BackdropFilter).first).enabled,
        isFalse);

    expect(t.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final dark in [true, false]) {
    testWidgets(
        'live glass samples once, expands and lights at the touch in $dark',
        (t) async {
      var taps = 0;
      final style = SurfaceStyle.from(
          Appearance(
              themeStyle: 'blueGlass',
              mode: dark ? 'dark' : 'light',
              radius: 24,
              glass: true),
          dark);
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(style),
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 360,
                      child: GlassSurface(
                          card: true,
                          child: ChoiceButton(
                              selected: true,
                              onPressed: () => taps++,
                              child: const Text('选择'))))))));
      expect(style.liveBlur, isTrue);
      // Nested buttons share the parent's material rather than sampling its text.
      expect(find.byType(BackdropFilter), findsOneWidget);
      final transform = find.byKey(const ValueKey('liquid-lens-transform'));
      double scale() => t.widget<Transform>(transform).transform.storage[0];
      final gesture = await t.startGesture(t.getCenter(find.text('选择')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 130));
      expect(scale(), greaterThan(1.025));
      final optics = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<LiquidOpticsPainter>();
      expect(optics.any((p) => p.amount > .9), isTrue);
      await gesture.up();
      await t.pumpAndSettle();
      expect(taps, 1);
      expect(scale(), closeTo(1, .001));
      expect(t.hasRunningAnimations, isFalse);
    });
  }
  testWidgets(
      'reduced motion preserves touch light without movement and cancel settles',
      (t) async {
    final style = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true, radius: 28),
        true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
                body: Center(
                    child: ChoiceButton(
                        selected: false,
                        onPressed: () {},
                        child: const Text('按住')))))));
    final gesture = await t.startGesture(t.getCenter(find.text('按住')));
    await t.pump();
    expect(
        t
            .widget<Transform>(
                find.byKey(const ValueKey('liquid-lens-transform')))
            .transform
            .storage[0],
        1);
    await gesture.cancel();
    await t.pumpAndSettle();
    expect(t.hasRunningAnimations, isFalse);
  });
  testWidgets(
      'quality fallback keeps glass fill but suspends backdrop sampling',
      (t) async {
    final style = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true,
        lowPower: true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: Scaffold(
            body: GlassSurface(
                child: ChoiceButton(
                    selected: false,
                    onPressed: () {},
                    child: const Text('选择'))))));
    // 保留同一层 BackdropFilter 以稳定图层拓扑，但降档时不得采样背景。
    expect(find.byType(BackdropFilter), findsWidgets);
    expect(
        t.widgetList<BackdropFilter>(find.byType(BackdropFilter))
            .every((filter) => !filter.enabled),
        isTrue);
    // 光学边缘（着色器 / 放大镜环）仍然不做，那两趟才是贵的。
    expect(
        find.byWidgetPredicate((w) =>
            w is BackdropFilter &&
            w.key.toString().contains('liquid-edge-lens')),
        findsNothing);
    final gesture = await t.startGesture(t.getCenter(find.text('选择')));
    await t.pumpWidget(const SizedBox());
    await gesture.cancel();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
