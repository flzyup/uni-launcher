import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/liquid_backdrop.dart';
import '../theme/launcher_theme.dart';
import '../theme/wallpaper_brightness.dart';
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

/// Publishes shared, zero-rebuild light modulation sources (dynamic-wallpaper
/// ambient shimmer phase + desktop swipe progress) to [LiquidMaterial].
class LiquidOpticsScope extends InheritedWidget {
  final ValueListenable<double>? ambientPhase;
  final ValueListenable<double>? pagePosition;
  const LiquidOpticsScope(
      {super.key,
      this.ambientPhase,
      this.pagePosition,
      required super.child});

  static LiquidOpticsScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidOpticsScope>();

  @override
  bool updateShouldNotify(LiquidOpticsScope oldWidget) =>
      ambientPhase != oldWidget.ambientPhase ||
      pagePosition != oldWidget.pagePosition;
}

class LiquidMaterial extends StatefulWidget {
  final Widget child;
  final BorderRadius radius;
  final bool sheet, content, shadow, sampleBackdrop, dock;
  const LiquidMaterial(
      {super.key,
      required this.child,
      required this.radius,
      this.sheet = false,
      this.content = false,
      this.shadow = true,
      this.sampleBackdrop = true,
      this.dock = false});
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
  ValueListenable<double>? _cachedAmbient;
  ValueListenable<double>? _cachedPagePos;
  Listenable? _cachedOpticsRepaint;

