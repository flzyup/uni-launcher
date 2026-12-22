import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/cluster_layout.dart';
import 'package:uni_launcher/model/screen_saver.dart';
import 'package:uni_launcher/screens/launcher_shell.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/artwork_backdrop.dart';
import 'package:uni_launcher/widgets/canvas_scope.dart';
import 'package:uni_launcher/widgets/card_content.dart' show GlobalMusicPlayer;
import 'package:uni_launcher/widgets/scene_background.dart';
import 'package:uni_launcher/widgets/screen_saver_overlay.dart';
import 'package:uni_launcher/widgets/screen_saver_settings.dart';
import 'package:uni_launcher/widgets/spectrum_lyric_stage.dart';
import 'package:uni_launcher/widgets/spectrum_painter.dart';
import 'fake_gateway.dart';

Future<LauncherController> _makeController({
  Map<String, dynamic>? extraNative,
  Appearance? appearance,
}) async {
  final gw = FakeGateway();
  if (extraNative != null) {
    gw.state = {...gw.state, ...extraNative};
  }
  final c = LauncherController(gw);
  await c.initialize();
  if (appearance != null) {
    c.setAppearance(appearance);
  }
  return c;
}

Widget _wrap(LauncherController c, Widget child) {
  final style = SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
  return MaterialApp(
    theme: launcherTheme(style),
    home: Scaffold(body: CanvasScope(child: child)),
  );
}

