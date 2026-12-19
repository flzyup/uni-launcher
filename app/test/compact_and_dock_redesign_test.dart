import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/minus_one_layout.dart';
import 'package:uni_launcher/screens/global_dock_app.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/compact_cards.dart';
import 'package:uni_launcher/widgets/media_progress.dart';
import 'package:uni_launcher/widgets/scene_background.dart';

import 'fake_gateway.dart';

void main() {
  testWidgets(
      'compact clockWeather aligns right and compact music centers controls with left-aligned text plus favorite/play-mode',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['demo'] = false;
    gateway.state['mediaDemo'] = false;
    gateway.state['weather'] = {
      'available': true,
      'city': '永定区',
      'condition': '多云',
      'temperature': 12,
      'night': true,
    };
    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'title': 'Short',
      'artist': 'Artist',
      'canToggle': true,
      'canPrevious': true,
      'canNext': true,
      'favorited': false,
      'playMode': 'REPEAT_ALL',
      'actionCaps': {'favorite': true, 'playMode': true},
      'durationMs': 180000,
      'positionMs': 60000,
      'positionKnown': true,
    };
    final controller = LauncherController(gateway);
    await controller.initialize();
    addTearDown(() async {
      await gateway.dispose();
    });

    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(controller.appearance, true)),
      home: Scaffold(
        body: SizedBox(
          width: 920,
          height: 158,
          child: Row(
            children: [
              Expanded(
                child: CompactWidgetCard(
                  item: const CompactWidgetItem(
                      id: 'cw', type: 'clockWeather', span: 3, slot: 0),
                  controller: controller,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: CompactWidgetCard(
                  item: const CompactWidgetItem(
                      id: 'mu', type: 'music', span: 3, slot: 1),
                  controller: controller,
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));

    // Weather text sits cleanly in the right half.
    final cwRect = t.getRect(find.byType(CompactWidgetCard).first);
    final weatherDescRect = t.getRect(find.text('永定区 · 多云'));
    expect(weatherDescRect.right, greaterThan(cwRect.center.dx + 120));

    // Compact music omits MediaProgress.
    expect(
      find.descendant(
          of: find.byKey(const ValueKey('compact-music-open')),
          matching: find.byType(MediaProgress)),
      findsNothing,
    );

    // Title stays left-aligned while transport controls center in right content column.
    final titleRect =
        t.getRect(find.byKey(const ValueKey('compact-music-title')));
    final ctrlsRect =
        t.getRect(find.byKey(const ValueKey('compact-music-controls')));
    final transportRect =
        t.getRect(find.byKey(const ValueKey('compact-music-transport')));
    expect(titleRect.left, closeTo(ctrlsRect.left, 1.0));
    expect(transportRect.center.dx, closeTo(ctrlsRect.center.dx, 1.5));

    // Favorite left of prev, play-mode right of next, both separated from transport.
    final favFinder = find.byKey(const ValueKey('compact-music-favorite'));
    final prevFinder = find.byKey(const ValueKey('compact-music-prev'));
    final playFinder = find.byKey(const ValueKey('compact-music-toggle'));
    final nextFinder = find.byKey(const ValueKey('compact-music-next'));
    final modeFinder = find.byKey(const ValueKey('compact-music-play-mode'));
    expect(favFinder, findsOneWidget);
    expect(modeFinder, findsOneWidget);
    expect(t.getRect(prevFinder).left - t.getRect(favFinder).right,
        greaterThanOrEqualTo(Design.px(14)));
    expect(t.getRect(modeFinder).left - t.getRect(nextFinder).right,
        greaterThanOrEqualTo(Design.px(14)));
    expect(t.getSize(favFinder).width, closeTo(Design.px(42), 1));
    expect(t.getSize(modeFinder).width, closeTo(Design.px(42), 1));
    expect(t.getSize(prevFinder).width, closeTo(Design.px(42), 1));
    expect(t.getSize(playFinder).width, closeTo(Design.px(50), 1));
    expect(t.getSize(nextFinder).width, closeTo(Design.px(42), 1));

    await t.tap(favFinder);
    await t.pump();
    expect(
        gateway.commands.any((c) => c['action'] == 'favorite-toggle'), isTrue);

    await t.tap(modeFinder);
    await t.pump();
    expect(gateway.commands.any((c) => c['action'] == 'play-mode-toggle'),
        isTrue);

    await t.tap(prevFinder);
    await t.pump();
    expect(gateway.commands.any((c) => c['action'] == 'previous'), isTrue);

    await t.tap(playFinder);
    await t.pump();
    expect(gateway.commands.any((c) => c['action'] == 'toggle-play'), isTrue);

    await t.tap(nextFinder);
    await t.pump();
    expect(gateway.commands.any((c) => c['action'] == 'next'), isTrue);

    // Unsupported caps hide both side buttons while keeping transport centered.
    gateway.stream.add({
      ...gateway.state,
      'media': {
        ...(gateway.state['media'] as Map<String, dynamic>),
        'actionCaps': {'favorite': false, 'playMode': false},
      },
    });
    await t.pump(const Duration(milliseconds: 50));
    expect(favFinder, findsNothing);
    expect(modeFinder, findsNothing);
    final updatedTransport =
        t.getRect(find.byKey(const ValueKey('compact-music-transport')));
    final updatedCtrls =
        t.getRect(find.byKey(const ValueKey('compact-music-controls')));
    expect(updatedTransport.center.dx, closeTo(updatedCtrls.center.dx, 1.5));
    expect(t.takeException(), isNull);

    controller.dispose();
  });

  testWidgets(
      'bottom dock removes favorite button and skips duplicate wallpaper paint when desktop covers dock',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['hostMode'] = 'global-dock';
    gateway.state['demo'] = false;
    gateway.state['mediaDemo'] = false;
    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'title': '星际航行',
      'artist': 'CircleAI',
      'canToggle': true,
      'canPrevious': true,
      'canNext': true,
      'favorited': true,
      'actionCaps': {'favorite': true, 'playMode': true},
    };
    gateway.state['globalDock'] = {
      'enabled': true,
      'running': true,
      'visible': true,
      'displayWidth': 1920,
      'displayHeight': 1080,
      'y': 984,
      'height': 96,
      'hostCoversDock': true,
    };
    final controller = LauncherController(gateway);
    await controller.initialize();
    addTearDown(() async {
      await gateway.dispose();
    });

    await t.pumpWidget(GlobalDockApp(controller: controller));
    await t.pump(const Duration(milliseconds: 50));

    // Bottom dock no longer renders dock-music-favorite.
    expect(find.byKey(const ValueKey('dock-music-favorite')), findsNothing);
    expect(find.byKey(const ValueKey('previous')), findsOneWidget);

    // Desktop visible underneath -> GlobalDockApp avoids painting duplicate background.
    expect(t.widget<SceneBackground>(find.byType(SceneBackground)).paintBackground,
        isFalse);
    expect(t.widget<SceneBackground>(find.byType(SceneBackground)).retainBackground,
        isTrue);

    // External app in front (hostCoversDock=false) -> GlobalDockApp paints sliced wallpaper.
    gateway.stream.add({
      ...gateway.state,
      'globalDock': {
        ...(gateway.state['globalDock'] as Map<String, dynamic>),
        'hostCoversDock': false,
      },
    });
    await t.pump(const Duration(milliseconds: 50));
    expect(t.widget<SceneBackground>(find.byType(SceneBackground)).paintBackground,
        isTrue);
    expect(t.takeException(), isNull);

    controller.dispose();
  });

  testWidgets(
      'compact vehicle card displays electric and fuel range km with percentage fallback',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.state['demo'] = false;
    gateway.state['vehicle'] = {
      'connected': true,
      'fields': {
        'range': {
          'valid': true,
          'value': 418,
          'unit': 'km',
          'unitVerified': true,
          'updatedAtMs': now,
        },
        'electricRange': {
          'valid': true,
          'value': 68,
          'unit': 'km',
          'unitVerified': true,
          'updatedAtMs': now,
        },
        'batteryPercent': {
          'valid': true,
          'value': 76,
          'unit': '%',
          'unitVerified': true,
          'updatedAtMs': now,
        },
        'fuelPercent': {
          'valid': true,
          'value': 56,
          'unit': '%',
          'unitVerified': true,
          'updatedAtMs': now,
        },
        'odometer': {
          'valid': true,
          'value': 48620,
          'unit': 'km',
          'unitVerified': true,
          'updatedAtMs': now,
        },
      },
    };
    final controller = LauncherController(gateway);
    await controller.initialize();
    addTearDown(() async {
      await gateway.dispose();
    });

    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(controller.appearance, true)),
      home: Scaffold(
        body: SizedBox(
          width: 448,
          height: 158,
          child: CompactWidgetCard(
            item: const CompactWidgetItem(
                id: 'veh', type: 'vehicle', span: 3, slot: 3),
            controller: controller,
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));

    expect(find.text('418'), findsOneWidget);
    expect(find.text('总里程 48620 km'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('compact-vehicle-ev')),
        matching: find.text('68 km'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('compact-vehicle-fuel')),
        matching: find.text('350 km'),
      ),
      findsOneWidget,
    );

    // When electricRange is unavailable, EV readout falls back to batteryPercent%.
    final fields = Map<String, dynamic>.from(
        (gateway.state['vehicle'] as Map)['fields'] as Map);
    fields['electricRange'] = {'valid': false};
    gateway.stream.add({
      ...gateway.state,
      'vehicle': {'connected': true, 'fields': fields},
    });
    await t.pump(const Duration(milliseconds: 50));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('compact-vehicle-ev')),
        matching: find.text('76%'),
      ),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);

    controller.dispose();
  });

  test(
      'editing minus-one compact widgets persists immediately and rolls back persisted design on cancelEdit',
      () async {
    final gateway = FakeGateway();
    final c = LauncherController(gateway);
    await c.initialize();
    addTearDown(() async {
      c.dispose();
      await gateway.dispose();
    });

    final initialId = c.minusOne.items.first.id;
    c.beginEdit();
    c.removeCompactWidget(initialId);
    expect(c.addCompactWidget('vehicle', targetSlot: 0), isTrue);
    await Future<void>.delayed(Duration.zero);

    expect(gateway.saved, isNotNull);
    final savedEdit =
        jsonDecode(gateway.saved!)['minusOne'] as Map<String, dynamic>;
    final editTypes = [
      for (final item in (savedEdit['items'] as List)) (item as Map)['type']
    ];
    expect(editTypes, contains('vehicle'));

    c.cancelEdit();
    await Future<void>.delayed(Duration.zero);
    final savedRolledBack =
        jsonDecode(gateway.saved!)['minusOne'] as Map<String, dynamic>;
    final rollbackIds = [
      for (final item in (savedRolledBack['items'] as List)) (item as Map)['id']
    ];
    expect(rollbackIds, contains(initialId));
  });

  testWidgets('overlaySurface dockOnly trims image budgets and hostRecents keeps tasks',
      (t) async {
    const pixel =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2nkAAAAASUVORK5CYII=';
    final gateway = FakeGateway()
      ..state.addAll({
        'globalDock': {
          'running': true,
          'visible': true,
          'enabled': true,
          'panel': '',
          'hostRecents': true,
        },
        'recentTasks': [
          {'taskId': 1, 'package': 'demo.app', 'label': 'Demo', 'snapshot': pixel}
        ],
      });
    final desktop = LauncherController(gateway);
    await desktop.initialize();
    addTearDown(() async {
      desktop.dispose();
      await gateway.dispose();
    });

    // hostRecents == true preserves recentTasks on desktop even while dock panel == ''
    expect(desktop.imageCacheStats['recentCount'], 1);
    expect(desktop.native.value['recentTasks'], isNotEmpty);

    // Inside runWithLocalPanels, presentGlobalPanel returns false instead of forwarding to overlay.
    expect(await desktop.presentGlobalPanel('climate'), isTrue);
    expect(
        gateway.commands
            .where((a) => a['action'] == 'show-dock-panel' && a['value'] == 'climate')
            .length,
        1);
    await desktop.runWithLocalPanels(() async {
      expect(await desktop.presentGlobalPanel('climate'), isFalse);
    });
    expect(
        gateway.commands
            .where((a) => a['action'] == 'show-dock-panel' && a['value'] == 'climate')
            .length,
        1);

    final dockController =
        LauncherController(gateway, overlaySurface: true, dockOnly: true);
    await dockController.initialize();
    addTearDown(dockController.dispose);
    expect(PaintingBinding.instance.imageCache.maximumSize, 16);
    expect(
        PaintingBinding.instance.imageCache.maximumSizeBytes, 2 * 1024 * 1024);
    expect(dockController.imageCacheStats['recentCount'], 0);
    expect(dockController.imageCacheStats['recentBytes'], 0);
  });
}