  Listenable? _opticsRepaintFor(
      ValueListenable<double>? ambient, ValueListenable<double>? pagePos) {
    if (identical(ambient, _cachedAmbient) &&
        identical(pagePos, _cachedPagePos)) {
      return _cachedOpticsRepaint;
    }
    _cachedAmbient = ambient;
    _cachedPagePos = pagePos;
    if (ambient == null && pagePos == null) {
      _cachedOpticsRepaint = null;
    } else if (ambient != null && pagePos != null) {
      _cachedOpticsRepaint = Listenable.merge([ambient, pagePos]);
    } else {
      _cachedOpticsRepaint = ambient ?? pagePos;
    }
    return _cachedOpticsRepaint;
  }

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
    final isControl = !widget.sheet && !widget.content && !widget.dock;
    final nested = !widget.content &&
        context.dependOnInheritedWidgetOfExactType<_LiquidDepth>() != null;
    final interaction = LiquidInteraction.of(context);
    final reveal = LiquidReveal.of(context);
    final hasBackdrop = DockWindowScope.of(context)?.hasBackdrop ?? true;
    final amount = interaction.amount.clamp(0.0, 1.0);
    // 实时玻璃默认走降级：滤镜留在树上，但 samplesBackdrop 为假，
    // 不推 BackdropFilterLayer。频谱 20Hz 重绘因此不会让 Adreno 530
    // 把整屏背景重新采样。音乐卡还能再关掉 sampleBackdrop，连这层
    // 挂起的滤镜也不建。
    final blur = widget.sampleBackdrop &&
        s.glass &&
        !nested &&
        (hasBackdrop || widget.sheet);
    // Keep the same filter object and render layer across quality transitions.
    // BackdropFilter.enabled below suspends the costly backdrop read when the
    // 820A is degraded without replacing the card's glass fill or layer tree.
    // 采样一停，滤镜连同它对背景的压暗一起消失，可读性由 GlassVeil 的
    // 遮罩补回来：浮层背后是桌面内容，按最坏情况压；卡片和按钮只看
    // 自己位置上壁纸的亮度，暗处保持全透。
    final samples = blur && s.samplesBackdrop && hasBackdrop;
    final veil =
        !widget.dock && s.liquidGlass && s.glass && !nested && !samples;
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
    // Floating sheets/menus (UNI menu, dialogs, All Apps) must read cleanly
    // over busy desktop content. With live glass off or backdrop sampling
    // suppressed (e.g. spectrum-heavy sheets), fall back to opaque frost so
    // underlying content never bleeds through.
    final List<Color> sheetFrostedColors = (!s.glass || !widget.sampleBackdrop)
        ? (s.dark
            ? const [
                Color(0xF0182636),
                Color(0xEA121D2B),
                Color(0xEE0D1622),
              ]
            : const [
                Color(0xF5F1F7FD),
                Color(0xF0E4EEF8),
                Color(0xF2D8E5F2),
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
    // 底栏在「底栏背景」开启时始终使用通透的液态玻璃色阶（不论实时玻璃是否开启），
    // 确保动态与照片壁纸能透过底栏清晰显现，仅靠顶部弯月折射与亮边形成悬浮界限。
    final List<Color> dockFrostedColors = s.dark
        ? (s.glass
            ? const [
                Color(0x66162333),
                Color(0x52101B29),
                Color(0x5E0C1520),
              ]
            : const [
                Color(0x88182636),
                Color(0x76121D2B),
                Color(0x800D1622),
              ])
        : (s.glass
            ? const [
                Color(0x7CF2F8FE),
                Color(0x68E6F0F9),
                Color(0x72DCE8F4),
              ]
            : const [
                Color(0x96F1F7FD),
                Color(0x84E4EEF8),
                Color(0x8CD8E5F2),
              ]);
    // Panels and cards preserve live backdrop sampling; interactive controls
    // carry a tactile Apple Liquid Glass frosted capsule body so normal-state
    // buttons stay clearly legible in both dark and light appearances.
    final List<Color> bodyColors = widget.dock
        ? dockFrostedColors
        : widget.sheet && !nested
            ? sheetFrostedColors
            : s.liquidFill(
                nested: nested,
                sheet: widget.sheet,
                content: widget.content);
    final bool radialCardSheen = widget.content && !widget.dock && !widget.sheet;
    final Gradient bodyGradient = isControl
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
                        Colors.white.withValues(alpha: .38 + amount * .06)),
                  ])
        : (radialCardSheen
            ? RadialGradient(
                center: const Alignment(-0.88, -1.0),
                radius: 1.15,
                colors: bodyColors,
                stops: const [0.0, 0.45, 1.0],
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: bodyColors,
                stops: const [0, .46, 1]));
    final fill = DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: widget.radius,
            gradient: bodyGradient));
    final backdrop = blur
        ? (useGroupedBackdrop
            ? BackdropFilter.grouped(
                key: const ValueKey('liquid-live-backdrop'),
                filter: filter,
                enabled: s.samplesBackdrop,
                child: fill)
            : BackdropFilter(
                key: const ValueKey('liquid-live-backdrop'),
                filter: filter,
                enabled: s.samplesBackdrop,
                child: fill))
        : fill;
    // 模糊层和前景各裁一次。频谱在前景里持续重绘，和 BackdropFilter 共用
    // 一个 Clip 时，Adreno 530 会把整屏背景重新采样并闪一帧。
    final surface = Stack(fit: StackFit.passthrough, children: [
      if (veil)
        Positioned.fill(
            child: IgnorePointer(
                child: ClipRRect(
                    borderRadius: widget.radius,
                    child: GlassVeil(
                        style: s,
                        radius: widget.radius,
                        adaptive: !widget.sheet,
                        scope: WallpaperBrightnessScope.of(context))))),
      Positioned.fill(
          child: IgnorePointer(
              child: ClipRRect(borderRadius: widget.radius, child: backdrop))),
      ClipRRect(
          borderRadius: widget.radius,
          child: Stack(fit: StackFit.passthrough, children: [
            _LiquidDepth(
                // Keep the content's repaints (lyrics, spectrum, media ticks) out of
                // the backdrop pass. Re-evaluating the blur for every child frame is
                // both expensive on 820A and a common source of sampling garbage.
                child: RepaintBoundary(
                    child: !nested && reveal != null
                        ? FadeTransition(opacity: reveal, child: widget.child)
                        : widget.child)),
            if (!nested || widget.sheet || isControl || amount > 0)
              Builder(builder: (context) {
                final motionActive = s.liquidGlass &&
                    s.liquidOpticsMotion &&
                    !nested &&
                    !widget.sheet &&
                    !MediaQuery.disableAnimationsOf(context);
                final opticsScope =
                    motionActive ? LiquidOpticsScope.of(context) : null;
                final ambient = motionActive ? opticsScope?.ambientPhase : null;
                final pagePos = motionActive ? opticsScope?.pagePosition : null;
                return Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(
                            painter: LiquidOpticsPainter(
                                radius: widget.radius,
                                dark: s.dark,
                                amount: amount,
                                point: interaction.point,
                                control: isControl,
                                quiet: widget.content,
                                fullBleed: widget.dock &&
                                    widget.radius == BorderRadius.zero,
                                rimScale: nested && widget.sheet ? .62 : 1,
                                motionEnabled: s.liquidOpticsMotion,
                                ambientPhase: ambient,
                                pagePosition: pagePos,
                                repaint: _opticsRepaintFor(ambient, pagePos)))));
              }),
          ])),
    ]);
    if (!widget.shadow || nested) return surface;
    return CustomPaint(
        painter: _LiquidOuterShadowPainter(
            radius: widget.radius, dark: s.dark),
        child: surface);
  }
}

