import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'fake_gateway.dart';

void main() {
  Future<(LauncherController, FakeGateway)> open(WidgetTester t,
      {bool available = true}) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state['systemSettings'] = {
      'entries': [
        {
          'id': 'oem/wifi',
          'label': '无线网络',
          'source': '车辆设置',
          'package': 'test.settings',
          'activity': 'test.settings.Main',
          'action': 'test.settings.WIFI'
        },
        {
          'id': 'android/display',
          'label': '屏幕显示',
          'source': 'Android 设置',
          'package': 'com.android.settings',
          'activity': 'DisplaySettings',
          'action': 'android.settings.DISPLAY_SETTINGS'
        }
      ],
      'navigationAudio': {
        'available': available,
        'mode': 2,
        'modes': [
          {'value': 1, 'label': '自动混音'},
          {'value': 2, 'label': '导航混音'}
        ],
        'reason': '设备未提供可用的导航混音接口'
      }
    };
    final c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
    c.openSettings();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('tab-system')));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    return (c, g);
  }

  testWidgets('settings uses resource labels and launches selected entry',
      (t) async {
    final (_, g) = await open(t);
    expect(g.commands,
        contains(containsPair('action', 'refresh-system-settings')));
    await t.scrollUntilVisible(
        find.byKey(const ValueKey('system-setting-oem/wifi')), 350,
        scrollable: find
            .descendant(
                of: find.byKey(const PageStorageKey('system-settings-scroll')),
                matching: find.byType(Scrollable))
            .first);
    await t.pumpAndSettle();
    expect(find.text('无线网络'), findsOneWidget);
    expect(find.text('屏幕显示'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('system-setting-oem/wifi')));
    await t.pumpAndSettle();
    expect(g.commands.last, containsPair('action', 'open-system-setting'));
    expect(g.commands.last, containsPair('value', 'oem/wifi'));
    expect(t.takeException(), isNull);
  });

  testWidgets('navigation mixing controls stay retired', (t) async {
    final (_, g) = await open(t);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byKey(const ValueKey('navigation-audio-unavailable')),
        findsNothing);
    expect(g.commands.where((c) => c['action'] == 'navigation-audio-mode'),
        isEmpty);
  });
  testWidgets(
      'telemetry-only event preserves explicitly fetched settings catalog',
      (t) async {
    final (c, g) = await open(t);
    final catalog = c.native.value['systemSettings'];
    final event = Map<String, dynamic>.from(g.state)..remove('systemSettings');
    event['media'] = {'title': '新歌曲'};
    g.stream.add(event);
    await t.pumpAndSettle();
    expect(identical(c.native.value['systemSettings'], catalog), isTrue);
    await t.scrollUntilVisible(
        find.byKey(const ValueKey('system-setting-oem/wifi')), 350,
        scrollable: find
            .descendant(
                of: find.byKey(const PageStorageKey('system-settings-scroll')),
                matching: find.byType(Scrollable))
            .first);
    await t.pumpAndSettle();
    expect(find.text('无线网络'), findsOneWidget);
    expect((c.native.value['media'] as Map)['title'], '新歌曲');
  });

  group('无线 ADB 调试', () {
    Future<void> reveal(WidgetTester t, Finder finder) async {
      await t.scrollUntilVisible(finder, 240,
          scrollable: find
              .descendant(
                  of: find.byKey(const PageStorageKey('diagnostics-scroll')),
                  matching: find.byType(Scrollable))
              .first);
      await t.pumpAndSettle();
    }

    testWidgets('ready state shows the adb connect address', (t) async {
      final (_, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': true,
        'port': 5555,
        'portProperty': '5555',
        'adbEnabled': true,
        'listening': true,
        'address': '192.168.22.18:5555',
        'state': 'ready',
        'reason': '',
        'attempt': 1,
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      expect(find.textContaining('已就绪'), findsOneWidget);
      expect(
          find.text('adbd 已在 5555 端口监听 · adb connect 192.168.22.18:5555'),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('wireless-adb-install-bridge')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('blocked state surfaces the system reason', (t) async {
      final (_, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': true,
        'state': 'blocked',
        'reason': '系统未允许设置调试端口，需要 USB 连接后执行一次 adb tcpip 5555',
        'attempt': 6,
        'address': '192.168.22.18:5555',
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      expect(find.textContaining('被系统拦下'), findsOneWidget);
      expect(find.textContaining('adb tcpip 5555'), findsOneWidget);
      expect(find.text('已尝试 6 次'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('missing bridge prompts user and exposes install button',
        (t) async {
      final (_, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': false,
        'bridge': false,
        'state': 'missing',
        'reason': '未安装无线 ADB 桥组件',
        'port': 5555,
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      expect(find.textContaining('缺少桥组件'), findsOneWidget);
      final installBtn = find.byKey(const ValueKey('wireless-adb-install-bridge'));
      await reveal(t, installBtn);
      expect(installBtn, findsOneWidget);
      await t.tap(installBtn);
      await t.pumpAndSettle();
      expect(g.commands.last,
          containsPair('action', 'wireless-adb-install-bridge'));

      // Tapping run while bridge is missing opens the install guide sheet too.
      final runBtn = find.byKey(const ValueKey('wireless-adb-run'));
      await reveal(t, runBtn);
      await t.tap(runBtn);
      await t.pumpAndSettle();
      final dialogInstall =
          find.byKey(const ValueKey('wireless-adb-dialog-install'));
      expect(dialogInstall, findsOneWidget);
      await t.tap(dialogInstall);
      await t.pumpAndSettle();
      expect(g.commands.last,
          containsPair('action', 'wireless-adb-install-bridge'));
      expect(t.takeException(), isNull);
    });

    testWidgets('toggle and manual run send the exact actions', (t) async {
      final (_, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': false,
        'bridge': true,
        'state': 'off',
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      await reveal(t, find.byKey(const ValueKey('wireless-adb-enabled')));
      await t.tap(find.byKey(const ValueKey('wireless-adb-enabled')));
      await t.pumpAndSettle();
      expect(g.commands.last, containsPair('action', 'wireless-adb-enabled'));
      expect(g.commands.last, containsPair('enabled', true));
      await reveal(t, find.byKey(const ValueKey('wireless-adb-run')));
      await t.tap(find.byKey(const ValueKey('wireless-adb-run')));
      await t.pumpAndSettle();
      expect(g.commands.last, containsPair('action', 'wireless-adb-run'));
      expect(
          find.byKey(const ValueKey('wireless-adb-dialog-install')), findsNothing);
      expect(t.takeException(), isNull);
    });
  });
}
