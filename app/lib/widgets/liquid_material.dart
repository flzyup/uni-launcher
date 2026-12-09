import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ImageFilterContext;
import '../theme/launcher_theme.dart';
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
  ui.FragmentShader? _shader;
  bool _shaderRequested = false;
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
    final nested =
        context.dependOnInheritedWidgetOfExactType<_LiquidDepth>() != null;
    if (!_shaderRequested &&
        !nested &&
        !widget.content &&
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
    final amount = interaction.amount.clamp(0.0, 1.0);
    final blur = s.glass && !nested;
    // 降级只压模糊半径（820A budget），不是把实时采样整层拿掉——拿掉之后
    // 玻璃就退化成不透明色块，卡片和面板全看着是死的。
    final sigma = s.lowPower
        ? (widget.sheet ? 8.0 : 4.0)
        : (widget.content ? 10.0 : (widget.sheet ? 14.0 : 10.0));
    ui.ImageFilter filter = ui.ImageFilter.blur(
        sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
    final shader = _shader;
    if (blur && !s.lowPower && !widget.content && shader != null) {
      // The engine supplies texture dimensions (0,1) and sampler 0.
      shader.setFloat(2, widget.radius.topLeft.x);
      shader.setFloat(3, 10 + amount * 8);
      shader.setFloat(4, amount);
      shader.setFloat(5, interaction.point.dx);
      shader.setFloat(6, interaction.point.dy);
      filter = ui.ImageFilter.compose(
          outer: ui.ImageFilter.shader(shader), inner: filter);
    }
    if (blur) {
      filter =
          ui.ImageFilter.compose(outer: s.liquidBackdrop.filter, inner: filter);
    }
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
                            Colors.white
                                .withValues(alpha: .135 + amount * .05),
                            Colors.white
                                .withValues(alpha: .065 + amount * .03),
                          ]
                        : [
                            Colors.white
                                .withValues(alpha: .64 + amount * .10),
                            Color.alphaBlend(
                                const Color(0x0F0E2238),
                                Colors.white
                                    .withValues(alpha: .38 + amount * .06)),
                          ])
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: s.liquidFill(
                        nested: nested,
                        sheet: widget.sheet,
                        content: widget.content),
                    stops: const [0, .46, 1])));
    final surface = Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(
          child: blur
              ? BackdropFilter(
                  key: const ValueKey('liquid-live-backdrop'),
                  filter: filter,
                  child: fill)
              : fill),
      if (blur && !s.lowPower && !widget.content && shader == null)
        Positioned.fill(
            child: IgnorePointer(
                child: Stack(fit: StackFit.expand, children: [
          for (final band in const [(9.0, 1.035), (4.0, 1.07)])
            ClipPath(
                clipper: _LensRing(widget.radius, band.$1),
                child: BackdropFilter(
                    key: ValueKey('liquid-edge-lens-${band.$1}'),
                    filterConfig: LiquidLensFilter(
                        scale: band.$2 + amount * .025,
                        point: interaction.point),
                    child: const SizedBox.expand())),
        ]))),
      _LiquidDepth(
          child: !nested && reveal != null
              ? FadeTransition(opacity: reveal, child: widget.child)
              : widget.child),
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

/// A size-aware optical magnification filter supported by Skia/GLES on Android
/// 9. It samples the live backdrop; no screenshot or readback is involved.
class LiquidLensFilter implements ImageFilterConfig {
  final double scale;
  final Offset point;
  const LiquidLensFilter(
      {required this.scale, this.point = const Offset(.5, .5)});
  @override
  ui.ImageFilter resolve(ImageFilterContext context) {
    final center = Offset.lerp(
        context.bounds.center,
        context.bounds.topLeft +
            Offset(context.bounds.width * point.dx,
                context.bounds.height * point.dy),
        .12)!;
    final matrix = Matrix4.translationValues(center.dx, center.dy, 0)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
    return ui.ImageFilter.matrix(matrix.storage,
        filterQuality: FilterQuality.medium);
  }

  @override
  ui.ImageFilter? get filter => null;
  @override
  String get debugShortDescription => 'liquidLens($scale)';
}

class _LensRing extends CustomClipper<Path> {
  final BorderRadius radius;
  final double thickness;
  const _LensRing(this.radius, this.thickness);
  @override
  Path getClip(Size size) {
    final outer = radius.toRRect(Offset.zero & size);
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(outer)
      ..addRRect(outer.deflate(thickness.clamp(0, size.shortestSide / 2)));
  }

  @override
  bool shouldReclip(_LensRing old) =>
      old.radius != radius || old.thickness != thickness;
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
    final lightBegin =
        Alignment.lerp(ambientBegin, touchBegin, amount * .58)!;
    final lightEnd =
        Alignment.lerp(ambientEnd, Alignment(-touchBegin.x, -touchBegin.y), amount * .58)!;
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
                : const Color(0xFF0F243C).withValues(alpha: .16 + amount * .06));
      final specular = radius.toRRect(rect.deflate(dark ? .6 : 1.25));
      canvas.drawRRect(
          specular,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0 + amount * .35
            ..shader = LinearGradient(
                begin: lightBegin,
                end: lightEnd,
                colors: [
                  Colors.white.withValues(
                      alpha: (dark ? .44 : .88) + amount * (dark ? .22 : .10)),
                  Colors.white.withValues(alpha: dark ? .14 : .34),
                  Colors.white.withValues(alpha: dark ? .10 : .24),
                  Colors.white.withValues(alpha: dark ? .22 : .46),
                ],
                stops: const [0, .34, .74, 1]).createShader(rect));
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
            ..shader = LinearGradient(
                begin: lightBegin,
                end: lightEnd,
                colors: [
                  Colors.white.withValues(
                      alpha: ((dark ? .46 : .82) + amount * .22) * strength),
                  Colors.white.withValues(alpha: (dark ? .16 : .34) * strength),
                  Colors.white.withValues(alpha: (dark ? .10 : .22) * strength),
                  Colors.white.withValues(alpha: (dark ? .21 : .38) * strength),
                ],
                stops: const [0, .30, .72, 1]).createShader(rect));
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