/// Outer-only drop shadow that clips out the translucent glass interior so
/// shadow paint never bleeds through and stains the card grey/dark.
class _LiquidOuterShadowPainter extends CustomPainter {
  final BorderRadius radius;
  final bool dark;
  const _LiquidOuterShadowPainter({required this.radius, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final cardRRect = radius.toRRect(rect);
    final shadowRRect =
        radius.toRRect(rect.shift(const Offset(3, 7)).deflate(1.5));
    final cutout = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(36))
      ..addRRect(cardRRect);
    canvas.save();
    canvas.clipPath(cutout);
    canvas.drawRRect(
        shadowRRect,
        Paint()
          ..color = dark
              ? Colors.black.withValues(alpha: .30)
              : const Color(0xFF0F243C).withValues(alpha: .105)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidOuterShadowPainter old) =>
      old.radius != radius || old.dark != dark;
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
  final bool dark, quiet, control, fullBleed, motionEnabled;
  final double amount;
  final double rimScale;
  final Offset point;
  final ValueListenable<double>? ambientPhase;
  final ValueListenable<double>? pagePosition;
  LiquidOpticsPainter(
      {required this.radius,
      required this.dark,
      required this.amount,
      required this.point,
      this.control = false,
      this.quiet = false,
      this.fullBleed = false,
      this.rimScale = 1,
      this.motionEnabled = true,
      this.ambientPhase,
      this.pagePosition,
      super.repaint});
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // Shared light modulation source (same ambientPhase tick & swipe curve
    // across desktop cards and the liquid dock): dynamic wallpapers add a
    // gentle ambient shimmer, swipes glide the crest along the top bezel,
    // and touch bends toward finger.
    final double touchFactor = motionEnabled ? amount : 0.0;
    final double phase = (motionEnabled ? ambientPhase?.value : null) ?? 0.0;
    final double driftWave = ambientPhase != null && motionEnabled
        ? (0.5 - 0.5 * math.cos(phase * 0.95))
        : 0.0;
    final double driftX = 0.16 * driftWave;
    final double driftY = 0.035 * driftWave;
    final double pos = (motionEnabled ? pagePosition?.value : null) ?? 0.0;
    // Smooth periodic curve: 0 at every settled integer page, peaking at +1.0
    // halfway through any swipe in either direction (no clamp deadzone or 0.5 jump).
    final double swipeTravel = pagePosition != null && motionEnabled
        ? (0.5 - 0.5 * math.cos(pos * 2 * math.pi))
        : 0.0;
    final double swipeShiftX = swipeTravel * 0.32;
    final double swipeShiftY = swipeTravel * 0.04;
    final double baseX = (0.06 + driftX + swipeShiftX).clamp(0.0, 0.42);
    final double baseY = (0.0 + driftY + swipeShiftY).clamp(0.0, 0.12);

    if (fullBleed) {
      // Full-width docked bar: clean overhead glass horizon along the top edge
      // rather than vertical white lines down the left/right screen edges.
      // When ambientPhase/pagePosition are active, the specular crest glides
      // smoothly across the top edge in lockstep with desktop cards.
      final hasMotion =
          motionEnabled && (ambientPhase != null || pagePosition != null);
      final topAlpha = (dark ? .34 : .72) * rimScale;
      if (hasMotion) {
        final peakX = size.width * baseX;
        final crestRadius = math.max(size.height * 2.2, size.width * 0.46);
        final List<Color> lineColors = dark
            ? [
                Colors.white.withValues(alpha: (.76 * rimScale).clamp(0.0, 1.0)),
                const Color(0xFFD6EEFF).withValues(alpha: .42 * rimScale),
                const Color(0xFFBEDEFF).withValues(alpha: .28 * rimScale),
                Colors.white.withValues(alpha: .16 * rimScale),
              ]
            : [
                Colors.white.withValues(alpha: (.96 * rimScale).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: .76 * rimScale),
                Colors.white.withValues(alpha: .54 * rimScale),
                Colors.white.withValues(alpha: .40 * rimScale),
              ];
        canvas.drawLine(
            const Offset(0, .5),
            Offset(size.width, .5),
            Paint()
              ..strokeWidth = 1
              ..shader = ui.Gradient.radial(
                Offset(peakX, .5),
                crestRadius,
                lineColors,
                const [0.0, 0.30, 0.65, 1.0],
              ));
      } else {
        canvas.drawLine(
            const Offset(0, .5),
            Offset(size.width, .5),
            Paint()
              ..strokeWidth = 1
              ..color = Colors.white.withValues(alpha: topAlpha));
      }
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
      if (hasMotion) {
        final peakX = size.width * baseX;
        final sheenRadius = math.max(size.height * 2.0, size.width * 0.28);
        canvas.drawRect(
            Rect.fromLTWH(0, 1, size.width, sheenH),
            Paint()
              ..shader = ui.Gradient.radial(
                Offset(peakX, 0),
                sheenRadius,
                [
                  Colors.white
                      .withValues(alpha: (dark ? .14 : .26) * rimScale),
                  Colors.transparent,
                ],
              ));
      }
      return;
    }

    final edge = radius.toRRect(rect.deflate(.45));
    final strokeW = 0.9 + amount * .32;
    final scale = rimScale;
    final isWideBar = !control && size.width > size.height * 6;
    if (isWideBar) {
      // Ultra-wide floating bar (e.g. ~1888x86 dock): draw a uniform hairline
      // perimeter rim plus a wide horizontal specular crest gliding along the
      // top bezel so it reads with the same proportional sheen as desktop cards
      // without brightening the bottom rim.
      final baseColor = dark
          ? const Color(0xFFBEDEFF).withValues(alpha: .16 * scale)
          : const Color(0xFF0F243C).withValues(alpha: .13 * scale);
      canvas.drawRRect(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..color = baseColor);
      final peakX = size.width *
          (baseX + touchFactor * (point.dx - baseX) * 0.58);
      final crestHalfW = math.max(size.height * 2.5, size.width * 0.24);
      final peakAlpha = dark
          ? ((0.82 + amount * .16) * scale).clamp(0.0, 1.0)
          : ((0.96 + amount * .04) * scale).clamp(0.0, 1.0);
      final midColor = dark
          ? const Color(0xFFD6EEFF).withValues(alpha: .38 * scale)
          : Colors.white.withValues(alpha: .54 * scale);
      final endColor = dark
          ? const Color(0xFFBEDEFF).withValues(alpha: .0)
          : Colors.white.withValues(alpha: .0);
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height * 0.62));
      canvas.drawRRect(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW + 0.15
            ..shader = ui.Gradient.linear(
              Offset(peakX - crestHalfW, 0),
              Offset(peakX + crestHalfW, 0),
              [endColor, midColor, Colors.white.withValues(alpha: peakAlpha), midColor, endColor],
              const [0.0, 0.24, 0.5, 0.76, 1.0],
            ));
      canvas.restore();
      if (motionEnabled && (ambientPhase != null || pagePosition != null)) {
        final sheenH = math.min(size.height * .28, 22.0);
        canvas.save();
        canvas.clipRRect(edge);
        canvas.drawRect(
            Rect.fromLTWH(0, 0, size.width, sheenH),
            Paint()
              ..shader = ui.Gradient.radial(
                Offset(peakX, 0),
                crestHalfW,
                [
                  Colors.white
                      .withValues(alpha: (dark ? .14 : .26) * rimScale),
                  Colors.transparent,
                ],
              ));
        canvas.restore();
      }
      if (amount > 0) {
        final touchCenter = Offset(size.width * point.dx, size.height * point.dy);
        canvas.drawRRect(
            edge,
            Paint()
              ..shader = ui.Gradient.radial(
                  touchCenter, math.max(size.width, size.height) * .8, [
                Colors.white.withValues(alpha: amount * .22),
                Colors.transparent
              ]));
      }
      return;
    }

    final center = Offset(
      size.width * (baseX + touchFactor * (point.dx - baseX) * 0.58),
      size.height * (baseY + touchFactor * (point.dy - baseY) * 0.48),
    );
    final rimRadius = math.max(
      size.height * 0.96,
      math.min(size.width * 0.48, size.height * 1.15),
    );

    final List<Color> rimColors;
    if (dark) {
      final peak = ((control ? .68 : .76) + amount * .18) * scale;
      rimColors = [
        Colors.white.withValues(alpha: peak.clamp(0.0, 1.0)),
        const Color(0xFFD6EEFF).withValues(alpha: .30 * scale),
        const Color(0xFFBEDEFF).withValues(alpha: .10 * scale),
        Colors.white.withValues(alpha: .045 * scale),
      ];
    } else {
      final peak = (.95 + amount * .05) * scale;
      rimColors = [
        Colors.white.withValues(alpha: peak.clamp(0.0, 1.0)),
        Colors.white.withValues(alpha: .46 * scale),
        const Color(0xFF0F243C)
            .withValues(alpha: (control ? .13 : .10) * scale),
        const Color(0xFF0F243C)
            .withValues(alpha: (control ? .16 : .13) * scale),
      ];
    }
    canvas.drawRRect(
        edge,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..shader = ui.Gradient.radial(
            center,
            rimRadius,
            rimColors,
            const [0.0, 0.32, 0.68, 1.0],
          ));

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
      old.fullBleed != fullBleed ||
      old.rimScale != rimScale ||
      old.motionEnabled != motionEnabled ||
      !identical(old.ambientPhase, ambientPhase) ||
      !identical(old.pagePosition, pagePosition);
}

