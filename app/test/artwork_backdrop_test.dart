import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/widgets/artwork_backdrop.dart';

import 'fake_gateway.dart';

void main() {
  testWidgets('铺满音乐卡用封面模糊底，关掉开关回玻璃底', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final c = LauncherController(g);
    await c.initialize();
    await c.switchPage(0);
    c.cards = [const LauncherCard('music-1', 'music', '音乐', 0, 0, 4, 4, 0)];
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    // 默认开着：点开卡片铺满后，背景层在。
    expect(c.appearance.artworkBackdrop, isTrue);
    await t.tap(find.byKey(const ValueKey('music-card-open-panel')).first);
    await t.pumpAndSettle();
    expect(find.byType(ArtworkBackdrop), findsOneWidget);
    // 关掉：整层退回原来的半透明底，不应再有模糊层。
    c.setAppearance(c.appearance.copyWith(artworkBackdrop: false));
    await t.pumpAndSettle();
    expect(find.byType(ArtworkBackdrop), findsNothing);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await g.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
}
