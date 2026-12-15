import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';

import 'fake_gateway.dart';

void main() {
  testWidgets(
      'only desktop drives wallpaper carousel so global-dock stays synced even across pause/resume',
      (tester) async {
    final desktopGateway = FakeGateway();
    final dockGateway = FakeGateway();
    final panelGateway = FakeGateway();
    dockGateway.state['hostMode'] = 'global-dock';
    panelGateway.state['hostMode'] = 'global-panel';

    final seedDesign = jsonEncode({
      'version': 6,
      'preferences': const Appearance(
        wallpaper: 'coastal',
        wallpaperCarousel: true,
        wallpaperCarouselSeconds: 30,
        carouselWallpapers: ['coastal', 'dawn', 'graphite'],
      ).toJson(),
      'ambientLight': <String, dynamic>{},
      'cards': const <dynamic>[],
      'minusOne': <String, dynamic>{},
      'shortcutApps': const <String>[],
      'pageCount': 2,
      'appNames': const <String, String>{},
    });
    desktopGateway.state['savedDesign'] = seedDesign;
    dockGateway.state['savedDesign'] = seedDesign;
    panelGateway.state['savedDesign'] = seedDesign;

    final desktop = LauncherController(desktopGateway);
    final dock = LauncherController(dockGateway);
    final panel = LauncherController(panelGateway);
    await desktop.initialize();
    await dock.initialize();
    await panel.initialize();
    addTearDown(() async {
      await desktopGateway.dispose();
      await dockGateway.dispose();
      await panelGateway.dispose();
    });

    expect(desktop.drivesWallpaperCarousel, isTrue);
    expect(dock.drivesWallpaperCarousel, isFalse);
    expect(panel.drivesWallpaperCarousel, isFalse);

    // 1. After one 30s period on foreground desktop, desktop advances 1 step
    // ('coastal' -> 'dawn'), not 2 or 3 steps from competing dock/panel timers.
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(desktop.appearance.wallpaper, 'dawn');
    expect(dock.appearance.wallpaper, 'coastal');

    // Propagate persisted design from desktop to dock/panel (as LauncherRuntime.publish does).
    final savedAfterTick1 = desktopGateway.saved!;
    dockGateway.stream.add({...dockGateway.state, 'savedDesign': savedAfterTick1});
    panelGateway.stream
        .add({...panelGateway.state, 'savedDesign': savedAfterTick1});
    await tester.pump();
    expect(dock.appearance.wallpaper, 'dawn');
    expect(panel.appearance.wallpaper, 'dawn');

    // 2. Desktop pauses (user opens another app) while global-dock stays resumed.
    // Dock MUST NOT advance wallpaper on its own while desktop is paused.
    desktop.didChangeAppLifecycleState(AppLifecycleState.paused);
    dock.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 90));
    await tester.pump();
    expect(desktop.appearance.wallpaper, 'dawn');
    expect(dock.appearance.wallpaper, 'dawn');

    // 3. Desktop resumes and advances after another 30s period, syncing dock.
    desktop.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(desktop.appearance.wallpaper, 'graphite');
    dockGateway.stream
        .add({...dockGateway.state, 'savedDesign': desktopGateway.saved!});
    await tester.pump();
    expect(dock.appearance.wallpaper, 'graphite');

    desktop.dispose();
    dock.dispose();
    panel.dispose();
  });

  testWidgets('desktop syncs external savedDesign wallpaper updates cleanly',
      (tester) async {
    final desktopGateway = FakeGateway();
    final initialDesign = jsonEncode({
      'version': 6,
      'preferences': const Appearance(
        wallpaper: 'dawn',
        wallpaperCarousel: true,
        carouselWallpapers: ['dawn', 'coastal'],
      ).toJson(),
      'ambientLight': <String, dynamic>{},
      'cards': const <dynamic>[],
      'minusOne': <String, dynamic>{},
      'shortcutApps': const <String>[],
      'pageCount': 2,
      'appNames': const <String, String>{},
    });
    desktopGateway.state['savedDesign'] = initialDesign;

    final desktop = LauncherController(desktopGateway);
    await desktop.initialize();
    addTearDown(() async {
      await desktopGateway.dispose();
    });

    expect(desktop.appearance.wallpaper, 'dawn');

    final externalUpdate = jsonEncode({
      'version': 6,
      'preferences': const Appearance(
        wallpaper: 'coastal',
        wallpaperCarousel: true,
        carouselWallpapers: ['dawn', 'coastal'],
        dockShortcutApps: ['com.android.settings'],
      ).toJson(),
      'ambientLight': <String, dynamic>{},
      'cards': const <dynamic>[],
      'minusOne': <String, dynamic>{},
      'shortcutApps': const <String>[],
      'pageCount': 2,
      'appNames': const <String, String>{},
    });
    desktopGateway.stream
        .add({...desktopGateway.state, 'savedDesign': externalUpdate});
    await tester.pump();

    expect(desktop.appearance.wallpaper, 'coastal');
    expect(desktop.appearance.dockShortcutApps, ['com.android.settings']);

    desktop.dispose();
  });
}