/// Scrim that stands in for the suspended backdrop filter. It carries the
/// material's contrast floor, so the fill above it stays as translucent as
/// the live glass.
class GlassVeil extends LeafRenderObjectWidget {
  final SurfaceStyle style;
  final BorderRadius radius;

  /// Ask the wallpaper how bright it is under this surface. Off for sheets,
  /// whose backdrop is unknown desktop content.
  final bool adaptive;
  final WallpaperBrightnessScope? scope;
  const GlassVeil(
      {required this.style,
      required this.radius,
      required this.adaptive,
      required this.scope});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderGlassVeil(
      style: style, radius: radius, adaptive: adaptive, scope: scope);

  @override
  void updateRenderObject(BuildContext context, RenderGlassVeil renderObject) {
    renderObject
      ..style = style
      ..radius = radius
      ..adaptive = adaptive
      ..scope = scope;
  }
}

class RenderGlassVeil extends RenderBox {
  RenderGlassVeil(
      {required SurfaceStyle style,
      required BorderRadius radius,
      required bool adaptive,
      required WallpaperBrightnessScope? scope})
      : _style = style,
        _radius = radius,
        _adaptive = adaptive,
        _scope = scope;

  SurfaceStyle _style;
  SurfaceStyle get style => _style;
  set style(SurfaceStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsPaint();
  }

