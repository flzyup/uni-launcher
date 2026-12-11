import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/liquid_backdrop.dart';
import '../theme/launcher_theme.dart';
import 'dock_window_scope.dart';
import 'liquid_press.dart';

/// Shares material depth, preventing nested controls from blurring text in
/// their own container. Sibling lenses still sample independently.
class _LiquidDepth extends InheritedWidget {
  const _LiquidDepth({required super.child});
  @override
  bool updateShouldNotify(_LiquidDepth oldWidget) => false;
}

/// Fade the foreground, keeping backdrop sampling outside the opacity layer.
/// Opacity's temporary saveLayer otherwise changes what the glass can sample;
/// removing it at the last frame produces a visible material/color jump.
class LiquidReveal extends InheritedWidget {
  final Animation<double> opacity;
  const LiquidReveal({super.key, required this.opacity, required super.child});

  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidReveal>()?.opacity;

  @override
  bool updateShouldNotify(LiquidReveal oldWidget) =>
      opacity != oldWidget.opacity;
}

class LiquidMaterial extends StatefulWidget {
  final Widget child;
  final BorderRadius radius;
  final bool sheet, content, shadow;
  const LiquidMaterial(
      {super.key,
      required this.child,
      required this.radius,
      this.sheet = false,
      this.content = false,
      this.shadow = true});
  @override
  State<LiquidMaterial> createState() => _LiquidMaterialState();
}

class _LiquidMaterialState extends State<LiquidMaterial> {
  static Future<ui.FragmentProgram?>? _program;
  static bool _reportedBackend = false;
  static bool _reportedShader = false;
  static final Map<bool, ui.ColorFilter> _colorFilters = {};
  static final Map<String, ui.ImageFilter> _sharedBackdropFilters = {};
  ui.FragmentShader? _shader;
  bool _shaderRequested = false;

  /// Reuse the composed backdrop filter across rebuilds and across cards in the
  /// same BackdropGroup. Rebuilding it on every tick or quality flip makes Skia
  /// reallocate backdrop textures on Adreno 530 (one-frame flicker/speckles).
  ui.ImageFilter _backdropFilterFor(double sigma, bool dark) {
    final key = '${sigma.toStringAsFixed(1)}|$dark';
    return _sharedBackdropFilters.putIfAbsent(key, () {
      final colorFilter =
          _colorFilters.putIfAbsent(dark, () => LiquidBackdrop.of(dark).filter);
      return ui.ImageFilter.compose(
        outer: colorFilter,
        inner: ui.ImageFilter.blur(
            sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp),
      );
    });
  }

