import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/l10n/uni_l10n.dart';

void main() {
  tearDown(() {
    final binding = TestWidgetsFlutterBinding.instance;
    binding.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    UniL10n.apply(const Locale('zh'));
  });

  test('chinese stays the source string', () {
    UniL10n.apply(const Locale('zh'));
    expect(l10n('壁纸库'), '壁纸库');
    expect(l10n('关闭'), '关闭');
    expect(l10n('Page 2'), 'Page 2');
  });

  test('english uses the system language table', () {
    UniL10n.apply(const Locale('en'));
    expect(l10n('壁纸库'), 'Wallpapers');
    expect(l10n('关闭'), 'Close');
    expect(l10n('星期六'), 'Saturday');
    expect(l10n('第 2 页'), 'Page 2');
    expect(l10n('最近按键：OK'), 'Last key: OK');
  });

  testWidgets('visible text follows a system language change', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    await tester.pumpWidget(SystemLocaleScope(
        child: Builder(
            builder: (context) => const Directionality(
                textDirection: TextDirection.ltr,
                child: _Sample()))));
    expect(find.text('壁纸库'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    await tester.pump();
    expect(find.text('Wallpapers'), findsOneWidget);
  });
}

class _Sample extends StatelessWidget {
  const _Sample();

  @override
  Widget build(BuildContext context) => Text(l10n('壁纸库'));
}
