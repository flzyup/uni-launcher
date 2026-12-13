import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/widgets/dock_background_contrast.dart';

void main() {
  testWidgets('samples the visible backdrop and responds to changes', (tester) async {
    ValueNotifier<bool?>? contrast;
    Widget scene(Color color) => Directionality(
        textDirection: TextDirection.ltr,
        child: DockBackgroundContrast(
            enabled: true,
            background: ColoredBox(color: color),
            child: Builder(builder: (context) {
              contrast = DockBackgroundContrast.maybeOf(context);
              return const SizedBox.expand();
            })));

    await tester.pumpWidget(scene(Colors.black));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(contrast?.value, isTrue);

    await tester.pumpWidget(scene(Colors.white));
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(contrast?.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
