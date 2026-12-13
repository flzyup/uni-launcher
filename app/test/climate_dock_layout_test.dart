import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/circulation_icon.dart';
import 'package:uni_launcher/widgets/climate_airflow.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';
import 'package:uni_launcher/widgets/liquid_press.dart';
import 'package:uni_launcher/widgets/oem_climate_icon.dart';
import 'package:uni_launcher/widgets/uni_icon.dart';
import 'fake_gateway.dart';

void main() {
  testWidgets(
      'dock indicators and climate panel use current circulation and a single-line AUTO',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state['climate'] = {
      ...g.state['climate'] as Map,
      'auto': true,
      'recirc': true,
      'ac': true
    };
    final c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    final ac = find.byKey(const ValueKey('dock-ac-indicator'));
    final fan = find.byKey(const ValueKey('climate'));
    final circulation =
        find.byKey(const ValueKey('dock-circulation-indicator'));
    final left = find.byKey(const ValueKey('dock-temperature-left'));
    final right = find.byKey(const ValueKey('dock-temperature-right'));
    final home = t.getRect(find.byKey(const ValueKey('home')));
    final music = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
    final climateFrame =
        t.getRect(find.byKey(const ValueKey('dock-climate-frame')));
    expect(climateFrame.height, closeTo(music.height, .1));
    // 底栏按钮与胶囊高度固定；七个空调操作位等间距排列。
    expect(home.width, closeTo(56, .1));
    expect(home.height, closeTo(56, .1));
    expect(climateFrame.height, closeTo(72, .1));
    final items = [
      ac,
      left,
      find.byKey(const ValueKey('dock-airflow')),
      fan,
      circulation,
      right,
      find.byKey(const ValueKey('climate-power'))
    ];
    final rects = [for (final finder in items) t.getRect(finder)];
    for (var i = 0; i < rects.length; i++) {
      expect(rects[i].height, closeTo(72, .1), reason: '${items[i]}');
      expect(rects[i].width, greaterThan(0), reason: '${items[i]}');
    }
    final gaps = [
      for (var i = 1; i < rects.length; i++) rects[i].left - rects[i - 1].right
    ];
    for (final gap in gaps) {
      expect(gap, closeTo(gaps.first, .6), reason: '七格间距应完全相等：$gaps');
    }
    expect(rects.first.left - climateFrame.left, closeTo(12, .6));
    expect(climateFrame.right - rects.last.right, closeTo(12, .6));
    final pressColors = <Color>{
      for (final key in [
        'system-back',
        'home',
        'all-apps',
        'recents',
        'camera',
        'dock-ac-indicator',
        'dock-temperature-left',
        'climate',
        'dock-airflow',
        'dock-circulation-indicator',
        'dock-temperature-right',
        'climate-power',
        'previous',
        'play-pause',
        'next',
        'uni-menu',
      ])
        t
            .widget<InkWell>(find
                .descendant(
                    of: find.byKey(ValueKey(key)),
                    matching: find.byType(InkWell))
                .first)
            .overlayColor!
            .resolve({WidgetState.pressed})!,
    };
    expect(pressColors, hasLength(1));
    expect(t.getCenter(ac).dx, lessThan(t.getCenter(left).dx));
    expect(t.getCenter(left).dx,
        lessThan(t.getCenter(find.byKey(const ValueKey('dock-airflow'))).dx));
    expect(t.getCenter(find.byKey(const ValueKey('dock-airflow'))).dx,
        lessThan(t.getCenter(fan).dx));
    expect(t.getCenter(fan).dx, lessThan(t.getCenter(circulation).dx));
    expect(t.getCenter(circulation).dx, lessThan(t.getCenter(right).dx));
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsOneWidget);
    expect(find.byTooltip('降低主驾温度'), findsNothing);
    expect(find.byTooltip('升高副驾温度'), findsNothing);
    expect(
        t
            .widget<CirculationIcon>(find.descendant(
                of: circulation, matching: find.byType(CirculationIcon)))
            .recirculating,
        true);
    await t.tap(ac);
    await t.pumpAndSettle();
    expect(g.commands.last['action'], 'climate-mode');
    expect(g.commands.last['value'], 'ac');
    await t.tap(circulation);
    await t.pumpAndSettle();
    expect(g.commands.last['action'], 'climate-mode');
    expect(g.commands.last['value'], 'recirc');
    await t.tap(fan);
    await t.pumpAndSettle();
    expect(
        t
            .widget<OemClimateIcon>(
                find.byKey(const ValueKey('climate-fan-icon')))
            .size,
        greaterThanOrEqualTo(Design.px(36)));
    expect(
        t.getCenter(find.byKey(const ValueKey('climate-card-left'))).dy,
        closeTo(
            t.getCenter(find.byKey(const ValueKey('climate-card-fan'))).dy, 1));
    final autoLabels = t.widgetList<Text>(find.text('AUTO'));
    expect(
        autoLabels.any((text) => text.maxLines == 1 && text.softWrap == false),
        isTrue);
    expect(
        t
            .widget<CirculationIcon>(
                find.byKey(const ValueKey('climate-circulation-icon')))
            .recirculating,
        true);
    g.state['climate'] = {...g.state['climate'] as Map, 'recirc': false};
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(
        t
            .widget<CirculationIcon>(
                find.byKey(const ValueKey('climate-circulation-icon')))
            .recirculating,
        false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
    await g.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });

  testWidgets('dock fan cluster switches between plain AUTO text and fan bars',
      (t) async {
    final g = FakeGateway();
    g.state['climate'] = {
      ...g.state['climate'] as Map,
      'auto': true,
    };
    final c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-fan-flower')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-bars')), findsNothing);

    // 切回手动 3 档：显示 7 根风量斜柱
    g.state['climate'] = {
      ...g.state['climate'] as Map,
      'auto': false,
      'fan': 3,
    };
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsNothing);
    expect(find.byKey(const ValueKey('dock-fan-bars')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-segment-3')), findsOneWidget);

    // 实车 CAN 上报 fan == 'auto'：切换为花 + 纯字 AUTO
    final now = DateTime.now().millisecondsSinceEpoch;
    g.state['demo'] = false;
    g.state['vehicle'] = {
      'connected': true,
      'fields': {
        'fan': {'valid': true, 'value': 'auto', 'updatedAtMs': now},
        'auto': {'valid': true, 'value': true, 'updatedAtMs': now},
      }
    };
    g.state['climate'] = {
      ...g.state['climate'] as Map,
      'auto': false,
    };
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-bars')), findsNothing);

    // 关闭空调电源：风量格切换为暗花 + 下方 OFF（样式 B），其余空调项变暗
    g.state['vehicle'] = {
      'connected': true,
      'fields': {
        'fan': {'valid': true, 'value': 'auto', 'updatedAtMs': now},
        'auto': {'valid': true, 'value': true, 'updatedAtMs': now},
        'power': {'valid': true, 'value': false, 'updatedAtMs': now},
        'ac': {'valid': true, 'value': true, 'updatedAtMs': now},
        'recirc': {'valid': true, 'value': true, 'updatedAtMs': now},
      }
    };
    g.state['climate'] = {
      ...g.state['climate'] as Map,
      'power': false,
    };
    g.stream.add(Map.of(g.state));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dock-fan-flower')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-off-label')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-fan-auto-label')), findsNothing);
    expect(find.byKey(const ValueKey('dock-fan-bars')), findsNothing);
    expect(find.byTooltip('空调与座椅，已关闭'), findsOneWidget);

    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
    await g.dispose();
  });

  testWidgets(
      'all bottom dock buttons unify press borderRadius with theme controlRadius and align playback button size',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state['apps'] = [
      {
        'id': 'app.1/.Main',
        'package': 'app.1',
        'label': '应用1',
        'enabled': true,
        'launchable': true,
      },
    ];
    final c = LauncherController(g);
    await c.initialize();
    await c.setDockShortcutApps(['app.1/.Main']);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    final s = SurfaceStyle.of(t.element(find.byKey(const ValueKey('bottom-dock'))));
    final expectedRadius = BorderRadius.circular(s.controlRadius);

    for (final key in [
      'system-back',
      'home',
      'all-apps',
      'recents',
      'camera',
      'dock-ac-indicator',
      'dock-temperature-left',
      'dock-airflow',
      'climate',
      'dock-circulation-indicator',
      'dock-temperature-right',
      'climate-power',
      'music-info',
      'previous',
      'play-pause',
      'next',
      'dock-shortcut-app.1/.Main',
      'uni-menu',
    ]) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget, reason: '$key present');
      final ink = t.widget<InkWell>(
        find.descendant(
          of: finder,
          matching: find.byType(InkWell),
          matchRoot: true,
        ).first,
      );
      expect(ink.borderRadius, expectedRadius,
          reason: '$key InkWell borderRadius must match s.controlRadius');
      final press = find.ancestor(of: finder, matching: find.byType(LiquidPress));
      if (press.evaluate().isNotEmpty) {
        expect(t.widget<LiquidPress>(press.first).borderRadius, expectedRadius,
            reason: '$key LiquidPress borderRadius must match s.controlRadius');
      }
    }

    // 播放键比导航 / UNI 更大，三颗彼此同大，并在音乐条里垂直居中。
    final uni = t.widget<IconAction>(find.byKey(const ValueKey('uni-menu')));
    final musicSize = Design.px(64);
    for (final key in ['previous', 'play-pause', 'next']) {
      final btn = t.widget<IconAction>(find.byKey(ValueKey(key)));
      expect(btn.size, musicSize, reason: '$key is the larger music control');
      expect(btn.size, greaterThan(uni.size));
      expect(btn.iconSize / uni.iconSize, closeTo(36 / 31, .001),
          reason: '$key icon stays larger than the nav icon at the same dock scale');
    }
    final bar = t.getRect(find.byKey(const ValueKey('dock-music-frame')));
    final controls = t.getRect(find.byKey(const ValueKey('dock-music-controls')));
    expect(controls.center.dy, closeTo(bar.center.dy, 1));
  });

  testWidgets('light mode dock climate highlights retain theme accent color',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.state['demo'] = false;
    gateway.state['connected'] = true;
    gateway.state['climate'] = {
      'power': true,
      'ac': true,
      'recirc': true,
      'auto': false,
      'fan': 4,
      'blowing': 'face',
      'left': 22.5,
      'right': 23.0,
    };
    gateway.state['vehicle'] = {
      'writable': true,
      'connected': true,
      'climateCapabilities': {
        for (final key in ['power', 'ac', 'recirc', 'auto', 'fan', 'blowing'])
          key: {'supported': true, 'writable': true},
      },
      'fields': {
        'power': {'valid': true, 'value': true, 'updatedAtMs': now},
        'ac': {'valid': true, 'value': true, 'updatedAtMs': now},
        'recirc': {'valid': true, 'value': true, 'updatedAtMs': now},
        'auto': {'valid': true, 'value': false, 'updatedAtMs': now},
        'fan': {'valid': true, 'value': 4, 'updatedAtMs': now},
        'blowing': {'valid': true, 'value': 'face', 'updatedAtMs': now},
      },
    };
    final c = LauncherController(gateway);
    await c.initialize();
    c.setAppearance(
        const Appearance(themeStyle: 'nocturne', mode: 'light', glass: true),
        save: false);
    final s = SurfaceStyle.from(c.appearance, false);
    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(s),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: BottomDock(controller: c),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final acText = t.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('dock-ac-indicator')),
        matching: find.text('A/C')));
    expect(acText.style?.color, s.accent);
    final airflow = t.widget<AirflowIcon>(find.descendant(
        of: find.byKey(const ValueKey('dock-airflow')),
        matching: find.byType(AirflowIcon)));
    expect(airflow.color, s.accent);
    final recirc = t.widget<CirculationIcon>(find.descendant(
        of: find.byKey(const ValueKey('dock-circulation-indicator')),
        matching: find.byType(CirculationIcon)));
    expect(recirc.color, s.accent);
    final power = t.widget<DesignIcon>(find.descendant(
        of: find.byKey(const ValueKey('climate-power')),
        matching: find.byType(DesignIcon)));
    expect(power.color, s.accent);
    final flower = t.widget<OemClimateIcon>(
        find.byKey(const ValueKey('dock-fan-flower')));
    expect(flower.color, s.accent);
    final litFanBar = (t
            .widget<Container>(find.byKey(const ValueKey('dock-fan-segment-1')))
            .decoration! as BoxDecoration)
        .color;
    expect(litFanBar, s.accent.withValues(alpha: .9));

    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
    await gateway.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
}
