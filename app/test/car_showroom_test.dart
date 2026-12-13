import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/widgets/car_showroom_page.dart';
import 'package:uni_launcher/platform/native_gateway.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'fake_gateway.dart';

class _ShowroomFakeGateway extends FakeGateway {
  final List<int> pages = [];
  @override
  Future<void> setDesktopPage(int page) async => pages.add(page);
}

class _ShowroomAndroidGateway extends AndroidGateway {
  final FakeGateway fake = FakeGateway();
  @override
  Future<Map<String, dynamic>> bootstrap() => fake.bootstrap();
  @override
  Future<Map<String, dynamic>?> prelude() => fake.prelude();
  @override
  Stream<Map<String, dynamic>> get events => fake.events;
  @override
  Future<void> action(String action, {String? value, String? zone, bool? enabled}) =>
      fake.action(action, value: value, zone: zone, enabled: enabled);
  @override
  Future<void> save(String value) => fake.save(value);
  @override
  Future<void> setDesktopPage(int page) async {}
}

void main() {
  testWidgets('showroom retries a renderer initialization failure', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    const channel = MethodChannel('xyz.i4o.uni.launcher/showroom');
    var attempts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'create') {
        attempts++;
        if (attempts == 1) {
          throw PlatformException(code: 'showroom_unavailable', message: 'GL init failed');
        }
        return {'textureId': 42, 'model': '01', 'paint': 0, 'triangles': 10};
      }
      return null;
    });
    final gateway = _ShowroomAndroidGateway();
    final c = LauncherController(gateway);
    await c.initialize();
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
        home: Scaffold(body: CarShowroomPage(controller: c))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(attempts, 1);
    expect(find.byKey(const ValueKey('car-showroom-texture')), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(attempts, 2);
    expect(find.byKey(const ValueKey('car-showroom-texture')), findsOneWidget);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall(
        'rendererFailed', {'textureId': 42, 'reason': 'RENDER_FRAME_FAILED'},
      )),
      (_) {},
    );
    await t.pump();
    expect(find.byKey(const ValueKey('car-showroom-texture')), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(attempts, 3);
    expect(find.byKey(const ValueKey('car-showroom-texture')), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
    await gateway.fake.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });

  Future<(LauncherController, _ShowroomFakeGateway)> boot(
      WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = _ShowroomFakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await t.pumpWidget(LauncherApp(controller: c));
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

  testWidgets('driving changes do not switch the selected page', (t) async {
    final (c, gateway) = await boot(t);
    await c.switchPage(LauncherController.showroomPage);
    gateway.state['demo'] = false;
    void reportSpeed(double speed) {
      gateway.state['vehicle'] = {
        'connected': true,
        'fields': {
          'speed': {'valid': true, 'value': speed},
          'gear': {'valid': true, 'value': 'D'}
        }
      };
      gateway.stream.add(Map.of(gateway.state));
    }

    reportSpeed(10);
    await t.pump();
    expect(c.page, LauncherController.showroomPage);
    await c.switchPage(0);
    reportSpeed(0);
    await t.pump(const Duration(seconds: 3));
    expect(c.page, 0);
    c.simulateDriveStart();
    c.simulateDriveStop();
    await t.pump(const Duration(seconds: 3));
    expect(c.page, 0);
  });

  testWidgets('cluster omits unavailable vehicle status indicators', (t) async {
    final (_, gateway) = await boot(t);
    gateway.state['demo'] = false;
    gateway.state['vehicle'] = {'connected': true, 'fields': {}};
    gateway.stream.add(Map.of(gateway.state));
    await t.pump();
    expect(find.byKey(const ValueKey('showroom-energy-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('showroom-gear-pill')), findsNothing);
    expect(find.byKey(const ValueKey('showroom-cluster-icons')), findsNothing);
  });

  testWidgets('showroom energy opens and closes the vehicle overview', (t) async {
    final (c, g) = await boot(t);
    g.state['demo'] = false;
    g.state['vehicle'] = {'connected': true, 'fields': {
      'pressureFrontLeft': {'valid': true, 'value': 2.42, 'unit': 'bar',
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch},
      'driverVent': {'valid': true, 'value': 2, 'unit': '档',
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch},
    }};
    g.stream.add(Map.of(g.state));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('showroom-energy-button')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(c.showroomInfoMode.value, isTrue);
    expect(find.byKey(const ValueKey('showroom-vehicle-overview')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('vehicle-interior-background')), findsNothing);
    expect(find.descendant(
      of: find.byKey(const ValueKey('showroom-overview-tyre-左前')),
      matching: find.text('2.42')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('showroom-overview-主驾通风'))).data, '2 档');
    expect(find.text('车辆信息'), findsWidgets);
    await t.tap(find.byTooltip('关闭车辆信息'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    expect(c.showroomInfoMode.value, isFalse);
    expect(find.byKey(const ValueKey('showroom-vehicle-overview')), findsNothing);
  });

  testWidgets('energy on card pages retains the vehicle sheet', (t) async {
    final (c, _) = await boot(t);
    await t.tap(find.byKey(const ValueKey('showroom-to-cards')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('showroom-energy-button')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-vehicle-overview')), findsNothing);
    expect(find.byTooltip('关闭车辆信息'), findsOneWidget);
    expect(c.showroomInfoMode.value, isFalse);
    await t.tap(find.byTooltip('关闭车辆信息'));
    await t.pumpAndSettle();
  });

  testWidgets('overview labels demo data and does not invent live readings', (t) async {
    final (_, g) = await boot(t);
    final now = DateTime.now().millisecondsSinceEpoch;
    g.state['demo'] = true;
    g.state['vehicle'] = {'connected': true, 'simulated': true, 'fields': {
      'pressureFrontLeft': {'valid': true, 'value': 2.42, 'unit': 'bar', 'updatedAtMs': now},
    }};
    g.stream.add(Map.of(g.state));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('showroom-energy-button')));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('演示数据'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('showroom-overview-tyre-左前')),
        matching: find.text('2.42')), findsOneWidget);
    g.state['demo'] = false;
    g.state['vehicle'] = {'connected': false, 'fields': {}};
    g.stream.add(Map.of(g.state));
    await t.pump();
    expect(find.text('演示数据'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('showroom-overview-tyre-左前')),
        matching: find.text('—')), findsOneWidget);
  });

  testWidgets('launches on Lynk & Co 01 showroom page 0 and switches to cards',
      (t) async {
    final (c, g) = await boot(t);
    expect(c.page, LauncherController.showroomPage);
    expect(find.byKey(const ValueKey('car-showroom-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-showroom')), findsOneWidget);
    // 日期下已移除车型铭牌，默认也不常驻显示车型/车漆配置浮层
    expect(find.text('LYNK & CO 05'), findsNothing);
    expect(find.text('LYNK & CO 01'), findsNothing);
    expect(find.byKey(const ValueKey('showroom-config-sheet')), findsNothing);

    // 长按 3D 车模原地呼出「爱车配置」浮层
    await t.longPress(find.byKey(const ValueKey('car-showroom-stage')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-config-sheet')), findsOneWidget);

    // 默认 05+ 色板：探索绿 / 领克灰 / 珍珠白 / 极夜黑
    for (final name in const ['探索绿', '领克灰', '珍珠白', '极夜黑']) {
      expect(find.byKey(ValueKey('paint-$name')), findsOneWidget);
    }
    // 支持在 05（默认）与 01 车型之间切换，且色板随车型切换
    await t.tap(find.byKey(const ValueKey('showroom-model-01')));
    await t.pumpAndSettle();
    for (final name in const ['领克灰', '珍珠白', '极夜黑']) {
      expect(find.byKey(ValueKey('paint-$name')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('paint-旷野绿')), findsNothing);
    // 支持手动切换动力版本（纯油 / PHEV）并实时同步到顶栏状态条
    await t.tap(find.byKey(const ValueKey('showroom-powertrain-ice')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-energy-ev')), findsNothing);
    expect(find.byKey(const ValueKey('showroom-energy-fuel')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('showroom-powertrain-phev')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-energy-ev')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('showroom-powertrain-auto')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('showroom-model-05')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('paint-珍珠白')));
    await t.tap(find.byKey(const ValueKey('paint-探索绿')));
    await t.tap(find.byKey(const ValueKey('showroom-config-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-config-sheet')), findsNothing);

    await t.tap(find.byKey(const ValueKey('showroom-to-cards')));
    await t.pumpAndSettle();
    expect(c.page, 0);
    expect(g.pages.last, 0);
    // 切到卡片页后，续航信息仍然常驻。
    expect(find.byKey(const ValueKey('showroom-energy-button')), findsOneWidget);

    c.homeFirst();
    await t.pumpAndSettle();
    expect(c.page, c.defaultPageIndex);

    await t.tap(find.byKey(const ValueKey('page-showroom')));
    await t.pumpAndSettle();
    expect(c.page, LauncherController.showroomPage);
  });

  testWidgets('entering edit mode from showroom moves to first card page',
      (t) async {
    final (c, _) = await boot(t);
    expect(c.page, LauncherController.showroomPage);
    c.beginEdit();
    await t.pumpAndSettle();
    expect(c.editing, isTrue);
    expect(c.page, 0);
  });

  testWidgets('demo mode shows door test controls and hold-to-open trunk works',
      (t) async {
    await boot(t);
    // 演示模式下门控模拟条默认可见
    expect(find.byKey(const ValueKey('showroom-door-debug')), findsOneWidget);
    expect(find.byKey(const ValueKey('showroom-door-alert')), findsNothing);

    // 功能 1：点按模拟车门开关
    await t.tap(find.byKey(const ValueKey('showroom-door-左前')));
    await t.pumpAndSettle();
    expect(find.text('未关：左前门'), findsOneWidget);

    // 模拟灯光控制仍可操作，但顶部不再显示灯光状态图标。
    await t.tap(find.byKey(const ValueKey('showroom-door-近光')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-lights-low-on')), findsNothing);
    await t.tap(find.byKey(const ValueKey('showroom-door-远光')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-lights-high-on')), findsNothing);

    // 功能 2：长按 700ms 后备箱按钮打开尾门
    final trunkFinder = find.byKey(const ValueKey('showroom-hold-trunk'));
    expect(trunkFinder, findsOneWidget);
    final gesture = await t.startGesture(t.getCenter(trunkFinder));
    for (int i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await gesture.up();
    await t.pumpAndSettle();
    expect(find.text('未关：左前门 · 尾门'), findsOneWidget);
    expect(find.text('长按关尾门'), findsOneWidget);

    // 收起模拟条，并验证长按铭牌可重新唤出
    await t.tap(find.byKey(const ValueKey('showroom-door-debug-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-door-debug')), findsNothing);

    await t.longPress(find.byKey(const ValueKey('showroom-badge')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-door-debug')), findsOneWidget);
  });

  testWidgets('live vehicle 5-door signals update showroom open/close states',
      (t) async {
    final (c, g) = await boot(t);
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic> field(bool open) => {
          'valid': true,
          'value': open,
          'updatedAtMs': now,
        };

    // 切到非演示（实车）模式，推入 5 门组合状态：左前 + 右后 + 尾门打开
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'doorFrontLeft': field(true),
          'doorFrontRight': field(false),
          'doorRearLeft': field(false),
          'doorRearRight': field(true),
          'tailgateOpen': field(true),
        },
      },
    });
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('showroom-door-debug')), findsNothing);
    expect(find.text('未关：左前门 · 右后门 · 尾门'), findsOneWidget);
    expect(find.text('长按关尾门'), findsOneWidget);

    // 5 门全部打开
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'doorFrontLeft': field(true),
          'doorFrontRight': field(true),
          'doorRearLeft': field(true),
          'doorRearRight': field(true),
          'tailgateOpen': field(true),
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.text('未关：左前门 · 右前门 · 左后门 · 右后门 · 尾门'), findsOneWidget);

    // 5 门全部关闭，提示自动收起
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'doorFrontLeft': field(false),
          'doorFrontRight': field(false),
          'doorRearLeft': field(false),
          'doorRearRight': field(false),
          'tailgateOpen': field(false),
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-door-alert')), findsNothing);
    expect(find.text('长按开尾门'), findsOneWidget);
  });

  testWidgets('top-left HUD adapts between ICE single gauge and PHEV dual gauges',
      (t) async {
    final (_, g) = await boot(t);
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic> numField(double v, String unit) => {
          'valid': true,
          'value': v,
          'unit': unit,
          'unitVerified': true,
          'updatedAtMs': now,
        };

    // 纯油车：仅 fuelPercent + range 有效 → 单油量区块
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'range': numField(418, 'km'),
          'fuelPercent': numField(65, '%'),
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-energy-ev')), findsNothing);
    expect(find.byKey(const ValueKey('showroom-energy-fuel')), findsOneWidget);
    expect(find.text('418 km'), findsOneWidget);

    // PHEV 插混：batteryPercent + electricRange + fuelPercent + range → 电/油双小块并排
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'range': numField(556, 'km'),
          'electricRange': numField(68, 'km'),
          'batteryPercent': numField(76, '%'),
          'fuelPercent': numField(62, '%'),
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-energy-ev')), findsOneWidget);
    expect(find.byKey(const ValueKey('showroom-energy-fuel')), findsOneWidget);
    expect(find.text('68 km'), findsOneWidget);
    expect(find.text('488 km'), findsOneWidget);

    // 左下角 2×2 四轮胎压显示与低胎压 (< 1.85 bar) 告警
    g.stream.add({
      ...g.state,
      'demo': false,
      'vehicle': {
        'connected': true,
        'fields': {
          'pressureFrontLeft': numField(2.41, 'bar'),
          'pressureFrontRight': numField(1.78, 'bar'),
          'pressureRearLeft': numField(2.44, 'bar'),
          'pressureRearRight': numField(2.46, 'bar'),
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-tpms-grid')), findsOneWidget);
    expect(find.text('2.41'), findsOneWidget);
    expect(find.text('1.78'), findsOneWidget);
    expect(find.text('胎压异常'), findsOneWidget);
  });

  testWidgets('demo D-drive start switches to page 0 and stop returns to showroom',
      (t) async {
    final (c, _) = await boot(t);
    expect(c.page, LauncherController.showroomPage);

    // 点「D档起步」自动滑到第 1 页，并出现顶栏「模拟停稳」按钮
    await t.tap(find.byKey(const ValueKey('showroom-door-D档起步')));
    await t.pumpAndSettle();
    expect(c.page, 0);
    expect(find.byKey(const ValueKey('showroom-demo-stop')), findsOneWidget);

    // 点「模拟停稳」2 秒防抖后自动滑回 3D 车模页
    await t.tap(find.byKey(const ValueKey('showroom-demo-stop')));
    await t.pump(const Duration(seconds: 1));
    expect(c.page, 0);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(c.page, LauncherController.showroomPage);
  });
}
