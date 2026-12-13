import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'fake_gateway.dart';

void main() {
  test('Appearance serializes minusOneGuideSeen with backward-safe default', () {
    expect(Appearance.fromJson(const {}).minusOneGuideSeen, isFalse);
    expect(const Appearance().toJson().containsKey('minusOneGuideSeen'), isFalse);

    final seen = const Appearance().copyWith(minusOneGuideSeen: true);
    expect(seen.toJson()['minusOneGuideSeen'], isTrue);
    expect(Appearance.fromJson(seen.toJson()).minusOneGuideSeen, isTrue);
  });

  testWidgets(
      'Negative-One spotlight guide auto-shows once, walks 4 steps including default desktop, and persists seen state',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final c = LauncherController(gateway);
    await c.initialize();
    await c.setDefaultHomePage('main');
    // 开机已经停在负一屏。先离开，再点指示器，才算一次真正的进入。
    await c.switchPage(0);
    c.autoShowMinusOneGuide = true;
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // First visit to Negative-One auto-launches the spotlight mask guide at step 0.
    await t.tap(find.byKey(const ValueKey('page-minus-1')));
    await t.pumpAndSettle();
    expect(c.page, -1);
    expect(c.minusOneGuideVisible, isTrue);
    expect(c.minusOneGuideStep, 0);
    expect(c.editing, isFalse);
    expect(find.byKey(const ValueKey('minus1-guide-overlay')), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-guide-step-0')), findsOneWidget);
    expect(find.text('长按壁纸进入就地编辑'), findsOneWidget);

    // Step 0 -> Step 1 spotlights four-finger spread/pinch & double-tap hide/show.
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 1);
    expect(c.editing, isFalse);
    expect(find.byKey(const ValueKey('minus1-guide-step-1')), findsOneWidget);
    expect(find.text('四指弹开抓拢 / 双击显隐组件'), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-gesture-spread')), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-gesture-pinch')), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-gesture-double-tap')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('minus1-gesture-spread')),
            matching: find.byType(CustomPaint)),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('minus1-gesture-pinch')),
            matching: find.byType(CustomPaint)),
        findsOneWidget);

    // Step 1 -> Step 2 spotlights the top-left range pill that opens the top view.
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 2);
    expect(c.editing, isFalse);
    expect(find.byKey(const ValueKey('minus1-guide-step-2')), findsOneWidget);
    expect(find.text('点击左上角里程查看车辆'), findsOneWidget);
    expect(find.text('显示车辆俯视图与车辆信息'), findsOneWidget);

    // Step 2 -> Step 3 spotlights bottom-dock shortcut apps entry (with empty-dock UNI menu guidance first, then inline shortcuts).
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 3);
    expect(c.editing, isFalse);
    expect(find.byKey(const ValueKey('minus1-guide-step-3')), findsOneWidget);
    expect(find.text('底栏快捷应用入口'), findsOneWidget);
    expect(find.text('打开右侧 UNI 菜单即可添加底栏快捷应用'), findsOneWidget);

    // Populate dock shortcut apps and verify Step 3 & Step 4 reflect inline dock shortcuts + editing.
    gateway.state['apps'] = [
      {'id': 'com.test.music', 'label': 'Music'},
      {'id': 'com.test.nav', 'label': 'Maps'},
    ];
    gateway.stream.add(Map.of(gateway.state));
    await c.setDockShortcutApps(['com.test.music', 'com.test.nav']);
    await t.pumpAndSettle();
    expect(find.text('点击底栏图标打开应用，收拢时点网格展开'), findsOneWidget);

    // Step 3 -> Step 4 spotlights long-press & UNI menu editing of dock shortcut apps.
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 4);
    expect(c.editing, isFalse);
    expect(find.byKey(const ValueKey('minus1-guide-step-4')), findsOneWidget);
    expect(find.text('长按编辑底栏快捷应用'), findsOneWidget);
    expect(find.text('长按底栏快捷图标，或从 UNI 菜单增删排序'), findsOneWidget);

    // Step 4 -> Step 5 automatically enters edit mode and spotlights center mode switcher.
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 5);
    expect(c.editing, isTrue);
    expect(find.byKey(const ValueKey('minus1-guide-step-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-mode-switcher')), findsOneWidget);
    expect(find.text('自由切换壁纸中心展示'), findsOneWidget);

    // Step 5 -> Step 6 spotlights compact cards strip.
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 6);
    expect(find.byKey(const ValueKey('minus1-guide-step-6')), findsOneWidget);
    expect(find.text('拖动排序与自定义底部卡片'), findsOneWidget);

    // Previous button returns cleanly to Step 5.
    await t.tap(find.byKey(const ValueKey('minus1-guide-prev')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 5);

    // Advance to Step 7 (Set default desktop).
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('minus1-guide-next')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideStep, 7);
    expect(find.byKey(const ValueKey('minus1-guide-step-7')), findsOneWidget);
    expect(find.text('一键设置默认桌面'), findsOneWidget);
    expect(find.byKey(const ValueKey('set-default-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('minus1-guide-set-default')), findsOneWidget);

    // One-tap "将负一屏设为默认" sets default desktop to -1, exits edit & guide, and persists.
    await t.tap(find.byKey(const ValueKey('minus1-guide-set-default')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideVisible, isFalse);
    expect(c.editing, isFalse);
    expect(c.defaultPageIndex, -1);
    expect(c.appearance.minusOneGuideSeen, isTrue);
    final saved = jsonDecode(gateway.saved!) as Map<String, dynamic>;
    expect(saved['preferences']['defaultHomePage'], 'minusOne');
    expect(saved['preferences']['minusOneGuideSeen'], isTrue);

    // Navigating away and returning to Negative-One does NOT auto-show again.
    await c.switchPage(0);
    await t.pumpAndSettle();
    await c.switchPage(-1);
    await t.pumpAndSettle();
    expect(c.minusOneGuideVisible, isFalse);

    // Manual replay from edit header '?' button opens the guide from Step 1 (index 0) without discarding edit mode.
    c.beginEdit();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('minus1-guide-help')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideVisible, isTrue);
    expect(c.minusOneGuideStep, 0);

    // Skipping dismisses the guide while preserving user's explicit edit mode.
    await t.tap(find.byKey(const ValueKey('minus1-guide-skip')));
    await t.pumpAndSettle();
    expect(c.minusOneGuideVisible, isFalse);
    expect(c.editing, isTrue);
    c.cancelEdit();
    await t.pumpAndSettle();

    // Hide overlays first, then replay from Settings -> restores overlays and launches full 6-step guide.
    c.setMinusOneOverlaysHidden(true);
    await t.pumpAndSettle();
    await c.openSettings(tab: 'appearance');
    await t.pumpAndSettle();
    final replayBtn = find.byKey(const ValueKey('replay-minus-one-guide'));
    await t.ensureVisible(replayBtn);
    await t.pumpAndSettle();
    await t.tap(replayBtn);
    await t.pumpAndSettle();
    expect(c.settings, isFalse);
    expect(c.page, -1);
    expect(c.minusOneOverlaysHidden, isFalse);
    expect(c.minusOneGuideVisible, isTrue);
    expect(c.minusOneGuideStep, 0);

    // Back key dismisses the guide first.
    c.back();
    await t.pumpAndSettle();
    expect(c.minusOneGuideVisible, isFalse);
    expect(t.takeException(), isNull);
  });
}
