import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/minus_one_layout.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/audio_spectrum.dart';
import 'package:uni_launcher/widgets/card_content.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/minus_one_page.dart';
import 'package:uni_launcher/widgets/spatial_lyrics_view.dart';
import 'package:uni_launcher/widgets/spectrum_painter.dart';
import 'fake_gateway.dart';

void main() {
  test('MinusOneConfig serializes cleanly and preserves backward compatibility',
      () {
    final defaults = MinusOneConfig.defaults();
    expect(defaults.centerMode, MinusOneCenterMode.showroom);
    expect(defaults.lyricStyle, MinusOneLyricStyle.standard);
    expect(defaults.lyricSpectrumBackdrop, isTrue);
    expect(defaults.usedSpan, 12);
    expect(defaults.remainingSpan, 0);

    final roundTrip = MinusOneConfig.fromJson(defaults.toJson());
    expect(roundTrip.centerMode, MinusOneCenterMode.showroom);
    expect(MinusOneCenterMode.fromId('unknown'), MinusOneCenterMode.showroom);
    expect(roundTrip.items.length, defaults.items.length);
    expect(roundTrip.items.map((e) => e.type).toList(),
        ['trafficLight', 'clockWeather', 'mediaSources', 'tpms']);
    // All 4 slots normalize to equal 3-col width (3+3+3+3)
    expect(roundTrip.items.every((e) => e.span == 3), isTrue);

    // Old saved unequal spans (e.g. 3+2+3+3) normalize cleanly to 3+3+3+3
    final migrated = MinusOneConfig.fromJson({
      'centerMode': 'spectrum',
      'items': [
        {'id': 'a', 'type': 'trafficLight', 'span': 3},
        {'id': 'b', 'type': 'shortcuts', 'span': 2},
        {'id': 'c', 'type': 'tpms', 'span': 3},
        {'id': 'd', 'type': 'doors', 'span': 3},
      ],
    });
    expect(migrated.items.map((e) => e.span).toList(), [3, 3, 3, 3]);
    expect(migrated.usedSpan, 12);
    expect(migrated.itemAtSlot(1)?.type, 'shortcuts');

    final oldDefault = defaults.toJson();
    (oldDefault['items'] as List)[2] = {
      'id': 'm1-vehicle', 'type': 'vehicle', 'span': 3, 'slot': 2,
    };
    expect(MinusOneConfig.fromJson(oldDefault).itemAtSlot(2)?.type,
        'mediaSources');
    final oldShortcuts = {
      'id': 'm1-shortcuts', 'type': 'shortcuts', 'span': 3, 'slot': 2,
    };
    (oldDefault['items'] as List)[2] = oldShortcuts;
    expect(MinusOneConfig.fromJson(oldDefault).itemAtSlot(2)?.type,
        'mediaSources');
    oldShortcuts['shortcutApps'] = ['music/.Main'];
    expect(MinusOneConfig.fromJson(oldDefault).itemAtSlot(2)?.shortcutApps,
        ['music/.Main']);

    // Old JSON without minusOne / defaultHomePage / minusOneEnabled falls back safely
    final legacy = Appearance.fromJson({'themeStyle': 'classic'});
    expect(legacy.minusOneEnabled, isTrue);
    expect(legacy.defaultHomePage, 'minusOne');
    expect(const Appearance().defaultHomePage, 'minusOne');
    expect(const Appearance().toJson()['defaultHomePage'], 'minusOne');
    expect(
      Appearance.fromJson(
        const Appearance(defaultHomePage: 'main').toJson(),
      ).defaultHomePage,
      'main',
    );
    expect(MinusOneConfig.fromJson(null).items.length, 4);

    // Explicit empty items list stays empty (pure wallpaper mode)
    final empty =
        MinusOneConfig.fromJson({'centerMode': 'none', 'items': <Object>[]});
    expect(empty.centerMode, MinusOneCenterMode.none);
    expect(empty.items, isEmpty);
    expect(empty.remainingSpan, 12);
  });

  testWidgets('default media source card routes taps and follows source updates',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['media'] = {'carSourceType': 2, 'available': true};
    gateway.state['apps'] = [
      {'id': 'music/.Main', 'package': 'music', 'label': '测试音乐', 'isMusic': true},
    ];
    final c = LauncherController(gateway);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    Finder button(String source) =>
        find.byKey(ValueKey('compact-media-source-$source'));
    bool isSelected(String source) =>
        t.widget<Semantics>(button(source)).properties.selected == true;

    expect(isSelected('bluetooth'), isTrue);

    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'source': 'com.tencent.wecarflow',
      'carSourceType': -1,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(isSelected('online'), isTrue);
    expect(isSelected('bluetooth'), isFalse);
    expect(isSelected('usb'), isFalse);
    final btRect = t.getRect(button('bluetooth'));
    final onlineRect = t.getRect(button('online'));
    final usbRect = t.getRect(button('usb'));
    final radioRect = t.getRect(button('radio'));
    // Four buttons sit side-by-side in a single horizontal row.
    expect((onlineRect.top - btRect.top).abs(), lessThan(1.0));
    expect((usbRect.top - btRect.top).abs(), lessThan(1.0));
    expect((radioRect.top - btRect.top).abs(), lessThan(1.0));
    expect(btRect.right, lessThan(onlineRect.left));
    expect(onlineRect.right, lessThan(usbRect.left));
    expect(usbRect.right, lessThan(radioRect.left));

    for (final source in ['bluetooth', 'usb', 'radio']) {
      await t.tap(button(source));
      await t.pump();
      expect(gateway.commands.last['action'], 'open-native-media-source');
      expect(gateway.commands.last['value'], source);
    }
    gateway.state['media'] = {'carSourceType': 4};
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(isSelected('radio'), isTrue);
    expect(isSelected('bluetooth'), isFalse);
    await t.tap(button('online'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('music-option-music')));
    await t.pumpAndSettle();
    expect(gateway.commands.last['action'], 'switch-online-media-source');
    expect(gateway.commands.last['value'], 'music');
  });

  testWidgets('online tile resumes the last player without the picker',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['media'] = {'carSourceType': 2, 'available': true};
    gateway.onlineResume = true;
    final c = LauncherController(gateway);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    // 和另外三路一样是切通道：直接续播上次的播放器，不再先问用哪个应用。
    await t.tap(find.byKey(const ValueKey('compact-media-source-online')));
    await t.pumpAndSettle();
    expect(gateway.onlineResumeCalls, 1);
    expect(find.text('选择音乐应用'), findsNothing);
    final switches = gateway.commands
        .where((e) => e['action'] == 'switch-online-media-source');
    expect(switches, isEmpty);
  });

  testWidgets(
      'Zero-shift in-place edit mode keeps grid bounds and card content fixed at 0px delta',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await c.switchPage(0);
    await t.pumpAndSettle();

    final gridBefore = t.getRect(find.byKey(const ValueKey('grid-bounds')));
    final contentBefore = t.getRect(find.byType(CardContent).first);

    c.beginEdit();
    await t.pumpAndSettle();

    final gridAfter = t.getRect(find.byKey(const ValueKey('grid-bounds')));
    final contentAfter = t.getRect(find.byType(CardContent).first);

    expect(gridAfter.top, closeTo(gridBefore.top, .01));
    expect(gridAfter.bottom, closeTo(gridBefore.bottom, .01));
    expect(gridAfter.height, closeTo(gridBefore.height, .01));
    expect(contentAfter.top, closeTo(contentBefore.top, .01));
    expect(contentAfter.height, closeTo(contentBefore.height, .01));

    // Edit actions live inside the existing 64px top header
    final finishRect = t.getRect(find.byKey(const ValueKey('finish-edit')));
    expect(finishRect.bottom, lessThanOrEqualTo(64));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Minus-One wallpaper desktop supports center hero modes, compact cards, cancel/save, and default home routing',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['media'] = {
      'playing': true,
      'title': '夜航星',
      'artist': '不才',
      'lyrics': '[00:00.00]我在宇宙深处听见回响\n[00:05.00]穿过群星与银河',
      'positionMs': 1000,
      'durationMs': 180000,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 350));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // Switch to Minus-One page via indicator sparkle
    await t.tap(find.byKey(const ValueKey('page-minus-1')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(c.page, -1);
    expect(find.byType(MinusOnePage), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-hero-lyrics')), findsOneWidget);
    expect(find.text('夜航星 · 不才'), findsNothing);

    // Opening UNI floating popup via globalDock must NOT freeze Desktop or dock tickers
    gateway.state['globalDock'] = {
      'enabled': true,
      'running': true,
      'visible': true,
      'expanded': true,
      'panel': 'uni-menu',
      'panelRevision': 1,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(
      TickerMode.of(t.element(find.byType(MinusOnePage))),
      isTrue,
      reason: 'Floating UNI menu must not freeze Minus-One desktop animations',
    );
    // Full-screen All Apps panel still pauses hidden desktop tickers
    gateway.state['globalDock'] = {
      'enabled': true,
      'running': true,
      'visible': true,
      'expanded': true,
      'panel': 'apps',
      'panelRevision': 2,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(TickerMode.of(t.element(find.byType(MinusOnePage))), isFalse);
    gateway.state['globalDock'] = {
      'enabled': false,
      'running': false,
      'visible': false,
      'expanded': false,
      'panel': '',
      'panelRevision': 3,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();

    // Verify all 4 bottom compact cards share equal width (3+3+3+3)
    final widths = [
      for (final item in c.minusOne.items)
        t.getRect(find.byKey(ValueKey('minus1-item-${item.id}'))).width
    ];
    for (final w in widths) {
      expect(w, closeTo(widths.first, 1.0));
    }

    // Enter edit mode: Negative-One starts as default home screen; verify
    // switching default to Page 1 and back works cleanly.
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('set-default-page')), findsOneWidget);
    expect(c.defaultPageIndex, -1);
    expect(find.text('当前默认屏'), findsOneWidget);

    // Switch to Page 1 in edit mode and set Page 1 as default home screen
    await t.tap(find.byKey(const ValueKey('page-1')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.page, 1);
    expect(find.text('设为默认屏'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('set-default-page')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.defaultPageIndex, 1);
    expect(find.text('当前默认屏'), findsOneWidget);

    // Return to Minus-One in edit mode and restore it as default home screen
    await t.tap(find.byKey(const ValueKey('page-minus-1')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('设为默认屏'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('set-default-page')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.defaultPageIndex, -1);
    expect(find.text('当前默认屏'), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-mode-switcher')), findsOneWidget);
    // Edit-mode buttons follow the current theme radius setting (no hardcoded pill mismatch).
    for (final testRadius in [0.0, 28.0]) {
      c.setAppearance(c.appearance.copyWith(radius: testRadius), save: false);
      await t.pump(const Duration(milliseconds: 200));
      final modeSwitcher = t.widget<GlassSurface>(
          find.byKey(const ValueKey('minus1-mode-switcher')));
      final style = SurfaceStyle.of(
          t.element(find.byKey(const ValueKey('minus1-mode-switcher'))));
      expect(modeSwitcher.radius, closeTo(style.controlRadius, .01));
    }
    c.setAppearance(c.appearance.copyWith(radius: 0), save: false);
    await t.pump(const Duration(milliseconds: 200));

    // Negative-One edit mode exposes a direct Wallpaper Library entry pill
    expect(
        find.byKey(const ValueKey('minus1-wallpaper-button')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('minus1-wallpaper-button')));
    await t.pump(const Duration(milliseconds: 350));
    expect(find.text('壁纸库'), findsWidgets);
    await t.tap(find.byTooltip('关闭壁纸库'));
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.byKey(const ValueKey('minus1-mode-spectrum')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.centerMode, MinusOneCenterMode.spectrum);
    expect(find.byKey(const ValueKey('minus1-hero-spectrum')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('minus1-hero-spectrum-fade')), findsOneWidget);
    expect(find.text('夜航星 · 不才'), findsNothing);
    for (final style in spectrumStyleLabels.keys) {
      c.setAppearance(c.appearance.copyWith(spectrumStyle: style), save: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      final paint = t.widget<CustomPaint>(find.descendant(
          of: find.byKey(const ValueKey('minus1-hero-spectrum')),
          matching: find.byKey(const ValueKey('audio-spectrum-paint'))));
      final painter = paint.painter as AudioSpectrumPainter;
      expect(painter.ambientHero, isTrue);
      expect(painter.style, style);
    }

    final initialCount = c.minusOne.items.length;
    final firstId = c.minusOne.items.first.id;
    final originalOrder = c.minusOne.items.map((e) => e.id).toList();

    // No left/right arrow buttons; uses drag handle consistent with regular pages
    expect(find.byKey(ValueKey('minus1-left-$firstId')), findsNothing);
    expect(find.byKey(ValueKey('minus1-right-$firstId')), findsNothing);
    final moveHandle = find.byKey(ValueKey('minus1-move-$firstId'));
    expect(moveHandle, findsOneWidget);

    // Drag first compact card two slots to the right using incremental touch steps
    // (guards against kPanSlop vs kTouchSlop losing to parent page-swipe recognizer)
    final startPos = t.getCenter(moveHandle);
    final targetSlot2 =
        t.getCenter(find.byKey(ValueKey('minus1-item-${originalOrder[2]}')));
    final gesture = await t.startGesture(startPos);
    const steps = 20;
    for (var s = 1; s <= steps; s++) {
      final dx = startPos.dx + (targetSlot2.dx - startPos.dx) * (s / steps);
      await gesture.moveTo(Offset(dx, startPos.dy));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('minus1-drop-preview')), findsOneWidget);
    expect(c.page, -1, reason: 'Dragging compact card must not swipe page');
    await gesture.up();
    await t.pump(const Duration(milliseconds: 250));
    // Fixed-slot swap: dragging slot 0 onto slot 2 swaps them without shifting slot 1
    expect(c.minusOne.items.map((e) => e.id).toList(),
        [originalOrder[2], originalOrder[1], originalOrder[0], originalOrder[3]]);

    // Long-press drag on card body swaps it left by one slot (matches EditableCard)
    final movedCard = find.byKey(ValueKey('minus1-item-$firstId'));
    final movedCenter = t.getCenter(movedCard);
    final slot1Center =
        t.getCenter(find.byKey(ValueKey('minus1-item-${originalOrder[1]}')));
    final longPressDrag = await t.startGesture(movedCenter);
    await t.pump(const Duration(milliseconds: 600));
    await longPressDrag.moveTo(Offset(slot1Center.dx, movedCenter.dy));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('minus1-drop-preview')), findsOneWidget);
    expect(c.page, -1);
    await longPressDrag.up();
    await t.pump(const Duration(milliseconds: 250));
    expect(c.minusOne.items.map((e) => e.id).toList(),
        [originalOrder[2], originalOrder[0], originalOrder[1], originalOrder[3]]);

    await t.tap(find.byKey(ValueKey('minus1-delete-$firstId')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.items.length, initialCount - 1);
    expect(find.byKey(const ValueKey('minus1-add-widget')), findsOneWidget);

    // Cancel edit restores center mode, order, and removed card
    await t.tap(find.byKey(const ValueKey('cancel-edit')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.centerMode, MinusOneCenterMode.lyrics);
    expect(c.minusOne.items.length, initialCount);
    expect(c.minusOne.items.map((e) => e.id).toList(), originalOrder);

    // Edit again: remove all cards for pure wallpaper + spectrum, then finish & verify saved JSON
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.byKey(const ValueKey('minus1-mode-none')));
    await t.pump(const Duration(milliseconds: 350));
    for (final item in List.of(c.minusOne.items)) {
      c.removeCompactWidget(item.id);
    }
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.items, isEmpty);
    await t.tap(find.byKey(const ValueKey('finish-edit')));
    await t.pump(const Duration(milliseconds: 350));
    final saved = jsonDecode(gateway.saved!) as Map<String, dynamic>;
    expect(saved['minusOne']['centerMode'], 'none');
    expect(saved['minusOne']['items'], isEmpty);

    // Add doors card back and verify default home routing to Minus-One
    expect(c.addCompactWidget('doors'), isTrue);
    c.setDefaultHomePage('minusOne');
    await c.switchPage(1);
    await t.pump(const Duration(milliseconds: 350));
    expect(c.page, 1);

    await t.tap(find.byKey(const ValueKey('home')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.page, -1);
    expect(c.defaultPageIndex, -1);

    // Boot page = default lands on -1 when defaultHomePage == minusOne
    await c.setBootPage(Appearance.bootPageDefault);
    gateway.state['savedDesign'] = gateway.saved;
    final c2 = LauncherController(gateway);
    await c2.initialize();
    expect(c2.page, -1);
    c2.dispose();
    await t.pump(const Duration(seconds: 3));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Fresh Android install settles on Negative-One, and normal/compact shortcuts share data, UX, and horizontal paging (>4 apps)',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['apps'] = [
      for (var i = 0; i < 8; i++)
        {'id': 'app$i/.Main', 'package': 'app$i', 'label': '应用$i'},
    ];
    final c = LauncherController(gateway);
    await c.initialize();
    // Fresh Android install with lastDesktopPage=-1 lands directly on Negative-One
    expect(c.page, -1);
    expect(c.defaultPageIndex, -1);
    // 第三槽默认是媒体音源，这里换成快捷应用以验证自定义布局。
    c.minusOne = MinusOneConfig(
      centerMode: c.minusOne.centerMode,
      items: [
        for (final item in c.minusOne.items)
          item.slot == 2
              ? const CompactWidgetItem(
                  id: 'm1-shortcuts', type: 'shortcuts', span: 3, slot: 2)
              : item,
      ],
    );

    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // Empty shared shortcuts: compact card shows dashed '+' tile only (no auto-filled apps, no page dots)
    expect(
        find.byKey(const ValueKey('compact-shortcut-add-m1-shortcuts')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('compact-shortcut-app0/.Main')),
        findsNothing);
    expect(find.byKey(const ValueKey('compact-shortcuts-dots-m1-shortcuts')),
        findsNothing);

    // Tap '+' on compact card to open unified ShortcutGridPicker and pick 6 apps
    await t.tap(find.byKey(const ValueKey('compact-shortcut-add-m1-shortcuts')));
    await t.pumpAndSettle();
    expect(find.text('管理快捷应用'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await t.tap(find.byKey(ValueKey('shortcut-option-app$i/.Main')));
    }
    await t.tap(find.byKey(const ValueKey('shortcut-picker-save')));
    await t.pumpAndSettle();

    final expected6 = [for (var i = 0; i < 6; i++) 'app$i/.Main'];
    expect(c.sharedShortcutApps, expected6);
    expect(
      c.minusOne.items.firstWhere((i) => i.type == 'shortcuts').shortcutApps,
      expected6,
    );
    expect(
      c.cards.where((card) => card.type == 'shortcuts').every(
            (card) => card.shortcutApps.length == 6,
          ),
      isTrue,
    );

    // Compact shortcuts now has 2 pages (4 + 2) and displays page indicator dots
    expect(find.byKey(const ValueKey('compact-shortcuts-dots-m1-shortcuts')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('compact-shortcut-app0/.Main')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('compact-shortcut-app3/.Main')),
        findsOneWidget);

    // Swipe left horizontally inside compact shortcuts card -> page 1 without swiping desktop off -1
    final pager =
        find.byKey(const ValueKey('compact-shortcuts-pager-m1-shortcuts'));
    await t.drag(pager, const Offset(-260, 0));
    await t.pumpAndSettle();
    expect(c.page, -1,
        reason: 'Swiping compact shortcuts must not swipe desktop away from -1');
    expect(find.byKey(const ValueKey('compact-shortcut-app4/.Main')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('compact-shortcut-app5/.Main')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('compact-shortcut-add-m1-shortcuts')),
        findsOneWidget);

    // Launch app on page 1
    await t.tap(find.byKey(const ValueKey('compact-shortcut-app4/.Main')));
    await t.pumpAndSettle();
    expect(
      gateway.commands.any(
        (cmd) => cmd['action'] == 'launch-app' && cmd['value'] == 'app4/.Main',
      ),
      isTrue,
    );

    // Swipe right back to page 0 -> desktop still stays on -1
    await t.drag(pager, const Offset(260, 0));
    await t.pumpAndSettle();
    expect(c.page, -1);
    expect(find.byKey(const ValueKey('compact-shortcut-app0/.Main')),
        findsOneWidget);

    // Tap page dot 1 to jump to page 1
    await t.tap(
        find.byKey(const ValueKey('compact-shortcuts-dot-m1-shortcuts-1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact-shortcut-app5/.Main')),
        findsOneWidget);

    // Switch to Page 1 normal desktop card: verify shared shortcuts appear and
    // editing from normal card syncs immediately back to compact card
    final normalShortcutsCard =
        c.cards.firstWhere((card) => card.type == 'shortcuts');
    await c.switchPage(normalShortcutsCard.page);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('shortcut-app0/.Main')), findsOneWidget);

    // Long-press normal shortcuts card to remove app5 -> syncs to compact card
    await t.longPress(find.byKey(const ValueKey('shortcut-app0/.Main')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('shortcut-option-app5/.Main')));
    await t.tap(find.byKey(const ValueKey('shortcut-picker-save')));
    await t.pumpAndSettle();

    final expected5 = [for (var i = 0; i < 5; i++) 'app$i/.Main'];
    expect(c.sharedShortcutApps, expected5);
    expect(
      c.minusOne.items.firstWhere((i) => i.type == 'shortcuts').shortcutApps,
      expected5,
    );

    // Persist & reload restores shared shortcuts cleanly across both cards
    gateway.state['savedDesign'] = gateway.saved;
    final reloaded = LauncherController(gateway);
    await reloaded.initialize();
    expect(reloaded.sharedShortcutApps, expected5);
    expect(
      reloaded.minusOne.items
          .firstWhere((i) => i.type == 'shortcuts')
          .shortcutApps,
      expected5,
    );
    expect(
      reloaded.cards.firstWhere((card) => card.type == 'shortcuts').shortcutApps,
      expected5,
    );
    reloaded.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Negative-One supports four-finger spread/pinch and double-tap to smoothly hide/restore center lyrics and bottom strip',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['media'] = {
      'playing': true,
      'title': '夜航星',
      'artist': '不才',
      'lyrics': '[00:00.00]我在宇宙深处听见回响\n[00:05.00]穿过群星与银河',
      'positionMs': 1000,
      'durationMs': 180000,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 350));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    double opacityOf(Key visibilityKey) {
      final opacityWidget = t.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byKey(visibilityKey),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      return opacityWidget.opacity;
    }

    expect(c.page, -1);
    expect(c.page, -1,
        reason: 'Four-finger pinch must not swipe desktop away from -1');
    expect(c.minusOneOverlaysHidden, isFalse);
    expect(opacityOf(const ValueKey('minus1-center-visibility')), 1.0);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 1.0);

    // 1) Four-finger spread outward hides center hero & bottom compact strip
    final f1 = await t.startGesture(const Offset(900, 360), pointer: 11);
    final f2 = await t.startGesture(const Offset(1020, 360), pointer: 12);
    final f3 = await t.startGesture(const Offset(900, 480), pointer: 13);
    final f4 = await t.startGesture(const Offset(1020, 480), pointer: 14);
    await f1.moveTo(const Offset(760, 220));
    await f2.moveTo(const Offset(1160, 220));
    await f3.moveTo(const Offset(760, 620));
    await f4.moveTo(const Offset(1160, 620));
    await f1.up();
    await f2.up();
    await f3.up();
    await f4.up();
    await t.pump(const Duration(milliseconds: 400));

    expect(c.page, -1,
        reason: 'Four-finger spread must not swipe desktop away from -1');
    expect(c.minusOneOverlaysHidden, isTrue);
    expect(opacityOf(const ValueKey('minus1-center-visibility')), 0.0);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 0.0);

    // 2) Four-finger pinch inward restores center hero & bottom compact strip
    final p1 = await t.startGesture(const Offset(760, 220), pointer: 21);
    final p2 = await t.startGesture(const Offset(1160, 220), pointer: 22);
    final p3 = await t.startGesture(const Offset(760, 620), pointer: 23);
    final p4 = await t.startGesture(const Offset(1160, 620), pointer: 24);
    await p1.moveTo(const Offset(920, 380));
    await p2.moveTo(const Offset(1000, 380));
    await p3.moveTo(const Offset(920, 460));
    await p4.moveTo(const Offset(1000, 460));
    await p1.up();
    await p2.up();
    await p3.up();
    await p4.up();
    await t.pump(const Duration(milliseconds: 400));

    expect(c.page, -1,
        reason: 'Four-finger pinch must not swipe desktop away from -1');
    expect(c.minusOneOverlaysHidden, isFalse);
    expect(opacityOf(const ValueKey('minus1-center-visibility')), 1.0);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 1.0);

    // 3) Double-tap on empty wallpaper area toggles hide -> show
    const emptySpot = Offset(240, 260);
    await t.tapAt(emptySpot);
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(emptySpot);
    await t.pump(const Duration(milliseconds: 400));
    expect(c.page, -1,
        reason: 'Four-finger spread must not swipe desktop away from -1');
    expect(c.minusOneOverlaysHidden, isTrue);
    expect(opacityOf(const ValueKey('minus1-center-visibility')), 0.0);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 0.0);

    await t.tapAt(emptySpot);
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(emptySpot);
    await t.pump(const Duration(milliseconds: 400));
    expect(c.page, -1,
        reason: 'Four-finger pinch must not swipe desktop away from -1');
    expect(c.minusOneOverlaysHidden, isFalse);
    expect(opacityOf(const ValueKey('minus1-center-visibility')), 1.0);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 1.0);

    // 4) Entering edit mode while hidden automatically restores overlays
    c.setMinusOneOverlaysHidden(true);
    await t.pump(const Duration(milliseconds: 200));
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOneOverlaysHidden, isFalse);
    expect(opacityOf(const ValueKey('minus1-strip-visibility')), 1.0);
    c.cancelEdit();
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'compact TPMS and Doors cards render horizontal front-left car silhouettes',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.state['vehicle'] = {
      'connected': true,
      'fields': {
        'pressureFrontLeft': {'valid': true, 'value': 2.15, 'updatedAtMs': now},
        'pressureFrontRight': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearLeft': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearRight': {'valid': true, 'value': 2.05, 'updatedAtMs': now},
      },
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.minusOne = c.minusOne.copyWith(items: const [
      CompactWidgetItem(id: 'm1-tpms', type: 'tpms', span: 3, slot: 0),
      CompactWidgetItem(id: 'm1-doors', type: 'doors', span: 3, slot: 1),
    ]);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final tpmsCar = t.getRect(find.byKey(const ValueKey('compact-tpms-car')));
    final doorsCar = t.getRect(find.byKey(const ValueKey('compact-doors-car')));
    expect(tpmsCar.width / tpmsCar.height, inInclusiveRange(2.0, 2.5));
    expect(doorsCar.width / doorsCar.height, inInclusiveRange(2.0, 2.5));

    // 四角只保留气压读数，不再显示轮位文字标签。
    expect(find.text('右前'), findsNothing);
    expect(find.text('右后'), findsNothing);
    expect(find.text('左前'), findsNothing);
    expect(find.text('左后'), findsNothing);
    expect(find.text('2.15'), findsOneWidget);
    expect(find.text('2.05'), findsOneWidget);
    expect(find.text('2.08'), findsNWidgets(2));

    // Compact TPMS 数值沿用主题颜色（正常胎压不硬编码告警色）。
    final s = SurfaceStyle.of(t.element(find.byKey(const ValueKey('compact-tpms-car'))));
    final flValue = t.widget<Text>(find.text('2.15'));
    expect(flValue.style?.color?.toARGB32(), s.text.toARGB32());
    // 四角读数无底座、无标签，只保留读数行。
    for (final label in ['右前', '右后', '左前', '左后']) {
      expect(find.byKey(ValueKey('compact-tpms-cell-$label')), findsOneWidget);
    }

    // Compact TPMS readouts keep comfortable inset from outer card edges instead of hugging corners.
    final tpmsCardRect = t.getRect(find.byKey(const ValueKey('minus1-item-m1-tpms')));
    final flRect = t.getRect(find.text('2.15'));
    final rrRect = t.getRect(find.text('2.05'));
    expect(flRect.left - tpmsCardRect.left, greaterThanOrEqualTo(32));
    expect(tpmsCardRect.right - rrRect.right, greaterThanOrEqualTo(32));
    expect(flRect.top - tpmsCardRect.top, greaterThanOrEqualTo(10));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'deleting a compact card keeps remaining cards fixed in place and leaves deleted slot empty',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.state['vehicle'] = {
      'connected': true,
      'fields': {
        'pressureFrontLeft': {'valid': true, 'value': 2.15, 'updatedAtMs': now},
        'pressureFrontRight': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearLeft': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearRight': {'valid': true, 'value': 2.05, 'updatedAtMs': now},
      },
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final before0 = t.getRect(find.byKey(const ValueKey('minus1-item-m1-tl')));
    final before2 =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-media-sources')));
    final before3 =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-tpms')));

    // Delete slot 1 (clockWeather) -> slots 0, 2, 3 must NOT shift in either normal or edit mode
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 250));
    await t.tap(find.byKey(const ValueKey('minus1-delete-m1-weather')));
    await t.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('minus1-empty-slot-1')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('finish-edit')));
    await t.pump(const Duration(milliseconds: 250));
    final after0 = t.getRect(find.byKey(const ValueKey('minus1-item-m1-tl')));
    final after2 =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-media-sources')));
    final after3 =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-tpms')));
    expect((after0.left - before0.left).abs(), lessThan(0.5));
    expect((after2.left - before2.left).abs(), lessThan(0.5));
    expect((after3.left - before3.left).abs(), lessThan(0.5));
    expect(find.byKey(const ValueKey('minus1-item-m1-weather')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'repeated 4-finger gestures with staggered drags and dropped pointer-ups never lock scroll, double-tap, or card taps',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.state['vehicle'] = {
      'connected': true,
      'fields': {
        'pressureFrontLeft': {'valid': true, 'value': 2.15, 'updatedAtMs': now},
        'pressureFrontRight': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearLeft': {'valid': true, 'value': 2.08, 'updatedAtMs': now},
        'pressureRearRight': {'valid': true, 'value': 2.05, 'updatedAtMs': now},
      },
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // Simulate finger 1 starting a horizontal drag before fingers 2-4 land,
    // repeated 3 times, with one gesture dropping a pointer-up event.
    for (var round = 0; round < 3; round++) {
      final f1 = await t.startGesture(const Offset(800, 420), pointer: 20 + round * 4);
      await f1.moveBy(const Offset(-30, 0)); // Triggers horizontal drag start!
      await t.pump(const Duration(milliseconds: 20));
      final f2 = await t.startGesture(const Offset(960, 420), pointer: 21 + round * 4);
      final f3 = await t.startGesture(const Offset(800, 540), pointer: 22 + round * 4);
      final f4 = await t.startGesture(const Offset(960, 540), pointer: 23 + round * 4);
      await t.pump(const Duration(milliseconds: 20));
      final expand = round.isEven;
      final d = expand ? 90.0 : -60.0;
      await f1.moveBy(Offset(-d, -d));
      await f2.moveBy(Offset(d, -d));
      await f3.moveBy(Offset(-d, d));
      await f4.moveBy(Offset(d, d));
      await t.pump(const Duration(milliseconds: 40));
      await f1.up();
      await f2.up();
      await f3.up();
      // Deliberately drop f4.up() on round 1 to simulate Android multi-touch drop!
      if (round != 1) {
        await f4.up();
      }
      await t.pump(const Duration(milliseconds: 1400));
    }

    // Ensure overlays are visible (toggle via double-tap if hidden)
    if (c.minusOneOverlaysHidden) {
      await t.tapAt(const Offset(960, 320));
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(const Offset(960, 320));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(c.minusOneOverlaysHidden, isFalse,
        reason: 'Double-tap must remain responsive after repeated 4-finger gestures');

    // Double-tap toggles hide and back cleanly
    await t.tapAt(const Offset(960, 320));
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(const Offset(960, 320));
    await t.pump(const Duration(milliseconds: 400));
    expect(c.minusOneOverlaysHidden, isTrue);
    await t.tapAt(const Offset(960, 320));
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(const Offset(960, 320));
    await t.pump(const Duration(milliseconds: 400));
    expect(c.minusOneOverlaysHidden, isFalse);

    // Compact card taps must remain responsive
    await t.tap(find.byKey(const ValueKey('minus1-item-m1-weather')));
    await t.pumpAndSettle();
    expect(find.byTooltip('关闭天气详情'), findsOneWidget);
    await t.tap(find.byTooltip('关闭天气详情'));
    await t.pumpAndSettle();

    // Horizontal page swipe from Negative-One (-1) to Page 0 must remain responsive
    await t.fling(find.byKey(const ValueKey('minus1-surface')),
        const Offset(-600, 0), 1200);
    await t.pumpAndSettle();
    expect(c.page, 0,
        reason: 'Horizontal swipe away from Negative-One must still work');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Minus-One supports spatial3d & glyphCloud3d lyric styles, weakened spectrum backdrop toggle, and settings sync',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['media'] = {
      'playing': true,
      'title': '星海漫游',
      'artist': 'LYNK',
      'lyrics': '[00:00.00]夜色漫过海平线\n[00:05.00]霓虹在风里流动\n[00:15.00]远方星光静止',
      'positionMs': 1500,
      'durationMs': 180000,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 400));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await c.dismissMinusOneGuide(markSeen: true);
    await c.switchPage(-1);
    await t.pump(const Duration(milliseconds: 400));

    // JSON round-trip with new fields
    final customCfg = MinusOneConfig.fromJson({
      'centerMode': 'lyrics',
      'lyricStyle': 'glyphCloud3d',
      'lyricSpectrumBackdrop': true,
      'items': <Object>[],
    });
    expect(customCfg.lyricStyle, MinusOneLyricStyle.glyphCloud3d);
    expect(customCfg.lyricSpectrumBackdrop, isTrue);
    expect(customCfg.toJson()['lyricStyle'], 'glyphCloud3d');
    expect(customCfg.toJson()['lyricSpectrumBackdrop'], isTrue);

    // Enter Minus-One edit mode
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    expect(
        find.byKey(const ValueKey('minus1-lyric-options-pill')), findsOneWidget);

    // Switch to Spatial 3D sentence scatter
    await t.tap(find.byKey(const ValueKey('minus1-lyric-style-spatial3d')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricStyle, MinusOneLyricStyle.spatial3d);
    expect(find.byKey(const ValueKey('minus1-spatial-lyrics')), findsOneWidget);

    // Background spectrum is on by default and sits at the bottom of the
    // content area, above the cards. Toggle off and back on.
    expect(c.minusOne.lyricSpectrumBackdrop, isTrue);
    expect(find.byKey(const ValueKey('minus1-lyric-weak-spectrum')),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey('minus1-lyric-spectrum-toggle')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricSpectrumBackdrop, isFalse);
    await t.tap(find.byKey(const ValueKey('minus1-lyric-spectrum-toggle')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricSpectrumBackdrop, isTrue);
    expect(find.byKey(const ValueKey('minus1-lyric-weak-spectrum')),
        findsOneWidget);
    final previousMode = c.appearance.mode;
    c.setAppearance(c.appearance.copyWith(mode: 'dark'), save: false);
    await t.pump();
    expect(
        t
            .widget<Opacity>(
                find.byKey(const ValueKey('minus1-lyric-weak-spectrum')))
            .opacity,
        closeTo(.58, .02));
    c.setAppearance(c.appearance.copyWith(mode: 'light'), save: false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(
        t
            .widget<Opacity>(
                find.byKey(const ValueKey('minus1-lyric-weak-spectrum')))
            .opacity,
        closeTo(.88, .02));
    c.setAppearance(c.appearance.copyWith(mode: previousMode), save: false);
    await t.pump();
    final spectrumRect =
        t.getRect(find.byKey(const ValueKey('minus1-lyric-weak-spectrum')));
    final stageRect =
        t.getRect(find.byKey(const ValueKey('minus1-center-visibility')));
    expect(spectrumRect.top, greaterThan(stageRect.center.dy));
    expect(spectrumRect.bottom, closeTo(stageRect.bottom, 2));
    for (final style in spectrumStyleLabels.keys) {
      c.setAppearance(c.appearance.copyWith(spectrumStyle: style), save: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      final paint = t.widget<CustomPaint>(find.descendant(
          of: find.byKey(const ValueKey('minus1-lyric-spectrum-bars')),
          matching: find.byKey(const ValueKey('audio-spectrum-paint'))));
      expect((paint.painter as AudioSpectrumPainter).style, style);
    }

    // Switch to Per-Glyph 3D wave
    await t.tap(find.byKey(const ValueKey('minus1-lyric-style-glyphCloud3d')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricStyle, MinusOneLyricStyle.glyphCloud3d);
    expect(
        find.byKey(const ValueKey('minus1-glyph-cloud-lyrics')), findsOneWidget);
    expect(find.text('夜'), findsWidgets);
    expect(find.text('色'), findsWidgets);

    // Switch to Particle Morph
    await t.tap(find.byKey(const ValueKey('minus1-lyric-style-particleMorph')));
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricStyle, MinusOneLyricStyle.particleMorph);
    expect(
        find.byKey(const ValueKey('minus1-particle-lyrics')), findsOneWidget);

    // Simulate line jump to slow 10s next line and verify retiring line cleans
    // out independently within 1s instead of sticking behind the active line.
    gateway.state['media'] = {
      'playing': true,
      'title': '星海漫游',
      'artist': 'LYNK',
      'lyrics': '[00:00.00]夜色漫过海平线\n[00:05.00]霓虹在风里流动\n[00:15.00]远方星光静止',
      'positionMs': 5100,
      'durationMs': 180000,
      'positionKnown': true,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final painterFinder = find.descendant(
      of: find.byKey(const ValueKey('minus1-particle-lyrics')),
      matching: find.byType(CustomPaint),
    );
    dynamic painter = t.widget<CustomPaint>(painterFinder).painter;
    // 下一句在 15s（距当前 5.1s 还有 9.9s），间奏期不提前浮现，只画退场句 + 当前句共 2 条。
    expect((painter.tracks as List).length, 2);
    final double initialRetireProgress = painter.tracks.first.u;
    await t.pump(const Duration(milliseconds: 400));
    painter = t.widget<CustomPaint>(painterFinder).painter;
    expect((painter.tracks as List).length, 2);
    expect(painter.tracks.first.u, greaterThan(initialRetireProgress));
    await t.pump(const Duration(milliseconds: 400));
    painter = t.widget<CustomPaint>(painterFinder).painter;
    expect((painter.tracks as List).length, 1);

    // 当句唱完进入间奏空白期时，粒散退场后舞台清空，不再一直显示卡住不动的歌词；
    // 临近下一句开始时下一句才从底部浮现。
    gateway.state['media'] = {
      ...(gateway.state['media'] as Map),
      'positionMs': 12500,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    painter = t.widget<CustomPaint>(painterFinder).painter;
    expect((painter.tracks as List).length, 0);

    gateway.state['media'] = {
      ...(gateway.state['media'] as Map),
      'positionMs': 14000,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    painter = t.widget<CustomPaint>(painterFinder).painter;
    expect((painter.tracks as List).length, 1);
    expect(t.takeException(), isNull);

    // Cancel edit rolls back changes cleanly to Standard Centered & verify
    // enlarged area + line spacing on 1920x1080 hero stage.
    c.cancelEdit();
    await t.pump(const Duration(milliseconds: 350));
    expect(c.minusOne.lyricStyle, MinusOneLyricStyle.standard);
    expect(c.minusOne.lyricSpectrumBackdrop, isTrue);
    final stdView = t.widget<SpatialLyricsView>(
        find.byKey(const ValueKey('minus1-hero-standard')));
    expect(stdView.style, MinusOneLyricStyle.standard);
    final stdRect = t.getRect(find.byKey(const ValueKey('minus1-hero-lyrics')));
    expect(stdRect.width, greaterThan(Design.px(1600)));
    expect(stdRect.height, greaterThan(Design.px(390)));

    // Appearance page no longer renders minus-one settings pane; controller API still persists changes.
    c.openSettings();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('settings-minus1-lyric-style-particleMorph')),
        findsNothing);
    expect(find.byKey(const ValueKey('settings-minus1-lyric-spectrum')),
        findsNothing);
    c.setMinusOneLyricStyle(MinusOneLyricStyle.particleMorph);
    c.setMinusOneLyricSpectrumBackdrop(false);
    await t.pump(const Duration(milliseconds: 120));
    expect(c.minusOne.lyricStyle, MinusOneLyricStyle.particleMorph);
    expect(c.minusOne.lyricSpectrumBackdrop, isFalse);

    expect(t.takeException(), isNull);
  });

  testWidgets(
      'minus-one hides song info pill without lyrics and keeps weak spectrum full-width',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    gateway.state['mediaDemo'] = false;
    gateway.state['media'] = {
      'playing': true,
      'title': 'Deep Violin Vibes — Prism (Original Mix)',
      'artist': '时光乐旅',
      'lyrics': '',
      'positionMs': 1000,
      'durationMs': 180000,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 350));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await t.tap(find.byKey(const ValueKey('page-minus-1')));
    await t.pump(const Duration(milliseconds: 400));

    expect(c.minusOne.centerMode, MinusOneCenterMode.lyrics);
    expect(c.minusOne.lyricSpectrumBackdrop, isTrue);
    expect(
      find.text('Deep Violin Vibes — Prism (Original Mix) · 时光乐旅'),
      findsNothing,
    );

    final spectrumFinder = find.byKey(const ValueKey('minus1-lyric-spectrum-bars'));
    expect(spectrumFinder, findsOneWidget);
    final spectrumRect = t.getRect(spectrumFinder);
    final weakRect = t.getRect(find.byKey(const ValueKey('minus1-lyric-weak-spectrum')));
    expect(weakRect.width, greaterThan(Design.px(1600)));
    expect(spectrumRect.width, greaterThan(Design.px(1600)));
    expect(spectrumRect.height, greaterThan(100));

    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    final guideFinder = find.text('悬浮歌词区域 · 播放有歌词歌曲时将自动呈现');
    expect(guideFinder, findsOneWidget);
    expect(t.getRect(guideFinder).width, lessThan(Design.px(600)));
    expect(t.getRect(spectrumFinder).width, greaterThan(Design.px(1600)));
    expect(t.takeException(), isNull);
  });

  testWidgets('媒体源卡片去掉冗余的“媒体源”标题，直接展示四个媒体源格', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1.0;

    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'carSourceType': 2,
      'source': 'com.android.bluetooth',
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 350));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    expect(find.text('媒体源'), findsNothing);
    expect(find.text('媒体音源'), findsNothing);
    expect(find.text('点击切换'), findsNothing);
    expect(find.text('蓝牙音乐'), findsOneWidget);
    expect(find.text('在线音乐'), findsOneWidget);
    expect(find.text('USB'), findsOneWidget);
    expect(find.text('收音机'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('负一屏编辑态主 tab 与子 tab 悬浮在内容区上方，不挤占内容区下移', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1.0;

    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['mediaDemo'] = false;
    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'title': '星海漫游',
      'artist': 'LYNK',
      'lyrics': '[00:00.00]夜色漫过海平线\n[00:05.00]霓虹在风里流动\n[00:10.00]远方星光静止',
      'positionMs': 1500,
      'durationMs': 180000,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump(const Duration(milliseconds: 350));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final stageRect =
        t.getRect(find.byKey(const ValueKey('minus1-center-visibility')));

    // 1. Standard centered lyrics: editing keeps exact same active line position.
    final stdNormalY = t.getCenter(find.text('夜色漫过海平线')).dy;
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    final modeRect =
        t.getRect(find.byKey(const ValueKey('minus1-mode-switcher')));
    final subTabRect =
        t.getRect(find.byKey(const ValueKey('minus1-lyric-options-pill')));
    final stdEditLineRect = t.getRect(find.text('夜色漫过海平线'));
    expect(modeRect.top, greaterThanOrEqualTo(stageRect.top));
    expect(subTabRect.top, greaterThan(modeRect.bottom));
    expect(stdEditLineRect.center.dy, closeTo(stdNormalY, 0.1));
    expect(subTabRect.bottom, lessThanOrEqualTo(stdEditLineRect.top));

    // 2. Spatial 3D: active line vertical center does not shift down when editing.
    await t.tap(find.byKey(const ValueKey('minus1-lyric-style-spatial3d')));
    await t.pump(const Duration(milliseconds: 350));
    final spatialEditY = t
        .getCenter(find.descendant(
          of: find.byKey(const ValueKey('minus1-spatial-lyrics')),
          matching: find.text('夜色漫过海平线'),
        ))
        .dy;
    c.finishEdit();
    await t.pump(const Duration(milliseconds: 350));
    final spatialNormalY = t
        .getCenter(find.descendant(
          of: find.byKey(const ValueKey('minus1-spatial-lyrics')),
          matching: find.text('夜色漫过海平线'),
        ))
        .dy;
    expect(spatialEditY, closeTo(spatialNormalY, 0.1));

    // 3. Per-Glyph 3D: glyph vertical center does not shift down when editing.
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.byKey(const ValueKey('minus1-lyric-style-glyphCloud3d')));
    await t.pump(const Duration(milliseconds: 350));
    final glyphEditTop =
        t.widget<Positioned>(find.byKey(const ValueKey('glyph-node-0-0'))).top!;
    c.finishEdit();
    await t.pump(const Duration(milliseconds: 350));
    final glyphNormalTop =
        t.widget<Positioned>(find.byKey(const ValueKey('glyph-node-0-0'))).top!;
    expect(glyphEditTop, closeTo(glyphNormalTop, 0.1));

    // 4. Particle Morph: painter topPad does not increase when editing.
    c.beginEdit();
    await t.pump(const Duration(milliseconds: 350));
    await t
        .tap(find.byKey(const ValueKey('minus1-lyric-style-particleMorph')));
    await t.pump(const Duration(milliseconds: 350));
    final particleEditPad = (t
            .widget<CustomPaint>(find.descendant(
              of: find.byKey(const ValueKey('minus1-particle-lyrics')),
              matching: find.byType(CustomPaint),
            ))
            .painter as dynamic)
        .topPad as double;
    c.finishEdit();
    await t.pump(const Duration(milliseconds: 350));
    final particleNormalPad = (t
            .widget<CustomPaint>(find.descendant(
              of: find.byKey(const ValueKey('minus1-particle-lyrics')),
              matching: find.byType(CustomPaint),
            ))
            .painter as dynamic)
        .topPad as double;
    expect(particleEditPad, closeTo(particleNormalPad, 0.1));

    // 5. Verify spatial3d offsets upcoming line along the 3D corridor vs centered standard,
    //    and glyphCloud3d renders next-line whisper + retiring/incoming handover.
    c.setMinusOneLyricStyle(MinusOneLyricStyle.standard);
    await t.pump(const Duration(milliseconds: 200));
    final stdLine0X = t.getCenter(find.text('夜色漫过海平线')).dx;
    final stdLine1X = t.getCenter(find.text('霓虹在风里流动')).dx;
    expect(stdLine1X, closeTo(stdLine0X, 1.0));

    c.setMinusOneLyricStyle(MinusOneLyricStyle.spatial3d);
    await t.pump(const Duration(milliseconds: 200));
    final corLine0X = t.getCenter(find.text('夜色漫过海平线')).dx;
    final corLine1X = t.getCenter(find.text('霓虹在风里流动')).dx;
    expect(corLine1X, greaterThan(corLine0X + Design.px(40)));

    c.setMinusOneLyricStyle(MinusOneLyricStyle.glyphCloud3d);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('glyph-whisper-1')), findsOneWidget);
    gateway.state['media'] = {
      ...Map<String, dynamic>.from(gateway.state['media'] as Map),
      'positionMs': 5200,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('glyph-char-0-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('glyph-char-1-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('glyph-whisper-2')), findsNothing);
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('glyph-whisper-2')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 450));
    expect(find.byKey(const ValueKey('glyph-char-0-0')), findsNothing);

    expect(t.takeException(), isNull);
  });

  testWidgets('负一屏打开频谱且没有权限时自动申请，不用再点启用频谱', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('xyz.i4o.uni.launcher/spectrum-control');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'status') {
        return {
          'granted': false,
          'available': false,
          'status': 'permission-required',
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final gateway = FakeGateway();
    gateway.state['lastDesktopPage'] = -1;
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.spectrum);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump();
    await t.pump();
    expect(c.minusOne.centerMode, MinusOneCenterMode.spectrum);
    expect(calls.where((method) => method == 'permission').length, 1);
  });

  testWidgets('负一屏歌词跨过短暂 playing=false 缓冲抖动不卸载重播，长暂停后再隐藏',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final gateway = FakeGateway();
    gateway.state['mediaDemo'] = false;
    gateway.state['lastDesktopPage'] = -1;
    gateway.state['media'] = {
      'available': true,
      'playing': true,
      'source': 'com.uestcit.jimu.music',
      'title': "Losin' The Love",
      'artist': 'Joy Enriquez',
      'lyrics': '[00:01.00]There are days when i regret it\n[00:06.00]The things I said to you',
      'positionMs': 1500,
      'sampledAtMs': DateTime.now().millisecondsSinceEpoch,
      'durationMs': 281835,
      'positionKnown': true,
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setMinusOneCenterMode(MinusOneCenterMode.lyrics);
    c.setMinusOneLyricStyle(MinusOneLyricStyle.glyphCloud3d);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('minus1-hero-glyphCloud3d')), findsOneWidget);
    final initialState =
        t.state(find.byKey(const ValueKey('minus1-hero-glyphCloud3d')));

    // Simulate a 540ms buffering/state-blip dip to playing=false then back to true.
    gateway.state['media'] = {
      ...(gateway.state['media'] as Map<String, dynamic>),
      'playing': false,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 540));
    expect(find.byKey(const ValueKey('minus1-hero-glyphCloud3d')), findsOneWidget);

    gateway.state['media'] = {
      ...(gateway.state['media'] as Map<String, dynamic>),
      'playing': true,
      'sampledAtMs': DateTime.now().millisecondsSinceEpoch,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(
        identical(
            t.state(find.byKey(const ValueKey('minus1-hero-glyphCloud3d'))),
            initialState),
        isTrue);

    // Sustained pause (>1200ms) hides hero lyrics cleanly.
    gateway.state['media'] = {
      ...(gateway.state['media'] as Map<String, dynamic>),
      'playing': false,
    };
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    expect(find.byKey(const ValueKey('minus1-hero-glyphCloud3d')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
