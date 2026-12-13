import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/clock_weather_card.dart';
import 'package:uni_launcher/widgets/weather_icon.dart';

/// 2026-11-13 实车反馈：右下天气块被放大到卡高 1/3 后「太大了」，要退回放大前
/// 的一档。这条用例把「图标相对卡高」钉在一个窄区间里，再放大就会红。
void main() {
  const native = {
    'weather': {
      'available': true,
      'condition': '多云',
      'temperature': 24,
      'city': '杭州',
      'night': false,
    }
  };

  testWidgets('时间天气卡去掉冗余卡头并放大天气信息占比，编辑态不隐藏天气', (t) async {
    const card = LauncherCard('clock', 'clockWeather', '时间', 0, 0, 4, 4, 0);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 600,
                    height: 420,
                    child: ClockWeatherCard(
                        card: card, native: native, editing: false))))));
    await t.pump();
    // 冗余的「时间天气」卡头标题不再出现。
    expect(find.text('时间天气'), findsNothing);
    final icon = t.widget<WeatherIcon>(find.byType(WeatherIcon));
    // 天气图标与温度作为双焦点呈现，尺寸清晰易读且不越界。
    expect(icon.size, greaterThan(420 * .18));
    expect(icon.size, lessThan(420 * .32));
    expect(find.text('24°'), findsOneWidget);
    expect(find.text('多云'), findsOneWidget);
    expect(find.text('杭州'), findsOneWidget);

    // 零位移编辑态下天气区保持可见、不消失。
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 600,
                    height: 420,
                    child: ClockWeatherCard(
                        card: card, native: native, editing: true))))));
    await t.pump();
    expect(find.byType(WeatherIcon), findsOneWidget);
    expect(find.text('24°'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
