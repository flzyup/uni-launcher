import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/card_layout.dart';
import 'package:uni_launcher/platform/audio_spectrum.dart';
import 'package:uni_launcher/screens/launcher_shell.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/audio_spectrum.dart';
import 'package:uni_launcher/widgets/lyrics_view.dart';
import 'fake_gateway.dart';

void main() {
  testWidgets(
      'LauncherShell keeps Desktop TickerMode, MediaProgress, AudioSpectrum, and LyricsView running during AppLifecycleState.inactive',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final controller = LauncherController(gateway);
    await controller.initialize();
    controller.cards = const [
      LauncherCard('m', 'music', '音乐', 8, 0, 4, 6, 0),
    ];
    await controller.switchPage(0);
    final now = DateTime.now().millisecondsSinceEpoch;
    gateway.stream.add({
      ...gateway.state,
      'demo': false,
      'media': {
        'available': true,
        'playing': true,
        'source': 'com.android.bluetooth',
        'title': '有时候',
        'artist': '梁咏琪',
        'collection': '最爱梁咏琪',
        'durationMs': 180000,
        'positionMs': 1000,
        'positionKnown': true,
        'sampledAtMs': now,
        'speed': 1.0,
        'lyrics': '[00:00.00]第一句歌词\n[00:02.00]第二句歌词\n[00:05.00]第三句歌词',
      },
    });
    addTearDown(() async {
      TestWidgetsFlutterBinding.instance
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(const SizedBox());
      controller.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await t.pumpWidget(MaterialApp(
      theme: launcherTheme(SurfaceStyle.from(const Appearance(), true)),
      home: LauncherShell(controller: controller),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    final lyricsContext = t.element(find.byType(LyricsView));
    final spectrumContext = t.element(find.byType(AudioSpectrum));
    expect(TickerMode.valuesOf(lyricsContext).enabled, isTrue);
    expect(TickerMode.valuesOf(spectrumContext).enabled, isTrue);
    expect(AudioSpectrumService.shared.activeConsumers, greaterThan(0));

    // Simulate Android 9 VirtualDisplay / overlay taking focus while Home stays visible.
    TestWidgetsFlutterBinding.instance
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();

    expect(TickerMode.valuesOf(lyricsContext).enabled, isTrue,
        reason: 'Embedded map or dock focus (inactive) must not freeze desktop cards');
    expect(TickerMode.valuesOf(spectrumContext).enabled, isTrue);
    expect(AudioSpectrumService.shared.activeConsumers, greaterThan(0),
        reason: 'AudioSpectrum capture demand must stay active during inactive');

    final progressBefore = t.widget<Slider>(find.byType(Slider)).value;
    await t.pump(const Duration(seconds: 2));
    final progressAfter = t.widget<Slider>(find.byType(Slider)).value;
    expect(progressAfter, greaterThan(progressBefore),
        reason: 'MediaProgress should keep advancing during AppLifecycleState.inactive');

    // Full backgrounding (paused) must still suspend desktop tickers and spectrum demand.
    TestWidgetsFlutterBinding.instance
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(TickerMode.valuesOf(lyricsContext).enabled, isFalse);
    expect(AudioSpectrumService.shared.activeConsumers, 0);
  });
}
