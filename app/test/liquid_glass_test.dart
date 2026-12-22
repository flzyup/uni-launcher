import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/border_beam.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/dynamic_wallpaper.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/liquid_material.dart';
import 'package:uni_launcher/widgets/scene_background.dart';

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
        t.widget<BackdropFilter>(find.byType(BackdropFilter).first).enabled,
        isFalse);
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

    // 降级挂起背景采样，但滤镜对象保持同一个实例，Skia 不会重新分配
    // 背景纹理。实时玻璃默认就是这一档，画质恢复后也不重新打开采样。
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
    BackdropFilter backdrop() =>
        t.widget<BackdropFilter>(find.byType(BackdropFilter).first);
    final lowPowerFilter = backdrop().filter;
    expect(identical(firstFilter, lowPowerFilter), isTrue);
    expect(backdrop().enabled, isFalse);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: const Scaffold(
            body: SizedBox(
                width: 320,
                height: 180,
                child: GlassSurface(child: Text('restored'))))));
    // MaterialApp 换主题有 200ms 过渡，过渡的第一帧仍是旧主题。
    await t.pumpAndSettle();
    expect(identical(backdrop().filter, firstFilter), isTrue);
    expect(backdrop().enabled, isFalse);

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
      for (var i = 0; i < 16; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(scale(), greaterThanOrEqualTo(1.0),
            reason: 'Critically damped release must not undershoot below 1.0');
      }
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
      'quality fallback keeps translucent glass fill but suspends sampling',
      (t) async {
    final style = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true,
        lowPower: true);
    final normal = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: Scaffold(
            body: GlassSurface(
                child: ChoiceButton(
                    selected: false,
                    onPressed: () {},
                    child: const Text('选择'))))));
    // 保留同一层 BackdropFilter 以稳定图层拓扑，降档时不采样背景；
    // 填充与常态同一档通透，不退成实底。
    expect(find.byType(BackdropFilter), findsWidgets);
    expect(
        t.widgetList<BackdropFilter>(find.byType(BackdropFilter))
            .every((filter) => !filter.enabled),
        isTrue);
    expect(style.liquidOpacity(), normal.liquidOpacity());
    expect(style.liquidOpacity(sheet: true), normal.liquidOpacity(sheet: true));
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

  testWidgets(
      'liquid glass cards use cutout outer shadow instead of interior BoxShadow stain',
      (t) async {
    for (final mode in ['light', 'dark']) {
      final style = SurfaceStyle.from(
          Appearance(themeStyle: 'blueGlass', mode: mode, glass: true),
          mode == 'dark');
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(style),
          home: const Scaffold(
              body: GlassSurface(card: true, child: SizedBox(width: 240, height: 120)))));
      final material = find.byType(LiquidMaterial);
      final shadowedDecorBoxes = t
          .widgetList<DecoratedBox>(find.descendant(
              of: material, matching: find.byType(DecoratedBox)))
          .where((b) =>
              b.decoration is BoxDecoration &&
              (b.decoration as BoxDecoration).boxShadow != null);
      expect(shadowedDecorBoxes, isEmpty,
          reason: '$mode card must not bleed BoxShadow through translucent fill');
      final optics = t
          .widgetList<CustomPaint>(
              find.descendant(of: material, matching: find.byType(CustomPaint)))
          .map((w) => w.painter)
          .whereType<LiquidOpticsPainter>()
          .toList();
      expect(optics, hasLength(1));
      for (final stop in style.liquidFill(content: true)) {
        expect(stop.a, lessThan(.08));
      }
    }
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'liquid optics motion drives swipe & dynamic shimmer when enabled and idles cleanly when off or static',
      (t) async {
    DynamicWallpaper.animateInWidgetTests = true;
    addTearDown(() => DynamicWallpaper.animateInWidgetTests = false);
    final pagePos = ValueNotifier<double>(0.0);
    addTearDown(pagePos.dispose);

    Widget buildScene(Appearance a) => MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(a, true)),
        home: Scaffold(
            body: SceneBackground(
                appearance: a,
                pagePosition: pagePos,
                child: const Center(
                    child: GlassSurface(
                        card: true,
                        child: SizedBox(width: 240, height: 120))))));

    // Dynamic wallpaper + motion ON: registers DynamicWallpaper + ambient optics clock.
    final beforeClients = DecorationClock.shared.clientCount;
    await t.pumpWidget(buildScene(const Appearance(
        themeStyle: 'blueGlass',
        mode: 'dark',
        glass: true,
        liquidOpticsMotion: true,
        wallpaper: 'live_starrails')));
    await t.pump(const Duration(milliseconds: 80));
    expect(DecorationClock.shared.clientCount, beforeClients + 2);

    LiquidOpticsPainter painterOf() => t
        .widgetList<CustomPaint>(find.descendant(
            of: find.byType(LiquidMaterial), matching: find.byType(CustomPaint)))
        .map((w) => w.painter)
        .whereType<LiquidOpticsPainter>()
        .single;

    final pDyn = painterOf();
    expect(pDyn.motionEnabled, isTrue);
    expect(pDyn.ambientPhase, isNotNull);
    expect(pDyn.pagePosition, pagePos);

    // Static gradient + motion ON: unregisters ambient clock (0fps idle), keeps swipe.
    await t.pumpWidget(buildScene(const Appearance(
        themeStyle: 'blueGlass',
        mode: 'dark',
        glass: true,
        liquidOpticsMotion: true,
        wallpaper: 'gradient')));
    await t.pumpAndSettle();
    expect(DecorationClock.shared.clientCount, beforeClients);
    final pStatic = painterOf();
    expect(pStatic.ambientPhase, isNull);
    expect(pStatic.pagePosition, pagePos);

    // Dynamic wallpaper + motion OFF: keeps only wallpaper clock, detaches optics clock & swipe.
    await t.pumpWidget(buildScene(const Appearance(
        themeStyle: 'blueGlass',
        mode: 'dark',
        glass: true,
        liquidOpticsMotion: false,
        wallpaper: 'live_starrails')));
    await t.pump(const Duration(milliseconds: 600));
    expect(DecorationClock.shared.clientCount, beforeClients + 1);
    final pOff = painterOf();
    expect(pOff.motionEnabled, isFalse);
    expect(pOff.ambientPhase, isNull);
    expect(pOff.pagePosition, isNull);

    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'liquid glass dock shares the same ambientPhase and DecorationClock tick as cards in floating and full modes',
      (t) async {
    final prev = DynamicWallpaper.animateInWidgetTests;
    DynamicWallpaper.animateInWidgetTests = true;
    addTearDown(() => DynamicWallpaper.animateInWidgetTests = prev);

    final pagePos = ValueNotifier<double>(0.0);
    addTearDown(pagePos.dispose);

    Widget buildScene(Appearance a, {required bool floating}) => MaterialApp(
        home: Scaffold(
            body: Theme(
                data: launcherTheme(SurfaceStyle.from(a, true)),
                child: SceneBackground(
                    appearance: a,
                    pagePosition: pagePos,
                    child: Column(children: [
                      const Expanded(
                          child: Center(
                              child: GlassSurface(
                                  key: ValueKey('test-card'),
                                  card: true,
                                  child: SizedBox(width: 240, height: 120)))),
                      GlassSurface(
                          key: const ValueKey('test-dock'),
                          dock: true,
                          dockFramed: floating,
                          dockBackground: true,
                          radius: floating ? 20 : 0,
                          shadow: floating,
                          child: const SizedBox(width: 800, height: 80)),
                    ])))));

    LiquidOpticsPainter painterInside(Key key) => t
        .widgetList<CustomPaint>(find.descendant(
            of: find.byKey(key), matching: find.byType(CustomPaint)))
        .map((w) => w.painter)
        .whereType<LiquidOpticsPainter>()
        .single;

    final beforeClients = DecorationClock.shared.clientCount;
    const onAppearance = Appearance(
        themeStyle: 'blueGlass',
        mode: 'dark',
        glass: true,
        liquidOpticsMotion: true,
        dockBackground: true,
        wallpaper: 'live_starrails');

    // Floating dock shares the exact same ambientPhase & clock listener (no extra tick).
    await t.pumpWidget(buildScene(onAppearance, floating: true));
    await t.pump(const Duration(milliseconds: 80));
    expect(DecorationClock.shared.clientCount, beforeClients + 2);
    final cardP = painterInside(const ValueKey('test-card'));
    final dockFloatP = painterInside(const ValueKey('test-dock'));
    expect(dockFloatP.fullBleed, isFalse);
    expect(dockFloatP.ambientPhase, isNotNull);
    expect(identical(dockFloatP.ambientPhase, cardP.ambientPhase), isTrue);
    expect(identical(dockFloatP.pagePosition, cardP.pagePosition), isTrue);

    // Full-bleed dock also shares the exact same ambientPhase & clock listener.
    await t.pumpWidget(buildScene(onAppearance, floating: false));
    await t.pump(const Duration(milliseconds: 80));
    expect(DecorationClock.shared.clientCount, beforeClients + 2);
    final dockFullP = painterInside(const ValueKey('test-dock'));
    expect(dockFullP.fullBleed, isTrue);
    expect(dockFullP.ambientPhase, isNotNull);
    expect(identical(dockFullP.ambientPhase, cardP.ambientPhase), isTrue);
    expect(identical(dockFullP.pagePosition, cardP.pagePosition), isTrue);

    // With dynamic highlight OFF, dock detaches optics phase just like cards.
    await t.pumpWidget(buildScene(
        onAppearance.copyWith(liquidOpticsMotion: false),
        floating: false));
    await t.pump(const Duration(milliseconds: 80));
    expect(DecorationClock.shared.clientCount, beforeClients + 1);
    expect(painterInside(const ValueKey('test-dock')).ambientPhase, isNull);
    expect(painterInside(const ValueKey('test-dock')).pagePosition, isNull);

    // Separate-engine GlobalDock mode (animateDynamicWallpaper: false, animateOptics: true)
    // animates optics via DecorationClock without spinning up a DynamicWallpaper clock.
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Theme(
                data: launcherTheme(SurfaceStyle.from(onAppearance, true)),
                child: const SceneBackground(
                    appearance: onAppearance,
                    animateDynamicWallpaper: false,
                    animateOptics: true,
                    paintBackground: false,
                    child: GlassSurface(
                        key: ValueKey('global-test-dock'),
                        dock: true,
                        dockFramed: true,
                        dockBackground: true,
                        radius: 20,
                        child: SizedBox(width: 1200, height: 86)))))));
    await t.pump(const Duration(milliseconds: 80));
    expect(DecorationClock.shared.clientCount, beforeClients + 1);
    final globalDockP = painterInside(const ValueKey('global-test-dock'));
    expect(globalDockP.ambientPhase, isNotNull);

    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
