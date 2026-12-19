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
          find.text(
              '无线 ADB 已开启 · 5555 端口监听 · adb connect 192.168.22.18:5555'),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('wireless-adb-open-plugins')), findsNothing);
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

    testWidgets('missing plugin jumps to the desktop plugin list', (t) async {
      final (c, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': false,
        'bridge': false,
        'state': 'missing',
        'reason': '未安装无线 ADB 插件',
        'port': 5555,
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      expect(find.textContaining('缺少插件'), findsOneWidget);
      final pluginsBtn =
          find.byKey(const ValueKey('wireless-adb-open-plugins'));
      await reveal(t, pluginsBtn);
      expect(pluginsBtn, findsOneWidget);
      await t.tap(pluginsBtn);
      await t.pumpAndSettle();
      expect(c.settingsTab, 'plugins');
      expect(find.byKey(const ValueKey('plugin-wireless-adb')), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-install-wireless-adb')),
          findsOneWidget);

      await t.tap(find.byKey(const ValueKey('plugin-install-wireless-adb')));
      await t.pumpAndSettle();
      expect(g.commands.last, containsPair('action', 'plugin-install'));
      expect(g.commands.last, containsPair('value', 'wireless-adb'));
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
      expect(find.byKey(const ValueKey('plugin-wireless-adb')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('turning the switch on without the plugin opens plugins',
        (t) async {
      final (c, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': false,
        'bridge': false,
        'state': 'missing',
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      await reveal(t, find.byKey(const ValueKey('wireless-adb-enabled')));
      await t.tap(find.byKey(const ValueKey('wireless-adb-enabled')));
      await t.pumpAndSettle();
      expect(g.commands.any((entry) =>
          entry['action'] == 'wireless-adb-enabled' && entry['enabled'] == true),
          isTrue);
      expect(c.settingsTab, 'plugins');
      expect(c.focusedPlugin, 'wireless-adb');
      expect(find.byKey(const ValueKey('plugin-wireless-adb')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('plugin list can uninstall the wireless ADB plugin', (t) async {
      final (c, g) = await open(t);
      g.state['wirelessAdb'] = {
        'enabled': false,
        'bridge': true,
        'state': 'off',
        'plugins': [
          {
            'id': 'wireless-adb',
            'name': '无线 ADB',
            'package': 'xyz.i4o.uni.adbbridge',
            'installed': true,
            'summary': '开启车机无线 ADB 调试端口，供电脑 adb connect 使用',
          }
        ],
      };
      g.stream.add(Map.of(g.state));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tab-plugins')));
      await t.pumpAndSettle();
      expect(c.settingsTab, 'plugins');
      expect(find.byKey(const ValueKey('plugin-uninstall-wireless-adb')),
          findsOneWidget);
      await t.tap(find.byKey(const ValueKey('plugin-uninstall-wireless-adb')));
      await t.pumpAndSettle();
      expect(g.commands.last, containsPair('action', 'plugin-uninstall'));
      expect(g.commands.last, containsPair('value', 'wireless-adb'));
      expect(t.takeException(), isNull);
    });
  });
}
