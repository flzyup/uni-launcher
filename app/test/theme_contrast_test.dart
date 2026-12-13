import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import '../test/fake_gateway.dart';
import 'package:uni_launcher/theme/contrast.dart';
import 'package:uni_launcher/theme/design_tokens.dart';
import 'package:uni_launcher/theme/launcher_theme.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/glass_surface.dart';

void main() {
  final colors = [
    ...accentPresets.map((p) => (p.id, '#000000')),
    for (final hex in [
      '#FFFFFF',
      '#000000',
      '#FFFF00',
      '#00FF00',
      '#0000FF',
      '#FF0000',
      '#808080'
    ])
      ('custom', hex)
  ];
  test('all palettes retain body, secondary, accent and selection contrast',
      () {
    for (final skin in Appearance.themeStyles) {
      for (final mode in ['dark', 'light']) {
        for (final (palette, custom) in colors) {
          for (final glass in [true, false]) {
            final s = SurfaceStyle.from(
                Appearance(
                    themeStyle: skin,
                    mode: mode,
                    palette: palette,
                    custom: custom,
                    glass: glass),
                false);
            final label = '$skin/$mode/$palette/$custom/glass=$glass';
            final base = s.contrastBase;
            for (final fg in [s.text, s.muted, s.tintedText]) {
              expect(contrastRatio(fg, base), greaterThanOrEqualTo(4.5),
                  reason: label);
            }
            for (final bg in [s.accent, s.accentHi, s.accentLo]) {
              expect(contrastRatio(s.accentText, bg), greaterThanOrEqualTo(4.5),
                  reason: '$label solid/gradient');
            }
            final selection = s.selectionStyle(true);
            final selectionBg =
                Color.alphaBlend(selection.backgroundColor!.resolve({})!, base);
            expect(
                contrastRatio(
                    selection.foregroundColor!.resolve({})!, selectionBg),
                greaterThanOrEqualTo(4.5),
                reason: '$label selection');
            for (final bg in [
              Colors.black,
              Colors.white,
              Colors.red,
              Colors.green,
              Colors.blue,
              Colors.cyan,
              Colors.yellow,
              Colors.purple,
              Colors.grey
            ]) {
              if (!s.liquidGlass) continue;
              for (final fill in [
                ...s.liquidFill(),
                ...s.liquidFill(content: true),
                ...s.liquidFill(sheet: true),
              ]) {
                final plane = Color.alphaBlend(fill, s.liquidBackground(bg));
                for (final fg in [s.text, s.muted, s.tintedText]) {
                  expect(contrastRatio(fg, plane), greaterThanOrEqualTo(4.5),
                      reason: '$label photo/$bg/$fill');
                }
                final selectedPlane = Color.alphaBlend(
                    s.accent.withValues(alpha: s.selectionTintOpacity), plane);
                expect(contrastRatio(s.selectedText, selectedPlane),
                    greaterThanOrEqualTo(4.5),
                    reason: '$label selected/photo/$bg/$fill');
              }
            }
          }
        }
      }
    }
  });

  test('all three themes share identical vibrant accent colors per palette',
      () {
    for (final mode in ['dark', 'light']) {
      for (final (palette, custom) in colors) {
        final classic = SurfaceStyle.from(
            Appearance(
                themeStyle: 'classic',
                mode: mode,
                palette: palette,
                custom: custom),
            mode == 'dark');
        final glass = SurfaceStyle.from(
            Appearance(
                themeStyle: 'blueGlass',
                mode: mode,
                palette: palette,
                custom: custom),
            mode == 'dark');
        final nocturne = SurfaceStyle.from(
            Appearance(
                themeStyle: 'nocturne',
                mode: mode,
                palette: palette,
                custom: custom),
            mode == 'dark');
        expect(glass.accent, classic.accent, reason: '$mode/$palette');
        expect(nocturne.accent, classic.accent, reason: '$mode/$palette');
      }
    }
  });

  test('light liquid glass keeps the backdrop visible without white wash', () {
    final s = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', mode: 'light', glass: true),
        false);
    for (final fill in [...s.liquidFill(), ...s.liquidFill(content: true)]) {
      expect(fill.a, lessThan(.08));
    }
    expect(s.liquidOpacity(sheet: true), lessThanOrEqualTo(.10));
    final solid = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', mode: 'light', glass: false),
        false);
    expect(solid.liquidOpacity(), .96);
  });

  test('buttons share disabled state, height and theme geometry', () {
    for (final skin in Appearance.themeStyles) {
      final s =
          SurfaceStyle.from(Appearance(themeStyle: skin, radius: 24), true);
      final t = launcherTheme(s);
      final styles = [
        t.textButtonTheme.style!,
        t.outlinedButtonTheme.style!,
        t.filledButtonTheme.style!,
        t.elevatedButtonTheme.style!,
        s.selectionStyle(true),
        s.weakSelectionStyle(true)
      ];
      for (final style in styles) {
        expect(
            style.foregroundColor!.resolve({WidgetState.disabled}), s.disabled);
        expect(style.minimumSize!.resolve({})!.height, Design.controlHeight);
        expect(style.shape!.resolve({}), s.controlShape());
        expect(style.overlayColor!.resolve({WidgetState.pressed})!.a,
            greaterThan(0));
      }
    }
  });

  testWidgets('dark settings on a bright photo retain an opaque contrast plane',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway();
    final c = LauncherController(gateway);
    await c.initialize();
    c.setAppearance(
        const Appearance(
            themeStyle: 'nocturne', mode: 'dark', wallpaper: 'coastal'),
        save: false);
    c.openSettings();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();
    final f = find.byKey(const ValueKey('settings-main-contrast-plane'));
    final box = t.widget<DecoratedBox>(f).decoration as BoxDecoration;
    final style = SurfaceStyle.of(t.element(f));
    expect(box.color!.a, greaterThanOrEqualTo(.90));
    final base = Color.alphaBlend(box.color!, Colors.white);
    expect(contrastRatio(style.text, base), greaterThanOrEqualTo(4.5));
    expect(contrastRatio(style.muted, base), greaterThanOrEqualTo(4.5));
    // 暗夜不画顶部黑带（2026-11-18）：用户要求顶栏露出壁纸。
    // 可读性仍由设置页自己的不透明面板保证，上面已断言 alpha >= .90。
    expect(find.byKey(const ValueKey('scene-text-contrast-scrim')),
        findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await gateway.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });

  for (final (mode, wallpaper, dark) in [
    ('light', 'graphite', true),
    ('dark', 'coastal', false)
  ]) {
    testWidgets('liquid $mode header on $wallpaper has readable ink, no band',
        (t) async {
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 1;
      final gateway = FakeGateway();
      final c = LauncherController(gateway);
      await c.initialize();
      c.setAppearance(
          Appearance(themeStyle: 'blueGlass', mode: mode, wallpaper: wallpaper),
          save: false);
      c.openSettings();
      await t.pumpWidget(LauncherApp(controller: c));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scene-text-contrast-scrim')),
          findsNothing);
      final title = find.text('桌面设置');
      final style = SurfaceStyle.of(t.element(title));
      expect(style.dark, dark);
      expect(DefaultTextStyle.of(t.element(title)).style.color, style.text);
      expect(contrastRatio(style.text, dark ? Colors.black : Colors.white),
          greaterThanOrEqualTo(4.5));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
  }

  // 顶栏不再铺对比色带。字色跟着壁纸：深色照片用浅字，浅色照片用深字。
  for (final (skin, mode, wallpaper, inkDark) in [
    ('classic', 'dark', 'coastal', false),
    ('classic', 'light', 'graphite', true),
    ('nocturne', 'light', 'live_horizon', true),
    ('nocturne', 'light', 'live_prism', false),
  ]) {
    testWidgets(
        '$skin $mode header on $wallpaper uses wallpaper ink, no band',
        (t) async {
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 1;
      final gateway = FakeGateway();
      final c = LauncherController(gateway);
      await c.initialize();
      c.setAppearance(
          Appearance(themeStyle: skin, mode: mode, wallpaper: wallpaper),
          save: false);
      c.openSettings();
      await t.pumpWidget(LauncherApp(controller: c));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scene-text-contrast-scrim')),
          findsNothing);
      final title = find.text('桌面设置');
      final style = SurfaceStyle.of(t.element(title));
      expect(style.dark, inkDark);
      expect(DefaultTextStyle.of(t.element(title)).style.color, style.text);
      expect(contrastRatio(style.text, inkDark ? Colors.black : Colors.white),
          greaterThanOrEqualTo(4.5));
      final back = t.widget<Icon>(find.descendant(
          of: find.byKey(const ValueKey('settings-back')),
          matching: find.byType(Icon)));
      expect(contrastRatio(back.color!, inkDark ? Colors.black : Colors.white),
          greaterThanOrEqualTo(4.5));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
  }

  testWidgets('a desktop preview owns its glass plane inside another material',
      (t) async {
    final s = SurfaceStyle.from(
        const Appearance(themeStyle: 'blueGlass', glass: true), true);
    await t.pumpWidget(MaterialApp(
        theme: launcherTheme(s),
        home: const Scaffold(
            body: GlassSurface(
                child: GlassSurface(card: true, child: Text('预览卡片'))))));
    expect(find.byType(BackdropFilter), findsNWidgets(2));
    // Outer lens has one live backdrop blur; the content card owns its own blur.
    expect(t.takeException(), isNull);
  });

  for (final skin in Appearance.themeStyles) {
    testWidgets('$skin disabled choices and compact actions inherit tokens',
        (t) async {
      final s = SurfaceStyle.from(
          Appearance(themeStyle: skin, mode: 'light', glass: true), false);
      await t.pumpWidget(MaterialApp(
          theme: launcherTheme(s),
          home: Scaffold(
              body: GlassSurface(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ChoiceButton(
                selected: true, onPressed: null, child: Text('不可操作')),
            DesignSmallAction('刷新', onPressed: () {}),
            DesignTextAction('查看', onPressed: () {}),
            DesignSwitch(value: true, onChanged: (_) {}),
          ])))));
      await t.pumpAndSettle();
      expect(DefaultTextStyle.of(t.element(find.text('不可操作'))).style.color,
          s.disabled);
      expect(t.getSize(find.byType(DesignSmallAction)).height,
          Design.compactControlHeight);
      expect(t.getSize(find.byType(DesignTextAction)).height,
          Design.compactControlHeight);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
      'settings header stays crisp on dark wallpaper overlay and back button keeps screen style',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway(), c = LauncherController(gateway);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    const overlayOnBright = Appearance(
        themeStyle: 'blueGlass',
        mode: 'dark',
        wallpaper: 'coastal',
        wallpaperOverlay: true);
    expect(overlayOnBright.backgroundIsDark(true), isTrue);

    c.setAppearance(overlayOnBright, save: false);
    c.openSettings();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    final backStyle = SurfaceStyle.of(
        t.element(find.byKey(const ValueKey('settings-back'))));
    expect(backStyle.dark, isTrue);

    final titleStyle =
        DefaultTextStyle.of(t.element(find.text('桌面设置'))).style;
    expect(titleStyle.color!.computeLuminance(), greaterThan(.7));
    expect(
        titleStyle.shadows?.any((sh) => sh.color.computeLuminance() > .5) ??
            false,
        isFalse,
        reason: 'Must never paint a fuzzy white blur halo around settings title');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'settings header WallpaperInk updates live when wallpaper or mode changes while open',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final gateway = FakeGateway(), c = LauncherController(gateway);
    await c.initialize();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await gateway.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    // Open Settings on a bright wallpaper in Light Nocturne (dark ink).
    c.setAppearance(
        const Appearance(
            themeStyle: 'nocturne', mode: 'light', wallpaper: 'live_prism'),
        save: false);
    c.openSettings();
    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    expect(SurfaceStyle.of(t.element(find.text('桌面设置'))).dark, isFalse);

    // Switch to a dark wallpaper while Settings remains open.
    c.setAppearance(
        const Appearance(
            themeStyle: 'nocturne', mode: 'dark', wallpaper: 'live_starrails'),
        save: false);
    await t.pumpAndSettle();

    final darkTitleStyle = SurfaceStyle.of(t.element(find.text('桌面设置')));
    expect(darkTitleStyle.dark, isTrue);
    expect(
        DefaultTextStyle.of(t.element(find.text('桌面设置')))
            .style
            .color!
            .computeLuminance(),
        greaterThan(.7));
    final backIcon = t.widget<Icon>(find.descendant(
        of: find.byKey(const ValueKey('settings-back')),
        matching: find.byType(Icon)));
    expect(backIcon.color!.computeLuminance(), greaterThan(.6));

    // Dark Nocturne on a bright photo without manual overlay still uses light ink
    // inside Settings because forceOverlay darkens the backdrop.
    c.setAppearance(
        const Appearance(
            themeStyle: 'nocturne',
            mode: 'dark',
            wallpaper: 'coastal',
            wallpaperOverlay: false),
        save: false);
    await t.pumpAndSettle();
    expect(SurfaceStyle.of(t.element(find.text('桌面设置'))).dark, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'nocturne light and dark ChoiceKind.filled unify rim and foreground contrast across palettes',
      (t) async {
    for (final mode in ['dark', 'light']) {
      final dark = mode == 'dark';
      for (final p in accentPresets) {
        final s = SurfaceStyle.from(
            Appearance(themeStyle: 'nocturne', mode: mode, palette: p.id),
            dark);
        await t.pumpWidget(MaterialApp(
            theme: launcherTheme(s),
            home: Scaffold(
                body: ChoiceButton(
                    key: ValueKey('nocturne-filled-$mode-${p.id}'),
                    selected: true,
                    kind: ChoiceKind.filled,
                    onPressed: () {},
                    child: const Text('选中')))));
        final box = t
            .widget<DecoratedBox>(find.descendant(
                of: find.byKey(ValueKey('nocturne-filled-$mode-${p.id}')),
                matching: find.byType(DecoratedBox)))
            .decoration as BoxDecoration;
        expect(box.border, isNotNull,
            reason: 'nocturne/$mode/${p.id} filled button keeps luminous border');
        expect(box.gradient, isNotNull);
        final stops = box.gradient!.colors;
        final bgSample = Color.alphaBlend(stops.first, s.contrastBase);
        final bgSample2 = Color.alphaBlend(stops.last, s.contrastBase);
        expect(contrastRatio(s.nocturneFilledForeground, bgSample),
            greaterThanOrEqualTo(4.5),
            reason: 'nocturne/$mode/${p.id} foreground readable at top stop');
        expect(contrastRatio(s.nocturneFilledForeground, bgSample2),
            greaterThanOrEqualTo(4.5),
            reason: 'nocturne/$mode/${p.id} foreground readable at bottom stop');
        if (!dark) {
          // Plan A light porcelain ink is deep accent-tinted rather than pure black.
          expect(
              s.nocturneFilledForeground.r +
                  s.nocturneFilledForeground.g +
                  s.nocturneFilledForeground.b,
              greaterThan(.15));
        }
      }
    }
    expect(t.takeException(), isNull);
  });
}
