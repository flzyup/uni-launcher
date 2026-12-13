import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/theme/wallpaper_brightness.dart';
import 'package:uni_launcher/widgets/border_beam.dart';
import 'package:uni_launcher/widgets/dynamic_wallpaper.dart';
import 'package:uni_launcher/widgets/scene_background.dart';
import 'package:uni_launcher/widgets/wallpaper_library_sheet.dart';

import 'fake_gateway.dart';

void main() {
  const dynamicIds = [
    'live_solaris',
    'live_horizon',
    'live_prism_tide',
    'live_aurora',
    'live_alpine',
    'live_prism',
    'live_starrails',
    'live_velvet',
  ];

  test('8 dynamic wallpaper presets expose metadata, json roundtrip, and brightness', () {
    final presets = wallpaperPresets.where((p) => p.dynamic).toList();
    expect(presets.map((p) => p.id), dynamicIds);

    for (final preset in presets) {
      expect(preset.asset, isNull);
      expect(preset.dark, isNotNull);
      expect(DynamicWallpaper.isDynamicId(preset.id), isTrue);
      expect(dynamicWallpaperBrightness(preset.id), isNotNull);

      final a = Appearance(
        wallpaper: preset.id,
        nightWallpaper: preset.id,
        dualWallpaper: true,
        carouselWallpapers: [preset.id, 'graphite'],
      );
      final restored = Appearance.fromJson(a.toJson());
      expect(restored.wallpaper, preset.id);
      expect(restored.nightWallpaper, preset.id);
      expect(restored.carouselWallpapers, [preset.id, 'graphite']);
      expect(restored.backgroundIsDark(false), preset.dark);
    }
  });

  testWidgets('all 8 dynamic wallpapers paint cleanly and respect clock lifecycle',
      (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    DynamicWallpaper.animateInWidgetTests = true;
    addTearDown(() => DynamicWallpaper.animateInWidgetTests = false);
    final initialClients = DecorationClock.shared.clientCount;

    for (final id in dynamicIds) {
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(Appearance(wallpaper: id), true)),
        home: Scaffold(
          body: SceneBackground(
            appearance: Appearance(wallpaper: id, wallpaperCarousel: false),
            child: const SizedBox.expand(),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 80));
      expect(find.byKey(ValueKey('dynamic-wallpaper-paint-$id')), findsOneWidget);
      expect(DecorationClock.shared.clientCount, initialClients + 1);
      expect(t.takeException(), isNull);
    }

    // Static thumbnail mode (animateDynamicWallpaper: false) registers zero clocks.
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(
          SurfaceStyle.from(const Appearance(wallpaper: 'live_aurora'), true)),
      home: const Scaffold(
        body: SceneBackground(
          appearance:
              Appearance(wallpaper: 'live_aurora', wallpaperCarousel: false),
          animateDynamicWallpaper: false,
          child: SizedBox.expand(),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));
    expect(DecorationClock.shared.clientCount, initialClients);

    // Reduced motion freezes animation and unregisters from clock.
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: MaterialApp(
        theme: launcherTheme(
            SurfaceStyle.from(const Appearance(wallpaper: 'live_prism'), false)),
        home: const Scaffold(
          body: SceneBackground(
            appearance:
                Appearance(wallpaper: 'live_prism', wallpaperCarousel: false),
            child: SizedBox.expand(),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));
    expect(DecorationClock.shared.clientCount, initialClients);

    // TickerMode(enabled: false) (used to freeze outgoing carousel frames) stops ticking.
    await t.pumpWidget(TickerMode(
      enabled: false,
      child: MaterialApp(
        theme: launcherTheme(
            SurfaceStyle.from(const Appearance(wallpaper: 'live_velvet'), true)),
        home: const Scaffold(
          body: SceneBackground(
            appearance:
                Appearance(wallpaper: 'live_velvet', wallpaperCarousel: false),
            child: SizedBox.expand(),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));
    expect(DecorationClock.shared.clientCount, initialClients);

    // Clean unmount
    await t.pumpWidget(const SizedBox.shrink());
    expect(DecorationClock.shared.clientCount, initialClients);
  });

  testWidgets(
      'wallpaper library filters dynamic tab, shows dynamic icon badges, and allows mixed & default carousel',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final gateway = FakeGateway();
    final controller = LauncherController(gateway);
    await controller.initialize();
    addTearDown(() {
      controller.setAppearance(
          controller.appearance.copyWith(wallpaperCarousel: false),
          save: false);
      controller.dispose();
    });

    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(controller.appearance, true)),
      home: Scaffold(
        body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        }),
      ),
    ));

    showWallpaperLibrary(ctx, controller);
    await t.pumpAndSettle();

    // Dynamic presets lead the library, static photos follow, and theme gradient
    // sits directly ahead of local picture entries.
    final orderKeys = [
      for (final id in dynamicIds) 'library-wallpaper-$id',
      'library-wallpaper-graphite',
      'library-wallpaper-gradient',
      'library-wallpaper-custom',
    ];
    final tops = [
      for (final key in orderKeys)
        t.getTopLeft(find.byKey(ValueKey(key))),
    ];
    for (var i = 0; i < tops.length - 1; i++) {
      final a = tops[i], b = tops[i + 1];
      final before =
          a.dy < b.dy - 1 || ((a.dy - b.dy).abs() < 1 && a.dx < b.dx);
      expect(before, isTrue, reason: '${orderKeys[i]} before ${orderKeys[i + 1]}');
    }

    // Filter to dynamic tab -> exactly the 6 dynamic presets visible, each with badge
    await t.tap(find.byKey(const ValueKey('wallpaper-tab-dynamic')));
    await t.pumpAndSettle();
    for (final id in dynamicIds) {
      expect(find.byKey(ValueKey('library-wallpaper-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('wallpaper-dynamic-badge-$id')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('library-wallpaper-graphite')), findsNothing);

    // Static tab has no dynamic badges
    await t.tap(find.byKey(const ValueKey('wallpaper-tab-system')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-wallpaper-graphite')), findsOneWidget);
    expect(find.byKey(const ValueKey('wallpaper-dynamic-badge-graphite')),
        findsNothing);
    expect(find.byKey(const ValueKey('library-wallpaper-live_aurora')),
        findsNothing);

    // Back to dynamic tab & add dynamic wallpapers to carousel alongside static ones
    await t.tap(find.byKey(const ValueKey('wallpaper-tab-dynamic')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wallpaper-carousel-clear')));
    await t.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers, isEmpty);

    await t.tap(find.byKey(const ValueKey('library-wallpaper-live_aurora')));
    await t.tap(find.byKey(const ValueKey('library-wallpaper-live_horizon')));
    await t.pumpAndSettle();
    expect(controller.appearance.carouselWallpapers,
        ['live_aurora', 'live_horizon']);
    expect(find.byKey(const ValueKey('carousel-order-live_aurora')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('carousel-order-live_horizon')),
        findsOneWidget);

    // Advance carousel cycles through dynamic entries
    controller.advanceWallpaperCarousel();
    expect(controller.appearance.wallpaper, 'live_aurora');
    controller.advanceWallpaperCarousel();
    expect(controller.appearance.wallpaper, 'live_horizon');

    // Empty custom pool default rotation includes dynamic wallpapers too
    controller.clearCarouselWallpapers();
    final visited = <String>{};
    for (var i = 0; i < wallpaperPresets.length + 2; i++) {
      controller.advanceWallpaperCarousel();
      visited.add(controller.appearance.wallpaper);
    }
    for (final id in dynamicIds) {
      expect(visited, contains(id));
    }

    // Turning carousel off and tapping a dynamic wallpaper applies it directly
    await t.tap(find.byKey(const ValueKey('wallpaper-carousel-switch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('library-wallpaper-live_alpine')));
    await t.pumpAndSettle();
    expect(controller.appearance.wallpaper, 'live_alpine');

    expect(t.takeException(), isNull);
  });

  test('live_starrails meteors spawn at random times and sky positions', () {
    final time = ValueNotifier<double>(DynamicWallpaper.staticHeroTime);
    addTearDown(time.dispose);
    final painter = DynamicWallpaperPainter(
      presetId: 'live_starrails',
      time: time,
    );

    final seen =
        <({double startT, double startX, double startY, double dx, double dy})>[];
    for (var i = 0; i < 600; i++) {
      time.value = DynamicWallpaper.staticHeroTime + i * 0.1;
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(1280, 720));
      recorder.endRecording().dispose();
      final current = painter.debugMeteorState;
      if (seen.isEmpty || seen.last.startT != current.startT) {
        seen.add(current);
      }
    }

    expect(seen.length, greaterThanOrEqualTo(5));
    expect(seen.map((m) => m.startX).toSet().length, greaterThan(1));
    expect(seen.map((m) => m.startY).toSet().length, greaterThan(1));

    final intervals = <double>[
      for (var i = 1; i < seen.length; i++) seen[i].startT - seen[i - 1].startT,
    ];
    expect(
      intervals.map((d) => d.toStringAsFixed(3)).toSet().length,
      greaterThan(1),
    );

    for (final m in seen) {
      expect(m.startX, inInclusiveRange(0.10, 0.90));
      expect(m.startY, inInclusiveRange(0.05, 0.50));
      expect(m.startY + m.dy, lessThan(0.85));
    }
  });
}