  BorderRadius _radius;
  BorderRadius get radius => _radius;
  set radius(BorderRadius value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  bool _adaptive;
  bool get adaptive => _adaptive;
  set adaptive(bool value) {
    if (value == _adaptive) return;
    _adaptive = value;
    markNeedsPaint();
  }

  WallpaperBrightnessScope? _scope;
  WallpaperBrightnessScope? get scope => _scope;
  set scope(WallpaperBrightnessScope? value) {
    if (identical(value, _scope)) return;
    _scope = value;
    markNeedsPaint();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
  }

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    // The worst backdrop for light ink is white, for dark ink black.
    final worst = _style.dark ? 1.0 : 0.0;
    final level = _adaptive
        ? (_scope?.levelBehind(this, lightInk: _style.dark) ?? worst)
        : worst;
    final alpha = _style.stillGlassAlpha(level);
    if (alpha <= 0) return;
    final rect = offset & size;
    final Paint paint;
    if (!_style.dark && _adaptive) {
      // Keep bottom-right at the exact contrast floor (`alpha`), while lifting
      // top-left slightly with luminous pearl-ice light so dark wallpapers under
      // light mode look like frosted crystal rather than a flat matte grey slab.
      final hiAlpha = (alpha + .14).clamp(alpha, .76);
      paint = Paint()
        ..shader = ui.Gradient.radial(
          Offset(rect.left + rect.width * .08, rect.top),
          math.max(rect.width * .78, rect.height * 1.15),
          [
            const Color(0xFFF6FAFF).withValues(alpha: hiAlpha),
            const Color(0xFFEDF5FD).withValues(alpha: (alpha + .04).clamp(alpha, .68)),
            _style.stillGlassVeil.withValues(alpha: alpha),
          ],
          const [0.0, 0.50, 1.0],
        );
    } else {
      paint = Paint()
        ..color = _style.stillGlassVeil.withValues(alpha: alpha);
    }
    if (_radius.topLeft == Radius.zero) {
      context.canvas.drawRect(rect, paint);
      return;
    }
    context.canvas.drawRRect(
        RRect.fromRectAndCorners(rect,
            topLeft: _radius.topLeft,
            topRight: _radius.topRight,
            bottomLeft: _radius.bottomLeft,
            bottomRight: _radius.bottomRight),
        paint);
  }
}
