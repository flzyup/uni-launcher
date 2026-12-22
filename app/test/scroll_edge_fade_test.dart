import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/widgets/scroll_edge_fade.dart';

import 'fake_gateway.dart';

void main() {
  testWidgets('overflowing list fades the edges that still have more content',
      (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 200,
          child: ScrollEdgeFade(
            fadeExtent: 24,
            child: _TallList(),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsOneWidget);

    await t.drag(find.byType(ListView), const Offset(0, -800));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsOneWidget);

    await t.drag(find.byType(ListView), const Offset(0, 2000));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsOneWidget);
  });

  testWidgets('overflowing grid fades the clipped bottom edge', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 220,
          width: 320,
          child: ScrollEdgeFade(
            fadeExtent: 24,
            child: GridView.builder(
              itemCount: 24,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisExtent: 72,
              ),
              itemBuilder: (_, i) => Center(child: Text('app $i')),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsOneWidget);
  });

  testWidgets('overflowing grid fades at rest before any drag', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 220,
          width: 320,
          child: ScrollEdgeFade(
            fadeExtent: 24,
            child: GridView.builder(
              itemCount: 24,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisExtent: 72,
              ),
              itemBuilder: (_, i) => Center(child: Text('app $i')),
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsOneWidget);
  });

  testWidgets('settings and all-apps overflow show the shared edge fade',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    g.state['apps'] = [
      for (var i = 0; i < 40; i++)
        {
          'id': 'app.$i/.Main',
          'package': 'app.$i',
          'label': '应用$i',
          'enabled': true,
          'launchable': true,
        }
    ];
    final c = LauncherController(g);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    c.openSettings();
    await t.pumpAndSettle();
    c.tab('system');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsWidgets);
    c.homeFirst();
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('all-apps')));
    await t.pumpAndSettle();
    final grid = t.state<ScrollableState>(find.descendant(
        of: find.byKey(const ValueKey('apps-enabled-grid')),
        matching: find.byType(Scrollable)));
    expect(grid.position.maxScrollExtent, greaterThan(0),
        reason: '全部应用网格需要溢出才能验证底部渐隐');
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('apps-enabled-grid')),
            matching: find.byKey(const ValueKey('scroll-edge-fade'))),
        findsNothing);
    expect(
        find.ancestor(
            of: find.byKey(const ValueKey('apps-enabled-grid')),
            matching: find.byKey(const ValueKey('scroll-edge-fade'))),
        findsOneWidget);
    final gridRect = t.getRect(find.byKey(const ValueKey('apps-enabled-grid')));
    final fadeRect =
        t.getRect(find.byKey(const ValueKey('scroll-edge-fade')).last);
    final pageRect =
        t.getRect(find.byKey(const ValueKey('apps-page-material')));
    // ignore: avoid_print
    print(
        'apps grid=$gridRect fade=$fadeRect page=$pageRect max=${grid.position.maxScrollExtent} viewport=${grid.position.viewportDimension}');
    expect(fadeRect.bottom, closeTo(gridRect.bottom, 1));
    expect(gridRect.bottom, lessThanOrEqualTo(pageRect.bottom + 1));
  });

  testWidgets('short list that fits keeps a hard edge', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 200,
          child: ScrollEdgeFade(
            fadeExtent: 24,
            child: _ShortList(),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scroll-edge-fade')), findsNothing);
  });
}

class _TallList extends StatelessWidget {
  const _TallList();

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        for (var i = 0; i < 20; i++)
          SizedBox(height: 40, child: Text('row $i')),
      ],
    );
  }
}

class _ShortList extends StatelessWidget {
  const _ShortList();

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: const [
        SizedBox(height: 40, child: Text('only')),
      ],
    );
  }
}
