import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/widgets/car_showroom_page.dart';
import 'fake_gateway.dart';

class _ShowroomFakeGateway extends FakeGateway {
  final List<int> pages = [];
  @override
  Future<void> setDesktopPage(int page) async => pages.add(page);
}

void main() {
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

  testWidgets('launches on Lynk & Co 01 showroom page 0 and switches to cards',
      (t) async {
    final (c, g) = await boot(t);
    expect(c.page, LauncherController.showroomPage);
    expect(find.byKey(const ValueKey('car-showroom-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-showroom')), findsOneWidget);
    expect(find.text('LYNK & CO 05'), findsOneWidget);

    // 默认 05+ 色板：探索绿 / 领克灰 / 珍珠白 / 极夜黑
    for (final name in const ['探索绿', '领克灰', '珍珠白', '极夜黑']) {
      expect(find.byKey(ValueKey('paint-$name')), findsOneWidget);
    }
    // 支持在 05（默认）与 01 车型之间切换，且色板随车型切换
    await t.tap(find.byKey(const ValueKey('showroom-model-01')));
    await t.pumpAndSettle();
    expect(find.text('LYNK & CO 01'), findsOneWidget);
    for (final name in const ['领克灰', '珍珠白', '极夜黑', '旷野绿']) {
      expect(find.byKey(ValueKey('paint-$name')), findsOneWidget);
    }
    await t.tap(find.byKey(const ValueKey('paint-旷野绿')));
    await t.tap(find.byKey(const ValueKey('showroom-model-05')));
    await t.pumpAndSettle();
    expect(find.text('LYNK & CO 05'), findsOneWidget);

    // 领克灰基准色：参照官方 CarPaint_Grey 金属银灰（带微妙冷蓝调，不发暗成黑炭也不发白）
    final argb = kShowroomGreyPaint.toARGB32();
    final red = (argb >> 16) & 0xff,
        green = (argb >> 8) & 0xff,
        blue = argb & 0xff;
    expect(red, inInclusiveRange(0x60, 0x88));
    expect(green, greaterThanOrEqualTo(red));
    expect(blue, greaterThanOrEqualTo(green));
    await t.tap(find.byKey(const ValueKey('paint-珍珠白')));
    await t.tap(find.byKey(const ValueKey('paint-探索绿')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('showroom-to-cards')));
    await t.pumpAndSettle();
    expect(c.page, 0);
    expect(g.pages.last, 0);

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

    // 大灯远/近光状态模拟切换
    expect(find.byKey(const ValueKey('showroom-lights-indicator')), findsNothing);
    await t.tap(find.byKey(const ValueKey('showroom-door-近光')));
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('showroom-lights-indicator')), findsOneWidget);
    expect(find.descendant(
        of: find.byKey(const ValueKey('showroom-lights-indicator')),
        matching: find.text('近光')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('showroom-door-远光')));
    await t.pumpAndSettle();
    expect(find.descendant(
        of: find.byKey(const ValueKey('showroom-lights-indicator')),
        matching: find.text('远光')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('showroom-door-远光')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('showroom-lights-indicator')), findsNothing);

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
}