void main() {
  group('ScreenSaverConfig', () {
    test('defaults match user requirements', () {
      const cfg = ScreenSaverConfig();
      expect(cfg.enabled, isTrue);
      expect(cfg.mode, ScreenSaverConfig.modeMinusOne);
      expect(cfg.timeoutMinutes, 1);
      expect(cfg.countdownEnabled, isTrue);
      expect(cfg.pauseDuringNavigation, isTrue);
      expect(cfg.dimPercent, 15);
      expect(cfg.burnInShift, isTrue);
      expect(cfg.showMediaOnClock, isTrue);
      expect(cfg.spectrumText, 'I Love UNI');
      expect(cfg.spectrumText, ScreenSaverConfig.defaultSpectrumText);
      expect(
          cfg.spectrumTextSource, ScreenSaverConfig.spectrumTextSourceLyrics);
    });

    test('switching from custom back to lyrics round-trips cleanly', () {
      final custom = const ScreenSaverConfig().copyWith(
        mode: ScreenSaverConfig.modeSpectrumText,
        spectrumText: 'My Custom Phrase',
        spectrumTextSource: ScreenSaverConfig.spectrumTextSourceCustom,
      );
      final backToLyrics = custom.copyWith(
        spectrumTextSource: ScreenSaverConfig.spectrumTextSourceLyrics,
      );
      final json = backToLyrics.toJson();
      expect(json['spectrumTextSource'],
          ScreenSaverConfig.spectrumTextSourceLyrics);
      final restored = ScreenSaverConfig.fromJson(json);
      expect(restored.spectrumTextSource,
          ScreenSaverConfig.spectrumTextSourceLyrics);
      expect(restored.spectrumUsesCustomText, isFalse);
      expect(restored.spectrumText, 'My Custom Phrase');
    });

    test('legacy nonempty spectrumText migrates to custom source', () {
      expect(
        ScreenSaverConfig.fromJson({'spectrumText': 'I love UNI'})
            .spectrumTextSource,
        ScreenSaverConfig.spectrumTextSourceCustom,
      );
      expect(
        ScreenSaverConfig.fromJson({
          'spectrumText': 'keep me',
          'spectrumTextSource': 'lyrics',
        }).spectrumTextSource,
        ScreenSaverConfig.spectrumTextSourceLyrics,
      );
      final custom = const ScreenSaverConfig().copyWith(
        spectrumText: 'I love UNI',
        spectrumTextSource: ScreenSaverConfig.spectrumTextSourceCustom,
      );
      expect(ScreenSaverConfig.fromJson(custom.toJson()), custom);
    });

    test('fromJson clamps invalid values and round-trips cleanly', () {
      final parsed = ScreenSaverConfig.fromJson({
        'enabled': false,
        'mode': 'musicPlayer',
        'clockStyle': 'tunnel',
        'clockPalette': 'cyber',
        'timeoutMinutes': 5,
        'countdownEnabled': false,
        'pauseDuringNavigation': false,
        'dimPercent': 120,
        'burnInShift': false,
        'showMediaOnClock': false,
      });
      expect(parsed.enabled, isFalse);
      expect(parsed.mode, ScreenSaverConfig.modeMusicPlayer);
      expect(parsed.clockStyle, ScreenSaverConfig.clockTunnel);
      expect(parsed.clockPalette, ScreenSaverConfig.clockPaletteCyber);
      expect(parsed.timeoutMinutes, 5);
      expect(parsed.effectiveTimeoutSeconds, 300);
      expect(parsed.countdownEnabled, isFalse);
      expect(parsed.pauseDuringNavigation, isFalse);
      expect(parsed.dimPercent, 80);
      expect(parsed.burnInShift, isFalse);
      expect(parsed.showMediaOnClock, isFalse);
      expect(ScreenSaverConfig.fromJson(parsed.toJson()), parsed);

      final thirtySec = const ScreenSaverConfig().copyWith(timeoutSeconds: 30);
      expect(thirtySec.effectiveTimeoutSeconds, 30);
      expect(thirtySec.toJson()['timeoutSeconds'], 30);
      expect(ScreenSaverConfig.fromJson(thirtySec.toJson()), thirtySec);
      expect(thirtySec.copyWith(timeoutSeconds: 180).timeoutMinutes, 3);
      expect(thirtySec.copyWith(timeoutSeconds: 180).timeoutSeconds, 0);

      final fallback = ScreenSaverConfig.fromJson({
        'mode': 'invalidMode',
        'clockStyle': 'invalidClock',
        'clockPalette': 'invalidPalette',
        'timeoutMinutes': 7,
        'dimPercent': -10,
      });
      expect(fallback.mode, ScreenSaverConfig.modeMinusOne);
      expect(ScreenSaverConfig.fromJson({'mode': 'musicLyrics'}).mode,
          ScreenSaverConfig.modeSpectrumText);
      expect(fallback.clockStyle, ScreenSaverConfig.clockGyro);
      expect(fallback.clockPalette, ScreenSaverConfig.clockPaletteTheme);
      expect(fallback.timeoutMinutes, 1);
      expect(fallback.dimPercent, 0);
    });

    test('spectrumText keeps spaces while typing and after restore', () {
      final typed =
          const ScreenSaverConfig().copyWith(spectrumText: 'I love UNI');
      expect(typed.spectrumText, 'I love UNI');
      expect(
        ScreenSaverConfig.fromJson({'spectrumText': 'I love UNI'}).spectrumText,
        'I love UNI',
      );
      expect(
        const ScreenSaverConfig().copyWith(spectrumText: 'hello ').spectrumText,
        'hello ',
      );
      expect(
        ScreenSaverConfig.fromJson(typed.toJson()).spectrumText,
        'I love UNI',
      );
    });

    test('Appearance omits default screenSaver and preserves overrides', () {
      const defaults = Appearance();
      expect(defaults.toJson().containsKey('screenSaver'), isFalse);

      final custom = defaults.copyWith(
        screenSaver: const ScreenSaverConfig(
          mode: ScreenSaverConfig.modeMusicPlayer,
          timeoutMinutes: 3,
          pauseDuringNavigation: false,
        ),
      );
      final restored = Appearance.fromJson(custom.toJson());
      expect(restored.screenSaver, custom.screenSaver);
    });

    test('isActiveNavigationGuidance distinguishes active route from browsing',
        () {
      expect(isActiveNavigationGuidance({}), isFalse);
      expect(
        isActiveNavigationGuidance({
          'navigation': {'active': true, 'navigating': false},
          'trafficLight': {'navigating': false},
        }),
        isFalse,
      );
      expect(
        isActiveNavigationGuidance({
          'trafficLight': {'navigating': true},
        }),
        isTrue,
      );
      expect(
        isActiveNavigationGuidance({
          'navigation': {'navigating': true},
        }),
        isTrue,
      );
    });
  });

  group('ScreenSaver overlays', () {
    testWidgets('countdown overlay shows animated digits and cancels on tap',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      var cancelled = 0;
      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverCountdownOverlay(
          digit: 3,
          onCancel: () => cancelled++,
        ),
      ));
      await t.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('screensaver-countdown-digit-3')),
          findsOneWidget);
      expect(find.text('即将进入屏保，轻触取消'), findsOneWidget);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverCountdownOverlay(
          digit: 2,
          onCancel: () => cancelled++,
        ),
      ));
      await t.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('screensaver-countdown-digit-2')),
          findsOneWidget);

      await t.tap(find.byKey(const ValueKey('screensaver-countdown')));
      await t.pump();
      expect(cancelled, 1);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('minusOne mode hides compact strip and wakes on tap',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      var wakes = 0;
      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config: const ScreenSaverConfig(mode: ScreenSaverConfig.modeMinusOne),
          onWake: () => wakes++,
        ),
      ));
      await t.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('screensaver-minus-one-content')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('minus1-strip-visibility')), findsNothing);
      final overlayBackground =
          t.widget<SceneBackground>(find.byType(SceneBackground));
      expect(overlayBackground.paintBackground, isFalse);
      expect(overlayBackground.animateDynamicWallpaper, isTrue);
      expect(overlayBackground.playVideoWallpaper, isFalse);

      await t.tap(find.byKey(const ValueKey('screensaver-mode-minusOne')));
      await t.pump();
      expect(wakes, 1);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('musicPlayer mode hides close button and source picker',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      var wakes = 0;
      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config:
              const ScreenSaverConfig(mode: ScreenSaverConfig.modeMusicPlayer),
          onWake: () => wakes++,
        ),
      ));
      await t.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('music-player-screensaver')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('card-focus-close')), findsNothing);
      expect(find.byKey(const ValueKey('media-app-picker')), findsNothing);
      expect(
          find.byKey(const ValueKey('music-player-source-app')), findsNothing);

      await t.tapAt(const Offset(800, 40));
      await t.pump();
      expect(wakes, 1);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('clock, lyrics, and pureBlack modes render and wake on tap',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController(extraNative: {
        'media': {
          'title': '星际航行',
          'artist': 'UNI FM',
          'lyricLine': '穿过夜色与海岸线',
          'lyrics': '[00:00.00]穿过夜色与海岸线',
          'playing': true,
        },
        'weather': {'city': '上海', 'temperature': 21, 'description': '晴'},
      });
      addTearDown(c.dispose);

      for (final mode in [
        ScreenSaverConfig.modeMinimalClock,
        ScreenSaverConfig.modeWallpaperClock,
        ScreenSaverConfig.modeSpectrumText,
        ScreenSaverConfig.modePureBlack,
      ]) {
        var wakes = 0;
        await t.pumpWidget(_wrap(
          c,
          ScreenSaverOverlay(
            controller: c,
            config: ScreenSaverConfig(mode: mode, dimPercent: 20),
            onWake: () => wakes++,
          ),
        ));
        await t.pump(const Duration(milliseconds: 100));
        expect(find.byKey(ValueKey('screensaver-mode-$mode')), findsOneWidget);
        if (mode == ScreenSaverConfig.modeSpectrumText) {
          expect(find.byKey(const ValueKey('screensaver-spectrum-text')),
              findsOneWidget);
          expect(find.text('穿'), findsOneWidget);
          final paint = t.widget<CustomPaint>(
              find.byKey(const ValueKey('screensaver-spectrum-paint')));
          final painter = paint.painter as SpectrumLyricPainter;
          expect(painter.style, c.appearance.spectrumStyle);
          expect(painter.ambientHero, isTrue);
          expect(painter.fadeX, closeTo(0.14, 0.001));
          final background =
              t.widget<SceneBackground>(find.byType(SceneBackground));
          expect(background.animateDynamicWallpaper, isTrue);
          expect(background.playVideoWallpaper, isFalse);
        }
        if (mode == ScreenSaverConfig.modeWallpaperClock) {
          expect(find.byKey(const ValueKey('screensaver-analog-clock')),
              findsOneWidget);
        }
        if (mode == ScreenSaverConfig.modeMinimalClock) {
          expect(find.byKey(const ValueKey('screensaver-minimal-orbs')),
              findsOneWidget);
        }
        await t.tap(find.byKey(ValueKey('screensaver-mode-$mode')));
        await t.pump();
        expect(wakes, 1, reason: 'mode=$mode should wake on tap');
      }
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('spectrum text screensaver follows settings spectrum style',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController(
        appearance: const Appearance(spectrumStyle: 'capsules'),
        extraNative: {
          'media': {
            'title': '星际航行',
            'lyricLine': '穿过夜色与海岸线',
            'playing': true,
          },
        },
      );
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config: const ScreenSaverConfig(
            mode: ScreenSaverConfig.modeSpectrumText,
            spectrumText: 'I love UNI',
            spectrumTextSource: ScreenSaverConfig.spectrumTextSourceCustom,
          ),
          onWake: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 80));
      final paint = t.widget<CustomPaint>(
          find.byKey(const ValueKey('screensaver-spectrum-paint')));
      final painter = paint.painter as SpectrumLyricPainter;
      expect(painter.style, 'capsules');
      expect(painter.ambientHero, isTrue);
      expect(find.text('I'), findsWidgets);
      expect(find.text('l'), findsOneWidget);
      expect(find.text('\u00A0'), findsWidgets);
      await t.pumpWidget(const SizedBox.shrink());
    });

    test('ambient spectrum peaks sit on the blended bar tops', () {
      const size = Size(960, 360);
      const levels = <double>[.2, .55, .9, .4, .7, .3];
      final ambient = spectrumPeakHeight(
        size,
        levels,
        style: 'bars',
        index: 2,
        count: levels.length,
        maxBarWidth: 56,
        ambientHero: true,
      );
      final idle = spectrumPeakHeight(
        size,
        const <double>[.04, .04, .04, .04, .04, .04],
        style: 'bars',
        index: 2,
        count: levels.length,
        maxBarWidth: 56,
        ambientHero: true,
      );
      expect(idle, closeTo(size.height * .28, 12));
      expect(ambient, greaterThan(idle + 40));
      expect(ambient, lessThanOrEqualTo(size.height));
    });

    test('glyph peaks follow a continuous envelope instead of segment steps',
        () {
      const size = Size(960, 360);
      double peak(double level, {required bool continuous}) =>
          spectrumPeakHeight(
            size,
            List<double>.filled(6, level),
            style: 'segments',
            index: 2,
            count: 6,
            maxBarWidth: 56,
            ambientHero: true,
            continuous: continuous,
          );
      final steppedJump =
          (peak(0.52, continuous: false) - peak(0.50, continuous: false)).abs();
      final smoothJump =
          (peak(0.52, continuous: true) - peak(0.50, continuous: true)).abs();
      expect(smoothJump, lessThan(steppedJump + 0.01));
      expect(smoothJump, lessThan(8));
    });

    testWidgets('spectrum custom text field accepts spaces', (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController(
        appearance: const Appearance(
          screenSaver: ScreenSaverConfig(
            mode: ScreenSaverConfig.modeSpectrumText,
          ),
        ),
      );
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        SingleChildScrollView(
          child: AnimatedBuilder(
            animation: c,
            builder: (_, __) => ScreenSaverSettingsBlock(controller: c),
          ),
        ),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('screensaver-spectrum-text-field')),
          findsNothing);
      await t.tap(
          find.byKey(const ValueKey('screensaver-spectrum-source-custom')));
      await t.pump();
      expect(c.appearance.screenSaver.spectrumTextSource,
          ScreenSaverConfig.spectrumTextSourceCustom);
      await t.enterText(
          find.byKey(const ValueKey('screensaver-spectrum-text-field')),
          'I love UNI');
      await t.pump();
      expect(c.appearance.screenSaver.spectrumText, 'I love UNI');
      expect(
        t
            .widget<TextField>(
                find.byKey(const ValueKey('screensaver-spectrum-text-field')))
            .controller!
            .text,
        'I love UNI',
      );
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'lyrics source shows only the current line and animates changes',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController(
        extraNative: {
          'media': {
            'title': '星际航行',
            'lyricLine': '穿过夜色',
            'lyrics': '[00:00.00]穿过夜色\n[00:08.00]下一句不该出现',
            'playing': true,
          },
        },
      );
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config: const ScreenSaverConfig(
            mode: ScreenSaverConfig.modeSpectrumText,
            spectrumText: 'I love UNI',
            spectrumTextSource: ScreenSaverConfig.spectrumTextSourceLyrics,
          ),
          onWake: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('穿'), findsOneWidget);
      expect(find.text('下'), findsNothing);
      expect(find.text('I'), findsNothing);

      c.native.value = {
        ...c.native.value,
        'media': {
          'title': '星际航行',
          'lyricLine': '海岸微光',
          'playing': true,
        },
      };
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      expect(find.text('穿'), findsOneWidget);
      expect(find.text('海'), findsOneWidget);

      await t.pump(const Duration(milliseconds: 520));
      expect(find.text('海'), findsOneWidget);
      expect(find.text('穿'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });
  });

  group('LauncherShell screensaver lifecycle', () {
    testWidgets('idle -> 3-2-1 countdown -> enter-in -> tap -> enter-out',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsNothing);

      // Default 1 min timeout with 3s countdown -> countdown starts at 57s
      await t.pump(const Duration(seconds: 57));
      expect(find.byKey(const ValueKey('screensaver-countdown-digit-3')),
          findsOneWidget);

      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('screensaver-countdown-digit-2')),
          findsOneWidget);

      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('screensaver-countdown-digit-1')),
          findsOneWidget);

      // Tick past 1 -> Enter-In animation begins and completes in 420ms
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsOneWidget);
      final desktopBackground = t.widget<SceneBackground>(find.ancestor(
        of: find.byType(ScreenSaverOverlay),
        matching: find.byType(SceneBackground),
      ));
      expect(desktopBackground.paintBackground, isTrue);
      expect(desktopBackground.animateDynamicWallpaper, isTrue);
      expect(desktopBackground.pauseVideoWallpaper, isFalse);
      final overlayBackground = t.widget<SceneBackground>(find.descendant(
        of: find.byType(ScreenSaverOverlay),
        matching: find.byType(SceneBackground),
      ));
      expect(overlayBackground.paintBackground, isFalse);

      // Tap wakes and plays Enter-Out (300ms)
      await t.tap(find.byKey(const ValueKey('screensaver-mode-minusOne')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      // Still animating out mid-transition
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsOneWidget);
      await t.pump(const Duration(milliseconds: 220));
      await t.pump();
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsNothing);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('spectrumText screensaver still pauses desktop wallpaper',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);
      c.setAppearance(c.appearance.copyWith(
        screenSaver: const ScreenSaverConfig(
          mode: ScreenSaverConfig.modeSpectrumText,
          timeoutSeconds: 30,
          countdownEnabled: false,
        ),
      ));

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 30));
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const ValueKey('screensaver-mode-spectrumText')),
          findsOneWidget);

      final desktopBackground = t.widget<SceneBackground>(find.ancestor(
        of: find.byType(ScreenSaverOverlay),
        matching: find.byType(SceneBackground),
      ));
      expect(desktopBackground.animateDynamicWallpaper, isFalse);
      expect(desktopBackground.pauseVideoWallpaper, isTrue);
      final overlayBackground = t.widget<SceneBackground>(find.descendant(
        of: find.byType(ScreenSaverOverlay),
        matching: find.byType(SceneBackground),
      ));
      expect(overlayBackground.paintBackground, isTrue);
      expect(overlayBackground.animateDynamicWallpaper, isTrue);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('idle countdown dismisses leftover UNI menu overlay',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      await t.tap(find.byKey(const ValueKey('uni-menu')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('uni-menu-settings')), findsOneWidget);

      await t.pump(const Duration(seconds: 57));
      // PopupRoute reverse animation keeps the menu mounted briefly.
      await t.pump(const Duration(milliseconds: 400));
      expect(
          find.byKey(const ValueKey('screensaver-countdown')), findsOneWidget);
      expect(find.byKey(const ValueKey('uni-menu-settings')), findsNothing);
      expect(find.text('UNI 桌面设置'), findsNothing);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('tap during countdown cancels and resets timer', (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      await t.pump(const Duration(seconds: 57));
      expect(
          find.byKey(const ValueKey('screensaver-countdown')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('screensaver-countdown')));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);

      // After 10 more seconds, still on desktop because timer was reset
      await t.pump(const Duration(seconds: 10));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsNothing);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'pauseDuringNavigation blocks only active guidance, allows browsing',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final gw = FakeGateway();
      gw.state = {
        ...gw.state,
        'trafficLight': {'navigating': true},
      };
      final c = LauncherController(gw);
      await c.initialize();
      addTearDown(c.dispose);

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      // Active navigation guidance suppresses screensaver by default
      await t.pump(const Duration(seconds: 65));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-minusOne')),
          findsNothing);

      // Turning off pauseDuringNavigation allows screensaver even during guidance
      c.setAppearance(c.appearance.copyWith(
        screenSaver:
            c.appearance.screenSaver.copyWith(pauseDuringNavigation: false),
      ));
      await t.pump(const Duration(seconds: 57));
      expect(
          find.byKey(const ValueKey('screensaver-countdown')), findsOneWidget);

      // Cancel and re-enable pauseDuringNavigation, then simulate map open without guidance
      await t.tap(find.byKey(const ValueKey('screensaver-countdown')));
      await t.pump(const Duration(milliseconds: 50));
      c.setAppearance(c.appearance.copyWith(
        screenSaver:
            c.appearance.screenSaver.copyWith(pauseDuringNavigation: true),
      ));
      gw.state = {
        ...gw.state,
        'trafficLight': {'navigating': false},
      };
      gw.stream.add(Map.of(gw.state));
      await t.pump(const Duration(seconds: 57));
      expect(
          find.byKey(const ValueKey('screensaver-countdown')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'music dialog smoothly morphs into musicPlayer screensaver without remounting',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final gw = FakeGateway();
      gw.state = {
        ...gw.state,
        'demo': false,
        'apps': [
          {
            'package': 'com.tencent.qqmusiccar',
            'label': 'QQ音乐',
            'enabled': true,
            'isMusic': true,
          },
        ],
        'media': {
          ...(gw.state['media'] as Map<String, dynamic>),
          'source': 'com.tencent.qqmusiccar',
        },
      };
      final c = LauncherController(gw);
      await c.initialize();
      c.setAppearance(c.appearance.copyWith(
        screenSaver: const ScreenSaverConfig(
          mode: ScreenSaverConfig.modeMusicPlayer,
          timeoutMinutes: 1,
          countdownEnabled: true,
        ),
      ));
      addTearDown(() async {
        c.dispose();
        await gw.dispose();
      });

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      c.openMusicDialog();
      await t.pump(const Duration(milliseconds: 120));

      final playerFinder = find.byKey(const ValueKey('music-player-global'));
      final playerWidgetFinder = find.byType(GlobalMusicPlayer);
      expect(playerFinder, findsOneWidget);
      final initialState = t.state(playerWidgetFinder);
      expect(find.byKey(const ValueKey('music-player-source-app')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('media-app-picker')), findsOneWidget);
      expect(find.byKey(const ValueKey('card-focus-close')), findsOneWidget);

      // Idle 57s -> countdown starts on top of music dialog
      await t.pump(const Duration(seconds: 57));
      expect(
          find.byKey(const ValueKey('screensaver-countdown')), findsOneWidget);

      // Countdown completes -> morphs same GlobalMusicPlayer instance to full screen
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-musicPlayer')),
          findsOneWidget);
      expect(identical(t.state(playerWidgetFinder), initialState), isTrue);
      expect(t.getRect(playerFinder).size, const Size(1600, 900));
      expect(
          find.byKey(const ValueKey('music-player-source-app')), findsNothing);
      expect(find.byKey(const ValueKey('media-app-picker')), findsNothing);
      expect(find.byKey(const ValueKey('card-focus-close')), findsNothing);

      // Tap wakes smoothly back to the music dialog keeping the same instance
      await t.tapAt(const Offset(800, 40));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
      expect(find.byKey(const ValueKey('screensaver-mode-musicPlayer')),
          findsNothing);
      expect(identical(t.state(playerWidgetFinder), initialState), isTrue);
      expect(t.getRect(playerFinder).height, lessThan(900));
      expect(find.byKey(const ValueKey('music-player-source-app')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('media-app-picker')), findsOneWidget);
      expect(find.byKey(const ValueKey('card-focus-close')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'wallpaper clock renders all 4 wireframe styles and switches in settings',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      // All 8 clock styles paint cleanly across palettes without exceptions
      for (final style in ScreenSaverConfig.clockStyles) {
        final palettes = ScreenSaverConfig.isNeonClockStyle(style)
            ? ScreenSaverConfig.clockPalettes
            : const [ScreenSaverConfig.clockPaletteTheme];
        for (final pal in palettes) {
          await t.pumpWidget(_wrap(
            c,
            ScreenSaverOverlay(
              controller: c,
              config: ScreenSaverConfig(
                mode: ScreenSaverConfig.modeWallpaperClock,
                clockStyle: style,
                clockPalette: pal,
              ),
              onWake: () {},
            ),
          ));
          await t.pump(const Duration(milliseconds: 120));
          expect(find.byKey(const ValueKey('screensaver-analog-clock')),
              findsOneWidget,
              reason: 'style=$style pal=$pal');
          expect(t.takeException(), isNull, reason: 'style=$style pal=$pal');
        }
      }

      // Settings block shows clock style chips only for wallpaperClock mode
      c.setAppearance(c.appearance.copyWith(
        screenSaver: const ScreenSaverConfig(
          mode: ScreenSaverConfig.modeMinusOne,
        ),
      ));
      await t.pumpWidget(_wrap(
        c,
        SingleChildScrollView(
          child: AnimatedBuilder(
            animation: c,
            builder: (_, __) => ScreenSaverSettingsBlock(controller: c),
          ),
        ),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('screensaver-clock-style-gyro')),
          findsNothing);

      await t.tap(
          find.byKey(const ValueKey('screensaver-mode-chip-wallpaperClock')));
      await t.pump();
      for (final style in ScreenSaverConfig.clockStyles) {
        expect(find.byKey(ValueKey('screensaver-clock-style-$style')),
            findsOneWidget);
      }

      await t.tap(find.byKey(const ValueKey('screensaver-clock-style-wave')));
      await t.pump();
      expect(c.appearance.screenSaver.clockStyle, ScreenSaverConfig.clockWave);

      await t.tap(find.byKey(const ValueKey('screensaver-clock-style-tunnel')));
      await t.pump();
      expect(
          c.appearance.screenSaver.clockStyle, ScreenSaverConfig.clockTunnel);
      expect(find.byKey(const ValueKey('screensaver-clock-palette-cyber')),
          findsNothing);

      await t
          .tap(find.byKey(const ValueKey('screensaver-clock-style-neonOrbit')));
      await t.pump();
      expect(c.appearance.screenSaver.clockStyle,
          ScreenSaverConfig.clockNeonOrbit);
      expect(find.byKey(const ValueKey('screensaver-clock-palette-theme')),
          findsOneWidget);
      await t
          .tap(find.byKey(const ValueKey('screensaver-clock-palette-cyber')));
      await t.pump();
      expect(c.appearance.screenSaver.clockPalette,
          ScreenSaverConfig.clockPaletteCyber);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('wallpaper clock hands stay vsync-smooth under lowPower',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      final style = SurfaceStyle.from(
        c.appearance,
        c.native.value['dark'] == true,
        lowPower: true,
      );
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: Scaffold(
          body: CanvasScope(
            child: ScreenSaverOverlay(
              controller: c,
              config: const ScreenSaverConfig(
                mode: ScreenSaverConfig.modeWallpaperClock,
              ),
              onWake: () {},
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 80));

      expect(find.byKey(const ValueKey('screensaver-analog-clock')),
          findsOneWidget);
      expect(t.binding.hasScheduledFrame, isTrue,
          reason: 'lowPower must keep vsync-smooth hands, not 1 Hz ticks');

      await t.pump(const Duration(milliseconds: 320));
      expect(t.takeException(), isNull);
      expect(t.binding.hasScheduledFrame, isTrue);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cluster safe area keeps minus-one content off OEM toolbars',
        (t) async {
      t.view.physicalSize = const Size(1920, 720);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config: const ScreenSaverConfig(mode: ScreenSaverConfig.modeMinusOne),
          paintBackground: true,
          clusterSafeArea: true,
          onWake: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 120));

      final overlay = t.getRect(find.byType(ScreenSaverOverlay));
      final wallpaper = t.getRect(find.byType(SceneBackground));
      final content =
          t.getRect(find.byKey(const ValueKey('screensaver-minus-one-content')));
      expect(wallpaper, overlay);
      expect(content.top,
          greaterThanOrEqualTo(overlay.top + overlay.height * ClusterLayout.featureTopSafe - 0.5));
      expect(
          content.bottom,
          lessThanOrEqualTo(overlay.bottom -
              overlay.height * ClusterLayout.featureBottomSafe +
              0.5));
      expect(find.byKey(const ValueKey('feature-screen-safe-content')),
          findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cluster safe area keeps spectrum wallpaper full-bleed',
        (t) async {
      t.view.physicalSize = const Size(1920, 720);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config:
              const ScreenSaverConfig(mode: ScreenSaverConfig.modeSpectrumText),
          paintBackground: true,
          clusterSafeArea: true,
          onWake: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 120));

      final overlay = t.getRect(find.byType(ScreenSaverOverlay));
      final wallpaper = t.getRect(find.byType(SceneBackground));
      final content =
          t.getRect(find.byKey(const ValueKey('screensaver-spectrum-text')));
      expect(wallpaper, overlay);
      expect(content.top,
          greaterThanOrEqualTo(overlay.top + overlay.height * ClusterLayout.featureTopSafe - 0.5));
      expect(
          content.bottom,
          lessThanOrEqualTo(overlay.bottom -
              overlay.height * ClusterLayout.featureBottomSafe +
              0.5));
      final safeHeight = overlay.height *
          (1 - ClusterLayout.featureTopSafe - ClusterLayout.featureBottomSafe);
      expect(content.height, greaterThan(safeHeight * 0.90));
      expect(content.top,
          lessThan(overlay.top + overlay.height * (ClusterLayout.featureTopSafe + 0.05)));
      await t.pump(const Duration(milliseconds: 520));
      final lyric =
          t.getRect(find.byKey(const ValueKey('spectrum-lyric-glyph')));
      expect(lyric.top,
          greaterThanOrEqualTo(overlay.top + overlay.height * ClusterLayout.featureTopSafe - 0.5));
      expect(
          lyric.top,
          lessThan(overlay.top +
              overlay.height * (ClusterLayout.featureTopSafe + 0.12)));
      expect(
          lyric.bottom,
          lessThan(overlay.bottom -
              overlay.height * ClusterLayout.featureBottomSafe +
              0.5));

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('cluster safe area keeps music backdrop full-bleed', (t) async {
      t.view.physicalSize = const Size(1920, 720);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController();
      addTearDown(c.dispose);

      await t.pumpWidget(_wrap(
        c,
        ScreenSaverOverlay(
          controller: c,
          config:
              const ScreenSaverConfig(mode: ScreenSaverConfig.modeMusicPlayer),
          paintBackground: true,
          clusterSafeArea: true,
          onWake: () {},
        ),
      ));
      await t.pump(const Duration(milliseconds: 120));

      final overlay = t.getRect(find.byType(ScreenSaverOverlay));
      final player =
          t.getRect(find.byKey(const ValueKey('music-player-screensaver')));
      final backdrop = t.getRect(find.byType(ArtworkBackdrop));
      final content =
          t.getRect(find.byKey(const ValueKey('music-player-title')));
      expect(player, overlay);
      expect(backdrop, overlay);
      expect(content.top,
          greaterThanOrEqualTo(overlay.top + overlay.height * ClusterLayout.featureTopSafe - 0.5));
      expect(
          content.bottom,
          lessThanOrEqualTo(overlay.bottom -
              overlay.height * ClusterLayout.featureBottomSafe +
              0.5));

      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('preview enters screensaver directly without countdown',
        (t) async {
      t.view.physicalSize = const Size(1600, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      final c = await _makeController(
        appearance: const Appearance(
          screenSaver: ScreenSaverConfig(
            mode: ScreenSaverConfig.modeWallpaperClock,
            countdownEnabled: true,
          ),
        ),
      );
      addTearDown(c.dispose);

      final style =
          SurfaceStyle.from(c.appearance, c.native.value['dark'] == true);
      await t.pumpWidget(MaterialApp(
        theme: launcherTheme(style),
        home: LauncherShell(controller: c),
      ));
      await t.pump(const Duration(milliseconds: 50));

      c.requestScreenSaverPreview();
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const ValueKey('screensaver-countdown')), findsNothing);
      expect(find.byKey(const ValueKey('screensaver-mode-wallpaperClock')),
          findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
    });
  });
}