  @override
  void initState() {
    super.initState();
    if (!_reportedBackend) {
      _reportedBackend = true;
      debugPrint(
          'UniLiquid shaderFilter=${ui.ImageFilter.isShaderFilterSupported}');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadShaderIfNeeded();
  }

  @override
  void didUpdateWidget(LiquidMaterial oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadShaderIfNeeded();
  }

  void _loadShaderIfNeeded() {
    // 嵌套分组和按钮共享外层采样，也不为它们分配用不到的着色器实例。
    // Android（尤其 820A）保持 blur + painter 的固定滤镜拓扑：可见后再把
    // BackdropFilter 热切到 fragment shader 会在部分 GLES 驱动上花屏一帧。
    final nested =
        context.dependOnInheritedWidgetOfExactType<_LiquidDepth>() != null;
    if (!_shaderRequested &&
        !nested &&
        !widget.content &&
        defaultTargetPlatform != TargetPlatform.android &&
        ui.ImageFilter.isShaderFilterSupported) {
      _shaderRequested = true;
      _program ??=
          ui.FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag')
              .then<ui.FragmentProgram?>((p) => p)
              .catchError((Object error) {
        debugPrint('UniLiquid optics fallback: $error');
        return null;
      });
      _program!.then((program) {
        if (mounted && program != null) {
          if (!_reportedShader) {
            _reportedShader = true;
            debugPrint('UniLiquid optical shader ready');
          }
          setState(() => _shader = program.fragmentShader());
        }
      });
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final isControl = !widget.sheet && !widget.content;
    final nested = !widget.content &&
        context.dependOnInheritedWidgetOfExactType<_LiquidDepth>() != null;
    final interaction = LiquidInteraction.of(context);
    final reveal = LiquidReveal.of(context);
    final hasBackdrop = DockWindowScope.of(context)?.hasBackdrop ?? true;
    final amount = interaction.amount.clamp(0.0, 1.0);
    final blur = s.glass && !nested && (hasBackdrop || widget.sheet);
    // Keep the same filter object and render layer across quality transitions.
    // BackdropFilter.enabled below suspends the costly backdrop read when the
    // 820A is degraded without replacing the card's glass fill or layer tree.
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final sigma = isAndroid
        ? (widget.sheet ? 14.0 : 8.0)
        : (s.lowPower
            ? (widget.sheet ? 10.0 : 4.0)
            : (widget.content ? 10.0 : (widget.sheet ? 20.0 : 10.0)));
    ui.ImageFilter filter;
    final shader = _shader;
    if (blur && !s.lowPower && !widget.content && shader != null) {
      filter = ui.ImageFilter.blur(
          sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
      // The engine supplies texture dimensions (0,1) and sampler 0.
      shader.setFloat(2, widget.radius.topLeft.x);
      shader.setFloat(3, 10 + amount * 8);
      shader.setFloat(4, amount);
      shader.setFloat(5, interaction.point.dx);
      shader.setFloat(6, interaction.point.dy);
      filter = ui.ImageFilter.compose(
          outer: ui.ImageFilter.shader(shader), inner: filter);
      filter = ui.ImageFilter.compose(
          outer: _colorFilters.putIfAbsent(
              s.dark, () => LiquidBackdrop.of(s.dark).filter),
          inner: filter);
    } else {
      filter = _backdropFilterFor(sigma, s.dark);
    }
    final useGroupedBackdrop = blur &&
        !widget.sheet &&
        shader == null &&
        BackdropGroup.of(context) != null;
    // Floating sheets/menus (UNI menu, dialogs, All Apps) need a genuine frosted
    // glass veil so they read cleanly over busy desktop content, and remain
    // frosted even inside an overlay window with no cross-window backdrop.
    final List<Color> sheetFrostedColors = !hasBackdrop
        ? (s.dark
            ? const [
                Color(0xE6182636),
                Color(0xDC121D2B),
                Color(0xE00D1622),
              ]
            : const [
                Color(0xF0F1F7FD),
                Color(0xE6E4EEF8),
                Color(0xEAD8E5F2),
              ])
        : (s.dark
            ? const [
                Color(0x88162333),
                Color(0x73101B29),
                Color(0x800C1520),
              ]
            : const [
                Color(0xA6F2F8FE),
                Color(0x94E6F0F9),
                Color(0x9EDCE8F4),
              ]);
    // Panels and cards preserve live backdrop sampling; interactive controls
    // carry a tactile Apple Liquid Glass frosted capsule body so normal-state
    // buttons stay clearly legible in both dark and light appearances.
    final fill = DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: widget.radius,
            gradient: isControl
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: s.dark
                        ? [
                            Colors.white.withValues(alpha: .135 + amount * .05),
                            Colors.white.withValues(alpha: .065 + amount * .03),
                          ]
                        : [
                            Colors.white.withValues(alpha: .64 + amount * .10),
                            Color.alphaBlend(
                                const Color(0x0F0E2238),
                                Colors.white
                                    .withValues(alpha: .38 + amount * .06)),
                          ])
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: widget.sheet && !nested
                        ? sheetFrostedColors
                        : s.liquidFill(
                            nested: nested,
                            sheet: widget.sheet,
                            content: widget.content),
                    stops: const [0, .46, 1])));
    final surface = Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(
          child: blur
              ? (useGroupedBackdrop
                  ? BackdropFilter.grouped(
                      key: const ValueKey('liquid-live-backdrop'),
                      filter: filter,
                      enabled: !s.lowPower,
                      child: fill)
                  : BackdropFilter(
                      key: const ValueKey('liquid-live-backdrop'),
                      filter: filter,
                      enabled: !s.lowPower,
                      child: fill))
              : fill),
      _LiquidDepth(
          // Keep the content's repaints (lyrics, spectrum, media ticks) out of
          // the backdrop pass. Re-evaluating the blur for every child frame is
          // both expensive on 820A and a common source of sampling garbage.
          child: RepaintBoundary(
              child: !nested && reveal != null
                  ? FadeTransition(opacity: reveal, child: widget.child)
                  : widget.child)),
      if (!nested || widget.sheet || isControl || amount > 0)
        Positioned.fill(
            child: IgnorePointer(
                child: CustomPaint(
                    painter: LiquidOpticsPainter(
                        radius: widget.radius,
                        dark: s.dark,
                        amount: amount,
                        point: interaction.point,
                        control: isControl,
                        quiet: widget.content,
                        rimScale: nested && widget.sheet ? .62 : 1)))),
    ]);
    return DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: widget.radius,
            boxShadow: widget.shadow && !nested
                ? [
                    BoxShadow(
                        color:
                            Colors.black.withValues(alpha: s.dark ? .24 : .10),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                        spreadRadius: -3)
                  ]
                : null),
        child: ClipRRect(borderRadius: widget.radius, child: surface));
  }
}

