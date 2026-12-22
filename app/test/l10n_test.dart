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
    expect(l10n('主题外观'), 'Theme Appearance');
    expect(l10n('壁纸屏保'), 'Wallpaper & Screensaver');
    expect(l10n('屏保模式'), 'Screensaver');
    expect(l10n('视频'), 'Video');
    expect(l10n('3分钟'), '3 min');
    expect(l10n('12月19日 Saturday'), '12/19 Saturday');
    expect(l10n('负一屏纯净'), 'Clean Minus One');
    expect(l10n('暂无播放'), 'Nothing playing');
    expect(l10n('等待媒体会话'), 'Waiting for a media session');
    expect(l10n('等待媒体播放'), 'Waiting for playback');
    expect(l10n('示例数据'), 'Sample data');
    expect(l10n('未启用'), 'Not enabled');
    expect(l10n('桌面缓存'), 'Launcher cache');
    expect(l10n('等待地图容器就绪'), 'Waiting for the map container');
    expect(l10n('车辆演示数据'), 'Vehicle demo data');
    expect(l10n('33 个应用'), '33 apps');
    expect(l10n('已投射 · HDMI · ID 2 · 尚未拿到曲目'),
        'Projected · HDMI · ID 2 · No track yet');
  });

  testWidgets('visible text follows a system language change', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    await tester.pumpWidget(SystemLocaleScope(
        child: Builder(
            builder: (context) => const Directionality(
                textDirection: TextDirection.ltr, child: _Sample()))));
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
