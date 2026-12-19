import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/theme/skin_material.dart';
import 'package:uni_launcher/l10n/en_table.dart';
import 'package:uni_launcher/l10n/uni_l10n.dart';
import 'package:uni_launcher/widgets/bottom_dock.dart';
import 'package:uni_launcher/widgets/desktop.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';

import 'fake_gateway.dart';

void main() {
  test('zeroEdge appearance round-trips and keeps the stored radius', () {
    expect(Appearance.themeStyles, contains('zeroEdge'));
    expect(Appearance.defaultWallpaperForTheme('zeroEdge'), 'along_coast');
    expect(Appearance.defaultDockMusicProgressStyleForTheme('zeroEdge'),
        'gradient');
    expect(kEnglish['0px（零界锁定）'], '0px (Zero Edge)');

    const fresh = Appearance(radius: 32, dockLayout: 'floating');
    expect(fresh.zeroEdgeHairline, isTrue);
    expect(fresh.toJson()['zeroEdgeHairline'], isTrue);

    final entered = fresh.withThemeStyle('zeroEdge');
    expect(entered.themeStyle, 'zeroEdge');
    expect(entered.wallpaper, 'along_coast');
    expect(entered.dockLayout, 'full');
    expect(entered.radius, 32,
        reason: 'switching themes must not rewrite radius');
    expect(entered.zeroEdgeHairline, isTrue);

    final custom = const Appearance(
      wallpaper: 'coastal',
      nightWallpaper: 'neon',
      carouselWallpapers: ['coastal'],
      radius: 18,
    ).withThemeStyle('zeroEdge');
    expect(custom.wallpaper, 'coastal');
    expect(custom.nightWallpaper, 'neon');
    expect(custom.carouselWallpapers, ['coastal']);
    expect(custom.radius, 18);
    expect(custom.dockLayout, 'full');

    final stored = entered.copyWith(
      zeroEdgeHairline: false,
      dockLayout: 'floating',
    );
    final restored = Appearance.fromJson(stored.toJson());
    expect(restored.themeStyle, 'zeroEdge');
    expect(restored.zeroEdgeHairline, isFalse);
    expect(restored.dockLayout, 'floating',
        reason: 'fromJson keeps a saved floating dock');
    expect(restored.radius, 32);
    expect(restored.toJson()['zeroEdgeHairline'], isFalse);

    expect(
        Appearance.fromJson(const {'themeStyle': 'zeroEdge'}).zeroEdgeHairline,
        isTrue);
    expect(Appearance.fromJson(const {}).zeroEdgeHairline, isTrue);

    final back = stored.withThemeStyle('classic');
    expect(back.themeStyle, 'classic');
    expect(back.radius, 32);
    expect(back.zeroEdgeHairline, isFalse);
    expect(SurfaceStyle.from(back, true).radius, isNot(0));
  });

  test('zeroEdge surface is a sharp zero-gap rectangle in both modes', () {
    for (final dark in [true, false]) {
      final matte = SurfaceStyle.from(
          Appearance(
              themeStyle: 'zeroEdge',
              mode: dark ? 'dark' : 'light',
              radius: 28,
              glass: false,
              zeroEdgeHairline: true),
          false);
      expect(matte.zeroEdge, isTrue);
      expect(matte.zeroEdgeHairline, isTrue);
      expect(matte.skin, LauncherSkin.zeroEdge);
      expect(matte.radius, 0);
      expect(matte.controlRadius, 0);
      expect(matte.gridGap, 0);
      expect(matte.desktopHorizontalPadding, 0);
      expect(matte.headerHorizontalPadding, Design.px(16));
      expect(matte.compactStripGap, 0);
      expect(matte.liveBlur, isFalse);
      expect(matte.samplesBackdrop, isFalse);
      expect(matte.material.cardShade, 0);
      expect(matte.material.capsule.a, lessThan(.7));
      expect(matte.material.capsule.a, greaterThan(.35));
      expect(matte.background,
          dark ? const Color(0xFF090B0E) : const Color(0xFFEEF1F5));
      expect(matte.surface.a, 1);
      expect(matte.edge.a, closeTo(dark ? 0.10 : 0.11, 0.02));
      for (final fg in [matte.text, matte.muted, matte.tintedText]) {
        expect(contrastRatio(fg, matte.contrastBase), greaterThanOrEqualTo(4.5),
            reason: '${dark ? 'dark' : 'light'} $fg');
      }

      final glass = SurfaceStyle.from(
          Appearance(
              themeStyle: 'zeroEdge',
              mode: dark ? 'dark' : 'light',
              glass: true),
          dark);
      expect(glass.glass, isTrue);
      expect(glass.soft.a, inInclusiveRange(.68, .78));
      expect(glass.surface.a, inInclusiveRange(.68, .78));
      expect(glass.strong.a, inInclusiveRange(.68, .78));
      expect(glass.liveBlur, isFalse);
    }

    final classic =
        SurfaceStyle.from(const Appearance(themeStyle: 'classic'), true);
    expect(classic.zeroEdge, isFalse);
    expect(classic.gridGap, 20);
    expect(classic.desktopHorizontalPadding, Design.px(32));
    expect(classic.headerHorizontalPadding, Design.px(40));
    expect(classic.compactStripGap, Design.px(18));
    expect(launcherSkinOf('zeroEdge'), LauncherSkin.zeroEdge);

    final seamless = SurfaceStyle.from(
        const Appearance(themeStyle: 'zeroEdge', zeroEdgeHairline: false),
        true);
    expect(seamless.zeroEdgeHairline, isFalse);
    expect(seamless.radius, 0);
    expect(
        seamless ==
            SurfaceStyle.from(
                const Appearance(
                    themeStyle: 'zeroEdge', zeroEdgeHairline: true),
                true),
        isFalse);
  });

  testWidgets('full zeroEdge dock is flush and a floating dock stays inset',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway(), controller = LauncherController(gateway);
    await controller.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    Future<void> pump(Appearance appearance) async {
      controller.setAppearance(appearance, save: false);
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(SurfaceStyle.from(appearance, true)),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.bottomCenter,
                  child: BottomDock(controller: controller)))));
      await t.pumpAndSettle();
    }

    await pump(const Appearance(
        themeStyle: 'zeroEdge', dockLayout: 'full', radius: 24));
    final fullStrip = t.getRect(find.byKey(const ValueKey('bottom-dock')));
    final fullSurface = t.getRect(find.byKey(const ValueKey('dock-surface')));
    expect(fullSurface.left, fullStrip.left);
    expect(fullSurface.right, fullStrip.right);
    expect(
        t
            .widget<GlassSurface>(find.byKey(const ValueKey('dock-surface')))
            .radius,
        0);

    await pump(const Appearance(
        themeStyle: 'zeroEdge', dockLayout: 'floating', radius: 24));
    final floatStrip = t.getRect(find.byKey(const ValueKey('bottom-dock')));
    final floatSurface = t.getRect(find.byKey(const ValueKey('dock-surface')));
    expect(floatSurface.width, lessThan(floatStrip.width - 8));
    expect(
        t
            .widget<GlassSurface>(find.byKey(const ValueKey('dock-surface')))
            .dockFramed,
        isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('zeroEdge desktop and minus-one tile with no gap', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway(), c = LauncherController(gateway);
    await c.initialize();
    c.setAppearance(
        const Appearance(
                radius: 28, dockLayout: 'floating', zeroEdgeHairline: false)
            .withThemeStyle('zeroEdge')
            .copyWith(minusOneGuideSeen: true, mode: 'dark'),
        save: false);
    await c.switchPage(0);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    expect(c.appearance.themeStyle, 'zeroEdge');
    expect(c.appearance.radius, 28);
    expect(c.appearance.dockLayout, 'full');

    final page0 = t.getRect(find.byKey(const ValueKey('desktop-grid-0')));
    final nav = t.getRect(find.byKey(const ValueKey('nav-1')));
    final music = t.getRect(find.byKey(const ValueKey('music-1')));
    final header = t.getRect(find.byType(Header));
    final dock = t.getRect(find.byKey(const ValueKey('bottom-dock')));
    expect(page0.left, 0);
    expect(page0.right, 1920);
    expect(page0.top, closeTo(header.bottom, 0.6));
    expect(page0.bottom, closeTo(dock.top, 0.6));
    final headerBox = t.widget<DecoratedBox>(find
        .descendant(
            of: find.byType(Header), matching: find.byType(DecoratedBox))
        .first);
    final headerFill = (headerBox.decoration as BoxDecoration).color!;
    expect(headerFill.computeLuminance(), lessThan(0.05),
        reason: 'zeroEdge dark header must stay dark even on bright wallpapers');
    expect(nav.left, closeTo(page0.left, 0.6));
    expect(nav.width, closeTo(page0.width * 8 / 12, 0.6));
    expect(music.left, closeTo(nav.right, 0.6));
    expect(music.right, closeTo(page0.right, 0.6));
    expect(c.appearance.zeroEdgeHairline, isFalse);
    expect(_cardTone(t, 'nav-1'), isNot(_cardTone(t, 'music-1')));

    c.beginEdit();
    await t.pump();
    expect(find.byKey(const ValueKey('move-nav-1')), findsOneWidget);
    // Hold still so the card's long-press starts placement. A drag on the
    // move handle competes with the page swipe and is not what this checks.
    final gesture =
        await t.startGesture(t.getCenter(find.byKey(const ValueKey('nav-1'))));
    await t.pump(const Duration(milliseconds: 600));
    final feedback = find.byKey(const ValueKey('card-drag-feedback'));
    expect(feedback, findsOneWidget);
    // getSize is pre-transform. A 20px gap would miss the full cell by more
    // than a pixel; zero gap matches the laid-out card exactly.
    expect(t.getSize(feedback).width,
        closeTo(t.getSize(find.byKey(const ValueKey('desktop-grid-0'))).width * 8 / 12, 0.6),
        reason: '_cardRect must use the zero grid gap');
    final lifted = t.widget<DecoratedBox>(find
        .descendant(of: feedback, matching: find.byType(DecoratedBox))
        .first);
    final box = lifted.decoration as BoxDecoration;
    expect(box.borderRadius, BorderRadius.zero);
    expect((box.border! as Border).top.width, 2);
    expect(box.boxShadow, isNotEmpty);
    await gesture.up();
    await t.pump();

    await c.switchPage(1);
    await t.pumpAndSettle();
    final page1 = t.getRect(find.byKey(const ValueKey('desktop-grid-1')));
    final body = t.getRect(find.byKey(const ValueKey('body-1')));
    final battery = t.getRect(find.byKey(const ValueKey('battery-1')));
    final shortcuts = t.getRect(find.byKey(const ValueKey('shortcuts-1')));
    expect(page1.left, 0);
    expect(page1.right, 1920);
    expect(battery.left, closeTo(body.right, 0.6));
    expect(shortcuts.top, closeTo(body.bottom, 0.6));
    expect(_cardTone(t, 'body-1'), isNot(_cardTone(t, 'battery-1')));

    await c.switchPage(-1);
    await t.pumpAndSettle();
    final first = t.getRect(find.byKey(const ValueKey('minus1-item-m1-tl')));
    final second =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-weather')));
    final third =
        t.getRect(find.byKey(const ValueKey('minus1-item-m1-media-sources')));
    final fourth = t.getRect(find.byKey(const ValueKey('minus1-item-m1-tpms')));
    expect(first.left, closeTo(0, 0.6));
    expect(second.left, closeTo(first.right, 0.6));
    expect(third.left, closeTo(second.right, 0.6));
    expect(fourth.left, closeTo(third.right, 0.6));
    expect(fourth.right, closeTo(1920, 0.6));
    expect(t.takeException(), isNull);
  });

  testWidgets('settings selects zeroEdge and toggles the hairline', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway(), c = LauncherController(gateway);
    await c.initialize();
    c.setAppearance(c.appearance.copyWith(minusOneGuideSeen: true, radius: 22),
        save: false);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    c.openSettings();
    await t.pumpAndSettle();

    final option = find.byKey(const ValueKey('theme-style-zeroEdge'));
    await t.ensureVisible(option);
    await t.pumpAndSettle();
    final glassX =
        t.getTopLeft(find.byKey(const ValueKey('theme-style-blueGlass'))).dx;
    final nocturneX =
        t.getTopLeft(find.byKey(const ValueKey('theme-style-nocturne'))).dx;
    final zeroEdgeX = t.getTopLeft(option).dx;
    final classicX =
        t.getTopLeft(find.byKey(const ValueKey('theme-style-classic'))).dx;
    expect(glassX, lessThan(nocturneX));
    expect(nocturneX, lessThan(zeroEdgeX));
    expect(zeroEdgeX, lessThan(classicX));
    await t.tap(option);
    await t.pumpAndSettle();
    expect(c.appearance.themeStyle, 'zeroEdge');
    expect(c.appearance.dockLayout, 'full');
    expect(c.appearance.radius, 22);
    expect(c.appearance.zeroEdgeHairline, isTrue);
    expect(find.byKey(const ValueKey('zero-edge-hairline-switch')),
        findsOneWidget);
    expect(
        t.widget<Text>(find.byKey(const ValueKey('radius-zero-edge-lock'))).data,
        l10n('0px（零界锁定）'));

    await t.tap(find.byKey(const ValueKey('zero-edge-hairline-switch')));
    await t.pumpAndSettle();
    expect(c.appearance.zeroEdgeHairline, isFalse);
    expect(c.appearance.radius, 22);
    expect(c.appearance.themeStyle, 'zeroEdge');
    expect(t.takeException(), isNull);
  });
}

SurfaceTone _cardTone(WidgetTester t, String id) {
  final surfaces = find.descendant(
      of: find.byKey(ValueKey(id)), matching: find.byType(GlassSurface));
  return t.widget<GlassSurface>(surfaces.first).tone;
}