/// Apple Liquid Glass specular optics:
/// - Natural overhead sky lighting (`topCenter` with slight studio tilt) so
///   wide bars and tall panels share one physically coherent light direction;
/// - Active touch (`amount > 0`) bends the specular crest toward the finger and
///   settles back to overhead sky light on release;
/// - Single continuous hairline specular rim + soft top meniscus sheen (no
///   inverted bottom-right double-border artifact), with a crisp outer contour
///   on light glass so normal-state buttons and capsules stay unmistakable.
class LiquidOpticsPainter extends CustomPainter {
  final BorderRadius radius;
  final bool dark, quiet, control;
  final double amount;
  final double rimScale;
  final Offset point;
  const LiquidOpticsPainter(
      {required this.radius,
      required this.dark,
      required this.amount,
      required this.point,
      this.control = false,
      this.quiet = false,
      this.rimScale = 1});
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final fullBleedBar = radius == BorderRadius.zero;
    if (fullBleedBar) {
      // Full-width docked bar: clean overhead glass horizon along the top edge
      // rather than vertical white lines down the left/right screen edges.
      final topAlpha = (dark ? .34 : .72) * rimScale;
      canvas.drawLine(
          const Offset(0, .5),
          Offset(size.width, .5),
          Paint()
            ..strokeWidth = 1
            ..color = Colors.white.withValues(alpha: topAlpha));
      if (!dark) {
        canvas.drawLine(
            const Offset(0, 0),
            Offset(size.width, 0),
            Paint()
              ..strokeWidth = .7
              ..color = const Color(0xFF0E2238).withValues(alpha: .10));
      }
      final sheenH = math.min(size.height * .22, 10.0);
      canvas.drawRect(
          Rect.fromLTWH(0, 1, size.width, sheenH),
          Paint()
            ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white
                      .withValues(alpha: (dark ? .055 : .14) * rimScale),
                  Colors.transparent,
                ]).createShader(Rect.fromLTWH(0, 1, size.width, sheenH)));
      return;
    }

    const ambientBegin = Alignment(-.12, -1.0);
    const ambientEnd = Alignment(.12, 1.0);
    final touchBegin = Alignment(point.dx * 2 - 1, point.dy * 2 - 1);
    final lightBegin = Alignment.lerp(ambientBegin, touchBegin, amount * .58)!;
    final lightEnd = Alignment.lerp(
        ambientEnd, Alignment(-touchBegin.x, -touchBegin.y), amount * .58)!;
    final strength = (quiet ? .62 : 1.0) * rimScale;

    if (control) {
      // Outer hairline contour ensures normal-state pills/buttons are clearly
      // delineated on both bright light glass and dark glass backgrounds.
      final outer = radius.toRRect(rect.deflate(.5));
      canvas.drawRRect(
          outer,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0
            ..color = dark
                ? Colors.white.withValues(alpha: .18 + amount * .12)
                : const Color(0xFF0F243C)
                    .withValues(alpha: .16 + amount * .06));
      final specular = radius.toRRect(rect.deflate(dark ? .6 : 1.25));
      canvas.drawRRect(
          specular,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0 + amount * .35
            ..shader =
                LinearGradient(begin: lightBegin, end: lightEnd, colors: [
              Colors.white.withValues(
                  alpha: (dark ? .44 : .88) + amount * (dark ? .22 : .10)),
              Colors.white.withValues(alpha: dark ? .14 : .34),
              Colors.white.withValues(alpha: dark ? .10 : .24),
              Colors.white.withValues(alpha: dark ? .22 : .46),
            ], stops: const [
              0,
              .34,
              .74,
              1
            ]).createShader(rect));
    } else {
      if (!dark) {
        canvas.drawRRect(
            radius.toRRect(rect.deflate(.45)),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = .9
              ..color = const Color(0xFF0F243C)
                  .withValues(alpha: (.11 * strength).clamp(0.0, 1.0)));
      }
      final edge = radius.toRRect(rect.deflate(dark ? .55 : 1.05));
      canvas.drawRRect(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.05 + amount * .45
            ..shader =
                LinearGradient(begin: lightBegin, end: lightEnd, colors: [
              Colors.white.withValues(
                  alpha: ((dark ? .46 : .82) + amount * .22) * strength),
              Colors.white.withValues(alpha: (dark ? .16 : .34) * strength),
              Colors.white.withValues(alpha: (dark ? .10 : .22) * strength),
              Colors.white.withValues(alpha: (dark ? .21 : .38) * strength),
            ], stops: const [
              0,
              .30,
              .72,
              1
            ]).createShader(rect));
      // Soft top overhead meniscus gleam hugging the upper rim (never bottom-right).
      final sheenH = math.min(size.height * .16, 10.0);
      if (sheenH > 2) {
        canvas.save();
        canvas.clipRRect(edge);
        final band = Rect.fromLTWH(0, 0, size.width, sheenH);
        canvas.drawRect(
            band,
            Paint()
              ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white
                        .withValues(alpha: (dark ? .055 : .13) * strength),
                    Colors.transparent,
                  ]).createShader(band));
        canvas.restore();
      }
    }

    if (amount > 0) {
      final edge = radius.toRRect(rect.deflate(.6));
      final center = Offset(size.width * point.dx, size.height * point.dy);
      canvas.drawRRect(
          edge,
          Paint()
            ..shader = ui.Gradient.radial(
                center, math.max(size.width, size.height) * .8, [
              Colors.white.withValues(alpha: amount * .22),
              Colors.transparent
            ]));
    }
  }

  @override
  bool shouldRepaint(covariant LiquidOpticsPainter old) =>
      old.radius != radius ||
      old.dark != dark ||
      old.control != control ||
      old.amount != amount ||
      old.point != point ||
      old.quiet != quiet ||
      old.rimScale != rimScale;
}
