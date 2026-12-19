import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'border_beam.dart';
import 'page_transition.dart';

/// Pure-vector procedural dynamic wallpaper widget engineered for MSM8996 /
/// Adreno 530 (820A):
/// - Zero real-time blur filters, zero `saveLayer`, zero bitmap decoding.
/// - Reuses the engine's single [DecorationClock.shared] ticker (30 Hz normal,
///   15 Hz when [SurfaceStyle.lowPower] is active).
/// - Automatically freezes on its current frame when backgrounded, occluded by
///   another route (`TickerMode`), during desktop page swipes, when reduced
///   motion is enabled, or when fading out during a carousel transition.
/// - Drives only a [ValueNotifier] bound to [CustomPainter.repaint] inside a
///   [RepaintBoundary], so animation frames never rebuild widgets.
class DynamicWallpaper extends StatefulWidget {
  /// Default time offset (seconds) rendered for static thumbnails, reduced
  /// motion, and initial frames so every preset lands on a rich composition.
  static const double staticHeroTime = 4.2;

  /// Widget tests settle the full desktop with `pumpAndSettle`. A visible
  /// dynamic wallpaper keeps [DecorationClock] scheduled, so settle never
  /// returns. Tests that assert the live clock set this to true.
  static bool animateInWidgetTests = false;

  final String presetId;
  final bool animate;

  const DynamicWallpaper({
    super.key,
    required this.presetId,
    this.animate = true,
  });

  static bool isDynamicId(String id) => switch (id) {
        'live_solaris' ||
        'live_horizon' ||
        'live_prism_tide' ||
        'live_aurora' ||
        'live_alpine' ||
        'live_prism' ||
        'live_starrails' ||
        'live_velvet' =>
          true,
        _ => false,
      };

  @override
  State<DynamicWallpaper> createState() => _DynamicWallpaperState();
}

class _DynamicWallpaperState extends State<DynamicWallpaper>
    with WidgetsBindingObserver {
  /// Remembers the last animated timestamp per preset so outgoing carousel
  /// transition frames freeze seamlessly on their exact last frame even if
  /// `AnimatedSwitcher` reparents the outgoing child.
  static final Map<String, double> _lastTimeByPreset = {};

  late final ValueNotifier<double> _time = ValueNotifier<double>(
    widget.animate
        ? (_lastTimeByPreset[widget.presetId] ??
            DynamicWallpaper.staticHeroTime)
        : DynamicWallpaper.staticHeroTime,
  );
  bool _registered = false;
  bool _observing = false;
  bool _foreground = true;
  bool _lowPower = false;
  DynamicWallpaperPainter? _painter;

  late final void Function(Duration played, Duration dt) _onClock =
      (_, dt) {
    final step = (dt.inMicroseconds / 1000000.0).clamp(0.0, 0.1);
    if (step > 0) {
      final next = _time.value + step;
      _time.value = next;
      _lastTimeByPreset[widget.presetId] = next;
    }
  };

  void _syncObserver() {
    if (widget.animate && !_observing) {
      _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    } else if (!widget.animate && _observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _syncObserver();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant DynamicWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presetId != widget.presetId) {
      _painter = null;
    }
    _syncObserver();
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isLifecycleVisible(state);
    _sync();
  }

  DecorationRate get _rate =>
      _lowPower ? DecorationRate.eco : DecorationRate.full;

  /// `AutomatedTestWidgetsFlutterBinding` / `LiveTestWidgetsFlutterBinding`
  /// both contain this type name. Production bindings do not.
  bool get _holdTickerInWidgetTest =>
      !DynamicWallpaper.animateInWidgetTests &&
      WidgetsBinding.instance.runtimeType
          .toString()
          .contains('TestWidgetsFlutterBinding');

  void _sync() {
    _lowPower = SurfaceStyle.of(context).lowPower;
    final visible = _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !DesktopMotionScope.movingOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final shouldAnimate = widget.animate &&
        visible &&
        !reduced &&
        !_holdTickerInWidgetTest;

    if (shouldAnimate != _registered) {
      if (shouldAnimate) {
        DecorationClock.shared.add(_onClock, rate: _rate);
      } else {
        DecorationClock.shared.remove(_onClock);
      }
      _registered = shouldAnimate;
    }
    if (_registered) {
      DecorationClock.shared.setRate(_onClock, _rate);
    }
  }

  @override
  void dispose() {
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    if (_registered) {
      DecorationClock.shared.remove(_onClock);
      _registered = false;
    }
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = _painter ??= DynamicWallpaperPainter(
      presetId: widget.presetId,
      time: _time,
    );
    return RepaintBoundary(
      child: CustomPaint(
        key: ValueKey('dynamic-wallpaper-paint-${widget.presetId}'),
        isComplex: true,
        willChange: widget.animate,
        painter: painter,
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DeterministicRng {
  int _a;
  _DeterministicRng(int seed) : _a = seed & 0xFFFFFFFF;

  double nextDouble() {
    _a = (_a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = (_a ^ (_a >>> 15)) & 0xFFFFFFFF;
    t = _imul32(t, 1 | _a);
    t = (t + _imul32((t ^ (t >>> 7)) & 0xFFFFFFFF, 61 | t)) & 0xFFFFFFFF;
    t = (t ^ (t >>> 14)) & 0xFFFFFFFF;
    return t / 4294967296.0;
  }

  static int _imul32(int a, int b) {
    final aHi = (a >>> 16) & 0xFFFF;
    final aLo = a & 0xFFFF;
    final bHi = (b >>> 16) & 0xFFFF;
    final bLo = b & 0xFFFF;
    return ((aLo * bLo) + (((aHi * bLo + aLo * bHi) & 0xFFFF) << 16)) &
        0xFFFFFFFF;
  }
}

class _AuroraStar {
  final double x, y, rad, phase, speed;
  final Color tint;
  const _AuroraStar(
      this.x, this.y, this.rad, this.phase, this.speed, this.tint);
}

class _AlpineMote {
  final double x, y, rad, speed, drift, phase;
  const _AlpineMote(
      this.x, this.y, this.rad, this.speed, this.drift, this.phase);
}

class _StarTrail {
  final double radius, angle, arc, speed, width, alpha;
  final bool head;
  final int r, g, b;
  const _StarTrail(this.radius, this.angle, this.arc, this.speed, this.width,
      this.alpha, this.head, this.r, this.g, this.b);
}

final List<_AuroraStar> _auroraStars = () {
  final rng = _DeterministicRng(4207);
  return List<_AuroraStar>.generate(64, (_) {
    final x = rng.nextDouble();
    final y = rng.nextDouble() * 0.62;
    final rad = 0.45 + rng.nextDouble() * 1.15;
    final phase = rng.nextDouble() * math.pi * 2;
    final speed = 0.5 + rng.nextDouble() * 1.2;
    final pick = rng.nextDouble();
    final tint = pick < 0.25
        ? const Color(0xFFB9E4FF)
        : (pick < 0.40 ? const Color(0xFFFFE7C4) : const Color(0xFFFFFFFF));
    return _AuroraStar(x, y, rad, phase, speed, tint);
  }, growable: false);
}();

final List<_AlpineMote> _alpineMotes = () {
  final rng = _DeterministicRng(8812);
  return List<_AlpineMote>.generate(24, (_) {
    return _AlpineMote(
      0.18 + rng.nextDouble() * 0.68,
      0.18 + rng.nextDouble() * 0.56,
      0.9 + rng.nextDouble() * 1.6,
      0.012 + rng.nextDouble() * 0.018,
      0.4 + rng.nextDouble() * 0.9,
      rng.nextDouble() * math.pi * 2,
    );
  }, growable: false);
}();

/// Enough concentric bands to read as a sky of trails. The previous 92 bands
/// were split into three round-capped arcs each (~276 tessellations per
/// frame), which missed vsync on Adreno 530 and flashed the panel.
const int _celestialTrailCount = 40;

final List<_StarTrail> _celestialTrails = () {
  final rng = _DeterministicRng(9905);
  const palette = <List<int>>[
    [172, 218, 255],
    [228, 240, 255],
    [255, 246, 228],
    [255, 214, 168],
    [148, 198, 255],
  ];
  return List<_StarTrail>.generate(_celestialTrailCount, (i) {
    final band = i / _celestialTrailCount;
    final col = palette[(rng.nextDouble() * palette.length).floor()];
    // Outer bands are slightly thicker so fewer trails still fill the sky.
    final width = (0.7 + rng.nextDouble() * 1.35) * (1.0 + 0.32 * band);
    return _StarTrail(
      0.06 + math.pow(band, 1.08).toDouble() * 0.98 + (rng.nextDouble() - 0.5) * 0.015,
      rng.nextDouble() * math.pi * 2,
      0.14 + rng.nextDouble() * 0.52,
      0.028 + (1 - band) * 0.012 + rng.nextDouble() * 0.008,
      width,
      0.22 + rng.nextDouble() * 0.65,
      rng.nextDouble() > 0.48,
      col[0],
      col[1],
      col[2],
    );
  }, growable: false);
}();

class _CelestialMeteor {
  final math.Random _rng;
  double _lastT = double.nan;
  double startT = 0.0;
  double duration = 1.1;
  double startX = 0.42;
  double startY = 0.12;
  double dx = -0.26;
  double dy = 0.22;
  double tailFactor = 0.33;
  double widthScale = 1.0;
  double alphaScale = 1.0;

  _CelestialMeteor([math.Random? rng]) : _rng = rng ?? math.Random();

  void _scheduleAfter(double baseT, {bool initial = false}) {
    final minDelay = initial ? 0.9 : 2.6;
    final delaySpan = initial ? 3.8 : 6.4;
    startT = baseT + minDelay + _rng.nextDouble() * delaySpan;
    duration = 0.85 + _rng.nextDouble() * 0.55;
    startX = 0.12 + _rng.nextDouble() * 0.76;
    startY = 0.05 + _rng.nextDouble() * 0.42;
    final dir = startX < 0.28
        ? 1.0
        : (startX > 0.72 ? -1.0 : (_rng.nextBool() ? -1.0 : 1.0));
    dx = dir * (0.16 + _rng.nextDouble() * 0.18);
    dy = 0.13 + _rng.nextDouble() * 0.15;
    tailFactor = 0.26 + _rng.nextDouble() * 0.12;
    widthScale = 0.85 + _rng.nextDouble() * 0.45;
    alphaScale = 0.78 + _rng.nextDouble() * 0.22;
  }

  /// Advances state for timestamp [t] and returns progress `0..1` while falling,
  /// or `null` while waiting between meteors.
  double? progressAt(double t) {
    if (_lastT.isNaN || t < _lastT) {
      _scheduleAfter(t, initial: true);
    } else if (t >= startT + duration) {
      _scheduleAfter(t);
    }
    _lastT = t;
    if (t < startT || t >= startT + duration) return null;
    return ((t - startT) / duration).clamp(0.0, 1.0);
  }
}

class _CelestialLayers {
  final ui.Picture back;
  final ui.Picture front;
  const _CelestialLayers(this.back, this.front);

  void dispose() {
    back.dispose();
    front.dispose();
  }
}

/// Sky, nebula, atmosphere, and planet body depend only on canvas size.
/// Keyed so a full-screen wallpaper and a library thumbnail do not thrash.
final LinkedHashMap<int, _CelestialLayers> _celestialLayerCache = LinkedHashMap();

/// Aurora night sky + dome glow (back) and fjord + lake (front) are static per size.
final LinkedHashMap<int, _CelestialLayers> _auroraLayerCache = LinkedHashMap();

/// Alpine dawn sky gradient is static per size.
final LinkedHashMap<int, ui.Picture> _alpineSkyCache = LinkedHashMap();

/// Solaris Halo static space background & star dust cached per size.
final LinkedHashMap<int, ui.Picture> _solarisBackdropCache = LinkedHashMap();

/// Prism Tide static daylight sky backdrop cached per size.
final LinkedHashMap<int, ui.Picture> _prismTideBackdropCache = LinkedHashMap();

class _PrismBokeh {
  final double x, phase, speed, sway, radius;
  final bool white;
  const _PrismBokeh(
      this.x, this.phase, this.speed, this.sway, this.radius, this.white);
}

final List<_PrismBokeh> _prismBokehs = () {
  final rng = _DeterministicRng(9173);
  return List<_PrismBokeh>.generate(14, (i) {
    return _PrismBokeh(
      rng.nextDouble(),
      rng.nextDouble(),
      0.045 + (i % 4) * 0.015,
      0.025 + (i % 3) * 0.012,
      0.024 + (i % 5) * 0.011,
      i % 2 == 0,
    );
  }, growable: false);
}();

/// Pure Canvas 2D painter for all 6 automotive procedural dynamic wallpapers.
class DynamicWallpaperPainter extends CustomPainter {
  final String presetId;
  final ValueNotifier<double> time;

  // Scratch paints reused across frames to avoid per-frame allocations.
  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  final Path _path = Path();

  // Contour ridges, reused so the 30 Hz march does not allocate.
  Float64List _ridgeX = Float64List(0);
  Float64List _ridgeY = Float64List(0);
  Float64List _ridgeE = Float64List(0);
  Float64List _ridgeZ = Float64List(0);
  int _ridgeStride = 0;

  final _CelestialMeteor _meteor;

  @visibleForTesting
  ({double startT, double startX, double startY, double dx, double dy})
      get debugMeteorState => (
            startT: _meteor.startT,
            startX: _meteor.startX,
            startY: _meteor.startY,
            dx: _meteor.dx,
            dy: _meteor.dy,
          );

  DynamicWallpaperPainter({
    required this.presetId,
    required this.time,
    math.Random? meteorRandom,
  })  : _meteor = _CelestialMeteor(meteorRandom),
        super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final t = time.value;
    switch (presetId) {
      case 'live_solaris':
        _paintSolarisHalo(canvas, size.width, size.height, t);
      case 'live_horizon':
        _paintSilkHorizon(canvas, size.width, size.height, t);
      case 'live_prism_tide':
        _paintPrismTide(canvas, size.width, size.height, t);
      case 'live_aurora':
        _paintSilkAurora(canvas, size.width, size.height, t);
      case 'live_alpine':
        _paintAlpineMist(canvas, size.width, size.height, t);
      case 'live_prism':
        _paintLiquidPrism(canvas, size.width, size.height, t);
      case 'live_starrails':
        _paintCelestialTrails(canvas, size.width, size.height, t);
      case 'live_velvet':
        _paintVelvetDunes(canvas, size.width, size.height, t);
      default:
        _paintSilkAurora(canvas, size.width, size.height, t);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant DynamicWallpaperPainter oldDelegate) =>
      oldDelegate.presetId != presetId || oldDelegate.time != time;

  // ===========================================================================
  // 1. 丝绸极光 (Silk Aurora)
  // ===========================================================================
  _CelestialLayers _auroraLayersFor(double w, double h) {
    final key = Object.hash(w, h);
    final cached = _auroraLayerCache[key];
    if (cached != null) return cached;
    final layers = _CelestialLayers(
      _recordCelestial((canvas) {
        final full = Rect.fromLTWH(0, 0, w, h);
        _fillPaint
          ..blendMode = BlendMode.srcOver
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, h),
            const [
              Color(0xFF020710),
              Color(0xFF071525),
              Color(0xFF0B2232),
              Color(0xFF040A12),
            ],
            const [0.0, 0.45, 0.78, 1.0],
          );
        canvas.drawRect(full, _fillPaint);
        _fillPaint.shader = ui.Gradient.radial(
          Offset(w * 0.56, h * 0.36),
          w * 0.65,
          const [
            Color(0x2926A594),
            Color(0x14225892),
            Color(0x00000000),
          ],
          const [0.0, 0.55, 1.0],
        );
        canvas.drawRect(full, _fillPaint);
      }),
      _recordCelestial((canvas) {
        final lakeY = h * 0.84;
        _path
          ..reset()
          ..moveTo(0, lakeY);
        for (var i = 0; i <= 48; i++) {
          final u = i / 48.0;
          final s1 = math.sin(u * math.pi * 1.15 + 0.3);
          final peak = s1 * s1 * 0.09 +
              math.sin(u * math.pi * 5.2) * 0.018 +
              math.cos(u * math.pi * 9.5 + 1.1) * 0.008;
          final d = (u - 0.52) / 0.24;
          final valley = 1 - 0.55 * math.exp(-(d * d));
          _path.lineTo(u * w, lakeY - math.max(0.005, peak * valley) * h);
        }
        _path
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();

        _fillPaint
          ..blendMode = BlendMode.srcOver
          ..shader = ui.Gradient.linear(
            Offset(0, lakeY - h * 0.12),
            Offset(0, lakeY),
            const [Color(0xFF091623), Color(0xFF040A11)],
          );
        canvas.drawPath(_path, _fillPaint);

        final lakeRect = Rect.fromLTWH(0, lakeY, w, h - lakeY);
        _fillPaint.shader = ui.Gradient.linear(
          Offset(0, lakeY),
          Offset(0, h),
          const [Color(0xFF071722), Color(0xFF09222D), Color(0xFF03080E)],
          const [0.0, 0.35, 1.0],
        );
        canvas.drawRect(lakeRect, _fillPaint);

        _fillPaint
          ..blendMode = BlendMode.screen
          ..shader = ui.Gradient.radial(
            Offset(w * 0.52, lakeY + h * 0.04),
            w * 0.34,
            const [
              Color(0x3854E8C6),
              Color(0x143C91C8),
              Color(0x00000000),
            ],
            const [0.0, 0.55, 1.0],
          );
        canvas.drawRect(lakeRect, _fillPaint);
        _fillPaint.blendMode = BlendMode.srcOver;
      }),
    );
    _auroraLayerCache[key] = layers;
    if (_auroraLayerCache.length > 4) {
      _auroraLayerCache.remove(_auroraLayerCache.keys.first)?.dispose();
    }
    return layers;
  }

  void _paintSilkAurora(Canvas canvas, double w, double h, double t) {
    final layers = _auroraLayersFor(w, h);
    canvas.drawPicture(layers.back);

    // Deterministic twinkling starfield
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = null;
    final radScale = w / 960.0;
    for (var i = 0; i < _auroraStars.length; i++) {
      final s = _auroraStars[i];
      final tw = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * s.speed + s.phase));
      _fillPaint.color = s.tint.withValues(alpha: tw * 0.72);
      canvas.drawCircle(Offset(s.x * w, s.y * h), s.rad * radScale, _fillPaint);
    }

    // 3 Folded Silk Aurora Ribbons (BlendMode.screen, zero blur)
    const ribbons = [
      (
        yBase: 0.34,
        amp1: 0.075,
        amp2: 0.042,
        k1: 2.4,
        k2: 5.1,
        spd1: 0.28,
        spd2: -0.42,
        height: 0.30,
        cTop: Color(0x00744EFF),
        cMid: Color(0x47625CF6),
        cEdge: Color(0x9448E8C6),
        spine: Color(0x8582FFE0),
        phase: 0.4
      ),
      (
        yBase: 0.44,
        amp1: 0.082,
        amp2: 0.048,
        k1: 1.9,
        k2: 4.3,
        spd1: -0.24,
        spd2: 0.38,
        height: 0.34,
        cTop: Color(0x002AD2AF),
        cMid: Color(0x5C20C4B0),
        cEdge: Color(0xBD54FFC8),
        spine: Color(0xB8C3FFEA),
        phase: 2.1
      ),
      (
        yBase: 0.52,
        amp1: 0.055,
        amp2: 0.032,
        k1: 2.9,
        k2: 6.2,
        spd1: 0.35,
        spd2: -0.29,
        height: 0.24,
        cTop: Color(0x0036A5FF),
        cMid: Color(0x4038AEF5),
        cEdge: Color(0x8C76F2D4),
        spine: Color(0x94D2FFF5),
        phase: 4.3
      ),
    ];

    final segs = w < 480 ? 32 : 52;
    _ensureContourBuffers(1, segs + 1);
    final xs = _ridgeX;
    final yLow = _ridgeY;
    final yHigh = _ridgeE;

    _fillPaint.blendMode = BlendMode.screen;
    _strokePaint
      ..blendMode = BlendMode.screen
      ..strokeCap = StrokeCap.butt;

    for (var r = 0; r < ribbons.length; r++) {
      final rb = ribbons[r];
      var minY = h;
      var maxY = 0.0;
      for (var i = 0; i <= segs; i++) {
        final u = i / segs;
        final x = -w * 0.04 + u * w * 1.08;
        final wave = math.sin(u * math.pi * rb.k1 + t * rb.spd1 + rb.phase) *
                rb.amp1 +
            math.sin(u * math.pi * rb.k2 + t * rb.spd2 + rb.phase * 1.7) *
                rb.amp2 +
            math.cos(u * math.pi * 1.3 - t * 0.16 + r) * 0.035;
        final y0 = (rb.yBase + wave) * h;
        final curtainMod =
            0.62 + 0.38 * math.sin(u * math.pi * 3.4 - t * 0.31 + rb.phase);
        final y1 = y0 - rb.height * h * curtainMod;
        xs[i] = x;
        yLow[i] = y0;
        yHigh[i] = y1;
        if (y1 < minY) minY = y1;
        if (y0 > maxY) maxY = y0;
      }

      _fillPaint.shader = ui.Gradient.linear(
        Offset(0, minY),
        Offset(0, maxY + h * 0.03),
        [rb.cTop, rb.cMid, rb.cEdge, const Color(0x001EDCB4)],
        const [0.0, 0.52, 0.87, 1.0],
      );

      _path.reset();
      _path.moveTo(xs[0], yLow[0]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(xs[i], yLow[i]);
      }
      for (var i = segs; i >= 0; i--) {
        _path.lineTo(xs[i], yHigh[i]);
      }
      _path.close();
      canvas.drawPath(_path, _fillPaint);

      // Vertical aurora curtain striations
      _strokePaint.strokeWidth = math.max(1.0, w * 0.0022);
      for (var i = 2; i < segs - 1; i += 2) {
        final fold = 0.5 + 0.5 * math.sin(i * 0.55 - t * 0.9 + rb.phase);
        if (fold < 0.42) continue;
        final x = xs[i];
        final y0 = yLow[i];
        final y1 = y0 - (y0 - yHigh[i]) * (0.45 + 0.55 * fold);
        final a0 = ((fold - 0.35) * 0.28).clamp(0.0, 1.0);
        final a1 = ((fold - 0.35) * 0.15).clamp(0.0, 1.0);
        _strokePaint.shader = ui.Gradient.linear(
          Offset(x, y0),
          Offset(x, y1),
          [
            const Color(0xFFAAFFE2).withValues(alpha: a0),
            const Color(0xFF5CE8CE).withValues(alpha: a1),
            const Color(0x006478FF),
          ],
          const [0.0, 0.45, 1.0],
        );
        canvas.drawLine(
            Offset(x, y0), Offset(x + (y0 - y1) * 0.08, y1), _strokePaint);
      }

      // Luminous lower spine filament
      _strokePaint
        ..shader = null
        ..color = rb.spine
        ..strokeWidth = math.max(1.2, w * 0.002);
      _path.reset();
      _path.moveTo(xs[0], yLow[0]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(xs[i], yLow[i]);
      }
      canvas.drawPath(_path, _strokePaint);
    }

    // Static fjord silhouette + lake reflection
    canvas.drawPicture(layers.front);

    final lakeY = h * 0.84;
    _strokePaint
      ..blendMode = BlendMode.screen
      ..strokeWidth = math.max(0.8, h * 0.0022);
    for (var i = 0; i < 10; i++) {
      final f = (i + 0.5) / 10.0;
      final y = lakeY + f * (h - lakeY) * 0.85;
      final halfW = w *
          (0.24 - f * 0.14) *
          (0.85 + 0.15 * math.sin(t * 0.9 + i * 1.4));
      final cx = w * 0.52 + math.sin(t * 0.55 + i * 2.1) * w * 0.015;
      _strokePaint.shader = ui.Gradient.linear(
        Offset(cx - halfW, y),
        Offset(cx + halfW, y),
        [
          const Color(0x006EF0D2),
          const Color(0xFF82F5D7).withValues(alpha: 0.18 * (1 - f * 0.7)),
          const Color(0x006EF0D2),
        ],
        const [0.0, 0.5, 1.0],
      );
      canvas.drawLine(Offset(cx - halfW, y), Offset(cx + halfW, y), _strokePaint);
    }

    _fillPaint.blendMode = BlendMode.srcOver;
    _strokePaint.blendMode = BlendMode.srcOver;
  }

  // ===========================================================================
  // 2. 叠峰晨雾 (Alpine Mist)
  // ===========================================================================
  ui.Picture _alpineSkyFor(double w, double h) {
    final key = Object.hash(w, h);
    final cached = _alpineSkyCache[key];
    if (cached != null) return cached;
    final pic = _recordCelestial((canvas) {
      final full = Rect.fromLTWH(0, 0, w, h);
      _fillPaint
        ..blendMode = BlendMode.srcOver
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h * 0.78),
          const [
            Color(0xFFC8DCEB),
            Color(0xFFE2EBF2),
            Color(0xFFF5EEE6),
            Color(0xFFF4DEC9),
          ],
          const [0.0, 0.36, 0.72, 1.0],
        );
      canvas.drawRect(full, _fillPaint);
    });
    _alpineSkyCache[key] = pic;
    if (_alpineSkyCache.length > 4) {
      _alpineSkyCache.remove(_alpineSkyCache.keys.first)?.dispose();
    }
    return pic;
  }

  void _paintAlpineMist(Canvas canvas, double w, double h, double t) {
    final full = Rect.fromLTWH(0, 0, w, h);
    canvas.drawPicture(_alpineSkyFor(w, h));

    // Soft breathing sunrise behind valley saddle
    final sunX = w * (0.61 + math.sin(t * 0.14) * 0.012);
    final sunY = h * (0.37 + math.cos(t * 0.18) * 0.008);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.radial(
      Offset(sunX, sunY),
      w * 0.44,
      const [
        Color(0xF5FFFCF2),
        Color(0x9EFFEED2),
        Color(0x2EF8D7B9),
        Color(0x00F8D7B9),
      ],
      const [0.0, 0.18, 0.52, 1.0],
    );
    canvas.drawRect(full, _fillPaint);

    // Volumetric sunbeams
    for (var i = 0; i < 4; i++) {
      final sway = math.sin(t * (0.22 + i * 0.05) + i * 1.6) * 0.035;
      final baseAngle = 0.58 + i * 0.22 + sway;
      final spread = 0.09 + (i.isOdd ? 0.04 : 0.0);
      final len = w * 0.85;
      final x1 = sunX + math.cos(baseAngle - spread) * len;
      final y1 = sunY + math.sin(baseAngle - spread) * len;
      final x2 = sunX + math.cos(baseAngle + spread) * len;
      final y2 = sunY + math.sin(baseAngle + spread) * len;
      final pulse = 0.075 + 0.03 * math.sin(t * 0.35 + i * 2.1);

      _fillPaint.shader = ui.Gradient.linear(
        Offset(sunX, sunY),
        Offset((x1 + x2) * 0.5, (y1 + y2) * 0.5),
        [
          const Color(0xFFFFF8E8).withValues(alpha: (pulse * 1.6).clamp(0.0, 1.0)),
          const Color(0xFFFFF0D6).withValues(alpha: (pulse * 0.6).clamp(0.0, 1.0)),
          const Color(0x00FFF0D6),
        ],
        const [0.0, 0.55, 1.0],
      );
      _path
        ..reset()
        ..moveTo(sunX, sunY)
        ..lineTo(x1, y1)
        ..lineTo(x2, y2)
        ..close();
      canvas.drawPath(_path, _fillPaint);
    }

    // 5 Parallax mountain ridges + drifting valley mist.
    // Precompute all 5 ridge crests into scratch buffers so each opaque ridge
    // fills only down to the next closer ridge (eliminating ~5x lower-half overdraw).
    const ridges = [
      (
        y: 0.47,
        amp: 0.10,
        f1: 2.1,
        f2: 5.3,
        p: 0.4,
        cTop: Color(0xFFBFD0DF),
        cBot: Color(0xFFE3E8EE),
        rim: Color(0x8CFFFAF2),
        mistSpd: 0.018,
        mistA: 0.42
      ),
      (
        y: 0.56,
        amp: 0.105,
        f1: 1.8,
        f2: 4.7,
        p: 1.9,
        cTop: Color(0xFF9FB4C7),
        cBot: Color(0xFFCFDAE4),
        rim: Color(0x70FFF6E8),
        mistSpd: -0.024,
        mistA: 0.38
      ),
      (
        y: 0.66,
        amp: 0.095,
        f1: 2.4,
        f2: 6.1,
        p: 3.5,
        cTop: Color(0xFF7C94AA),
        cBot: Color(0xFFB2C3D3),
        rim: Color(0x57FFF4E2),
        mistSpd: 0.032,
        mistA: 0.34
      ),
      (
        y: 0.76,
        amp: 0.088,
        f1: 1.6,
        f2: 4.2,
        p: 5.1,
        cTop: Color(0xFF597188),
        cBot: Color(0xFF8EA3B7),
        rim: Color(0x3DFFF2E0),
        mistSpd: -0.04,
        mistA: 0.28
      ),
      (
        y: 0.87,
        amp: 0.078,
        f1: 2.0,
        f2: 5.0,
        p: 0.8,
        cTop: Color(0xFF3A4F64),
        cBot: Color(0xFF51687F),
        rim: Color(0x29EBF2FA),
        mistSpd: 0.0,
        mistA: 0.0
      ),
    ];

    final segs = w < 480 ? 36 : 52;
    final stride = segs + 1;
    _ensureContourBuffers(ridges.length, stride);
    for (var i = 0; i <= segs; i++) {
      final u = i / segs;
      _ridgeX[i] = u * w;
      final d = (u - 0.61) / 0.18;
      _ridgeE[i] = 1 - 0.45 * math.exp(-(d * d));
    }
    final swayBase = math.sin(t * 0.12) * 0.003;
    for (var idx = 0; idx < ridges.length; idx++) {
      final rg = ridges[idx];
      final parallax = swayBase * (idx + 1);
      final base = idx * stride;
      final useSaddle = idx < 2;
      for (var i = 0; i <= segs; i++) {
        final ux = (i / segs) + parallax;
        final h1 = math.sin(ux * math.pi * rg.f1 + rg.p);
        final h2 = math.sin(ux * math.pi * rg.f2 + rg.p * 1.7) * 0.36;
        final h3 = math.cos(ux * math.pi * (rg.f2 * 1.9) + rg.p * 0.6) * 0.14;
        final saddle = useSaddle ? _ridgeE[i] : 1.0;
        _ridgeY[base + i] =
            (rg.y - (h1 * 0.5 + h2 + h3 + 0.35) * rg.amp * saddle) * h;
      }
    }

    _strokePaint
      ..blendMode = BlendMode.srcOver
      ..shader = null
      ..strokeWidth = math.max(1.0, w * 0.0014);

    for (var idx = 0; idx < ridges.length; idx++) {
      final rg = ridges[idx];
      final base = idx * stride;

      _path
        ..reset()
        ..moveTo(_ridgeX[0], _ridgeY[base]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(_ridgeX[i], _ridgeY[base + i]);
      }
      if (idx + 1 < ridges.length) {
        final next = (idx + 1) * stride;
        for (var i = segs; i >= 0; i--) {
          _path.lineTo(_ridgeX[i], _ridgeY[next + i] + 1.5);
        }
      } else {
        _path
          ..lineTo(w, h)
          ..lineTo(0, h);
      }
      _path.close();

      _fillPaint.shader = ui.Gradient.linear(
        Offset(0, (rg.y - rg.amp) * h),
        Offset(0, math.min(h, (rg.y + 0.22) * h)),
        [rg.cTop, rg.cBot],
      );
      canvas.drawPath(_path, _fillPaint);

      // Sunlit ridge rim
      _path
        ..reset()
        ..moveTo(_ridgeX[0], _ridgeY[base]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(_ridgeX[i], _ridgeY[base + i]);
      }
      _strokePaint.color = rg.rim;
      canvas.drawPath(_path, _strokePaint);

      // Interleaved drifting silk valley mist
      if (rg.mistA > 0) {
        final mistBaseY = (rg.y + 0.05) * h;
        final mistH = h * 0.16;
        final drift = t * rg.mistSpd;
        _path
          ..reset()
          ..moveTo(0, mistBaseY + mistH);
        const mSegs = 36;
        for (var i = 0; i <= mSegs; i++) {
          final u = i / mSegs;
          final my = mistBaseY +
              math.sin((u + drift) * math.pi * 3.0 + idx) * h * 0.022 +
              math.cos((u - drift * 0.7) * math.pi * 5.2 + idx * 2) * h * 0.011;
          _path.lineTo(u * w, my);
        }
        _path
          ..lineTo(w, mistBaseY + mistH)
          ..close();

        _fillPaint.shader = ui.Gradient.linear(
          Offset(0, mistBaseY - h * 0.03),
          Offset(0, mistBaseY + mistH),
          [
            const Color(0x00F8F4EE),
            const Color(0xFFF8F5F0).withValues(alpha: rg.mistA),
            const Color(0x00F2F5F8),
          ],
          const [0.0, 0.42, 1.0],
        );
        canvas.drawPath(_path, _fillPaint);
      }
    }

    // Subtle sunlit floating dust motes
    _fillPaint.shader = null;
    final radScale = w / 960.0;
    for (var i = 0; i < _alpineMotes.length; i++) {
      final m = _alpineMotes[i];
      final mx = ((m.x + math.sin(t * m.drift + m.phase) * 0.03) % 1.0) * w;
      final rawY = (m.y - t * m.speed) % 0.72;
      final my = (((rawY < 0 ? rawY + 0.72 : rawY) + 0.08)) * h;
      final a = (0.25 + 0.35 * math.sin(t * 1.1 + m.phase)).clamp(0.0, 1.0);
      _fillPaint.color = const Color(0xFFFFFAEC).withValues(alpha: a);
      canvas.drawCircle(Offset(mx, my), m.rad * radScale, _fillPaint);
    }
  }

  void _ensureContourBuffers(int rows, int stride) {
    final n = rows * stride;
    if (_ridgeX.length == n && _ridgeStride == stride && _ridgeZ.length == rows) {
      return;
    }
    _ridgeX = Float64List(n);
    _ridgeY = Float64List(n);
    _ridgeE = Float64List(n);
    _ridgeZ = Float64List(rows);
    _ridgeStride = stride;
  }

  // ===========================================================================
  // 4. 流体琉璃 (Liquid Prism)
  // ===========================================================================
  void _paintLiquidPrism(Canvas canvas, double w, double h, double t) {
    final full = Rect.fromLTWH(0, 0, w, h);

    // Pearlescent porcelain-azure base
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w, h),
        const [
          Color(0xFFE8F0FA),
          Color(0xFFF2EEF7),
          Color(0xFFE3EDF8),
          Color(0xFFDCE7F5),
        ],
        const [0.0, 0.45, 0.82, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    // Soft ambient color wash orbs
    final washes = [
      (
        x: 0.22 + math.sin(t * 0.23) * 0.06,
        y: 0.28 + math.cos(t * 0.19) * 0.05,
        r: 0.54,
        c0: const Color(0x7054A8FF),
        c1: const Color(0x0054A8FF)
      ),
      (
        x: 0.78 + math.cos(t * 0.21) * 0.06,
        y: 0.30 + math.sin(t * 0.17) * 0.06,
        r: 0.50,
        c0: const Color(0x6BFFA492),
        c1: const Color(0x00FFA492)
      ),
      (
        x: 0.54 + math.sin(t * 0.16 + 2) * 0.07,
        y: 0.80 + math.cos(t * 0.22) * 0.05,
        r: 0.56,
        c0: const Color(0x5C8884FF),
        c1: const Color(0x008884FF)
      ),
    ];
    for (final ws in washes) {
      _fillPaint.shader = ui.Gradient.radial(
        Offset(ws.x * w, ws.y * h),
        ws.r * w,
        [ws.c0, ws.c1],
      );
      canvas.drawRect(full, _fillPaint);
    }

    // 5 Sculptural curved refractive glass folds
    const folds = [
      (
        y0: 0.14,
        y1: 0.56,
        y2: 0.30,
        y3: 0.74,
        th: 0.34,
        cA: Color(0xC2FFFFFF),
        cB: Color(0x6B7EBAFF),
        cC: Color(0x0A8294F5),
        rim: Color(0xEBFFFFFF),
        spd: 0.26,
        phase: 0.2
      ),
      (
        y0: 0.42,
        y1: 0.12,
        y2: 0.62,
        y3: 0.28,
        th: 0.38,
        cA: Color(0xBDFFF6F0),
        cB: Color(0x5CF8B2A6),
        cC: Color(0x08A598F0),
        rim: Color(0xE0FFFCF8),
        spd: -0.22,
        phase: 1.8
      ),
      (
        y0: 0.66,
        y1: 0.30,
        y2: 0.84,
        y3: 0.44,
        th: 0.35,
        cA: Color(0xCCF6FCFF),
        cB: Color(0x615CC6F4),
        cC: Color(0x055C9AF4),
        rim: Color(0xF2FFFFFF),
        spd: 0.29,
        phase: 3.3
      ),
      (
        y0: 0.86,
        y1: 0.54,
        y2: 0.46,
        y3: 0.88,
        th: 0.32,
        cA: Color(0xB8FFFFFF),
        cB: Color(0x57B098FC),
        cC: Color(0x0AFFC2AC),
        rim: Color(0xDBFFFFFF),
        spd: -0.25,
        phase: 4.9
      ),
      (
        y0: 0.30,
        y1: 0.72,
        y2: 0.20,
        y3: 0.60,
        th: 0.26,
        cA: Color(0xA3FFFFFF),
        cB: Color(0x4768DAE8),
        cC: Color(0x0078AAFF),
        rim: Color(0xEBFFFFFF),
        spd: 0.33,
        phase: 5.7
      ),
    ];

    _strokePaint.blendMode = BlendMode.srcOver;
    for (var i = 0; i < folds.length; i++) {
      final f = folds[i];
      final d1 = math.sin(t * f.spd + f.phase) * 0.085;
      final d2 = math.cos(t * f.spd * 0.85 + f.phase * 1.4) * 0.095;
      final d3 = math.sin(t * f.spd * 1.15 - f.phase) * 0.075;

      final x0 = -w * 0.08;
      final y0 = (f.y0 + d1) * h;
      final cx1 = w * 0.30;
      final cy1 = (f.y1 + d2) * h;
      final cx2 = w * 0.68;
      final cy2 = (f.y2 - d1) * h;
      final x3 = w * 1.08;
      final y3 = (f.y3 + d3) * h;
      final th = f.th * h;

      // Subtle depth separation shadow lip
      _path
        ..reset()
        ..moveTo(x0, y0 - h * 0.014)
        ..cubicTo(
          cx1,
          cy1 - h * 0.016,
          cx2,
          cy2 - h * 0.016,
          x3,
          y3 - h * 0.014,
        );
      _strokePaint
        ..shader = null
        ..color = const Color(0x1136528A)
        ..strokeWidth = math.max(4.0, h * 0.022);
      canvas.drawPath(_path, _strokePaint);

      // Curved translucent glass ribbon
      _path
        ..reset()
        ..moveTo(x0, y0)
        ..cubicTo(cx1, cy1, cx2, cy2, x3, y3)
        ..lineTo(x3, y3 + th)
        ..cubicTo(cx2, cy2 + th * 1.15, cx1, cy1 + th * 0.85, x0, y0 + th)
        ..close();

      final topY = math.min(y0, math.min(cy1, cy2));
      final botY = math.max(y3, math.max(cy1, cy2)) + th;
      _fillPaint.shader = ui.Gradient.linear(
        Offset(w * 0.3, topY),
        Offset(w * 0.65, botY),
        [f.cA, f.cB, f.cC],
        const [0.0, 0.32, 1.0],
      );
      canvas.drawPath(_path, _fillPaint);

      // Specular optical caustic rim
      _path
        ..reset()
        ..moveTo(x0, y0)
        ..cubicTo(cx1, cy1, cx2, cy2, x3, y3);
      final glint = (0.35 + 0.15 * math.sin(t * 0.4 + i)).clamp(0.15, 0.65);
      _strokePaint
        ..strokeWidth = math.max(1.2, w * 0.0022)
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          [
            const Color(0x33FFFFFF),
            f.rim,
            const Color(0x73FFFFFF),
            const Color(0x1AFFFFFF),
          ],
          [0.0, glint, 0.75, 1.0],
        );
      canvas.drawPath(_path, _strokePaint);
    }
  }

  // ===========================================================================
  // 5. 极夜星轨 (Celestial Trails)
  //
  // Static sky and the planet disc are recorded once per canvas size. Each
  // trail is a single butt-capped arc (a sweep gradient keeps the tail dim),
  // and the horizon highlight is a short curve along the visible limb instead
  // of a circle whose radius is 1.85× the screen width.
  // ===========================================================================
  _CelestialLayers _celestialLayersFor(double w, double h) {
    final key = Object.hash(w, h);
    final cached = _celestialLayerCache[key];
    if (cached != null) return cached;
    final layers = _CelestialLayers(
      _recordCelestial((canvas) => _paintCelestialSky(canvas, w, h)),
      _recordCelestial((canvas) => _paintCelestialPlanet(canvas, w, h)),
    );
    _celestialLayerCache[key] = layers;
    if (_celestialLayerCache.length > 4) {
      _celestialLayerCache.remove(_celestialLayerCache.keys.first)?.dispose();
    }
    return layers;
  }

  ui.Picture _recordCelestial(void Function(Canvas canvas) draw) {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder));
    return recorder.endRecording();
  }

  void _paintCelestialSky(Canvas canvas, double w, double h) {
    final full = Rect.fromLTWH(0, 0, w, h);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        const [
          Color(0xFF03060D),
          Color(0xFF070F20),
          Color(0xFF0D1A33),
          Color(0xFF050912),
        ],
        const [0.0, 0.58, 0.88, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    _fillPaint.shader = ui.Gradient.radial(
      Offset(w * 0.72, h * 0.28),
      w * 0.65,
      const [Color(0x1F3876D4), Color(0x0F203E84), Color(0x00000000)],
      const [0.0, 0.5, 1.0],
    );
    canvas.drawRect(full, _fillPaint);
  }

  void _paintCelestialPlanet(Canvas canvas, double w, double h) {
    final full = Rect.fromLTWH(0, 0, w, h);
    final planetR = w * 1.85;
    final planetRect = Rect.fromCircle(
      center: Offset(w * 0.5, h * 0.88 + planetR),
      radius: planetR,
    );

    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.radial(
        Offset(w * 0.5, h * 0.96),
        w * 0.56,
        const [
          Color(0x5274C6FF),
          Color(0x293D8AE0),
          Color(0x0D1E4B94),
          Color(0x00000000),
        ],
        const [0.0, 0.28, 0.62, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    _path
      ..reset()
      ..addArc(planetRect, math.pi * 1.25, math.pi * 0.5)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    _fillPaint.shader = ui.Gradient.linear(
      Offset(0, h * 0.86),
      Offset(0, h),
      const [Color(0xFF07101F), Color(0xFF020408)],
    );
    canvas.drawPath(_path, _fillPaint);
  }

  void _paintCelestialTrails(Canvas canvas, double w, double h, double t) {
    final layers = _celestialLayersFor(w, h);
    canvas.drawPicture(layers.back);

    final poleX = w * 0.72;
    final poleY = h * 0.28;
    final pole = Offset(poleX, poleY);
    // Distance from the pole to the far corner. A ring past this misses the
    // canvas entirely.
    final scaleR = math.sqrt(w * w + h * h) * 0.72;
    final lwScale = w / 960.0;
    _strokePaint
      ..blendMode = BlendMode.srcOver
      ..strokeCap = StrokeCap.butt;
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = null;

    for (var i = 0; i < _celestialTrails.length; i++) {
      final tr = _celestialTrails[i];
      final rad = tr.radius * scaleR;
      if (rad > scaleR + 4) continue;
      final headAngle = _wrapAngle(tr.angle + t * tr.speed);
      final tailAngle = headAngle - tr.arc;
      final arcRect = Rect.fromCircle(center: pole, radius: rad);
      final headA = (tr.alpha * 0.75).clamp(0.0, 1.0);
      _strokePaint
        ..strokeWidth = math.max(0.8, tr.width * lwScale)
        ..shader = ui.Gradient.sweep(
          pole,
          [
            Color.fromRGBO(tr.r, tr.g, tr.b, tr.alpha * 0.03),
            Color.fromRGBO(tr.r, tr.g, tr.b, tr.alpha * 0.14),
            Color.fromRGBO(tr.r, tr.g, tr.b, headA),
          ],
          const [0.0, 0.62, 1.0],
          TileMode.clamp,
          tailAngle,
          headAngle,
        );
      canvas.drawArc(arcRect, tailAngle, tr.arc, false, _strokePaint);

      if (tr.head) {
        final hx = poleX + math.cos(headAngle) * rad;
        final hy = poleY + math.sin(headAngle) * rad;
        if (hx >= -5 && hx <= w + 5 && hy >= -5 && hy <= h + 5) {
          _fillPaint.color = Color.fromRGBO(
            tr.r,
            tr.g,
            tr.b,
            math.min(1.0, tr.alpha + 0.25),
          );
          canvas.drawCircle(
            Offset(hx, hy),
            math.max(0.9, tr.width * 0.85 * lwScale),
            _fillPaint,
          );
        }
      }
    }

    // Randomized shooting star (random delay, origin, trajectory, and duration)
    final p = _meteor.progressAt(t);
    if (p != null) {
      final ease = 1.0 - (1.0 - p) * (1.0 - p);
      final sx = w * (_meteor.startX + _meteor.dx * ease);
      final sy = h * (_meteor.startY + _meteor.dy * ease);
      final tail = _meteor.tailFactor * (1.0 - p * 0.4);
      final ex = sx - w * _meteor.dx * tail;
      final ey = sy - h * _meteor.dy * tail;
      final ma = (math.sin(p * math.pi) * _meteor.alphaScale).clamp(0.0, 1.0);
      _strokePaint
        ..strokeWidth = math.max(1.2, 1.8 * _meteor.widthScale * lwScale)
        ..shader = ui.Gradient.linear(
          Offset(sx, sy),
          Offset(ex, ey),
          [
            const Color(0xFFE1F5FF).withValues(alpha: ma * 0.92),
            const Color(0xFF82C8FF).withValues(alpha: ma * 0.42),
            const Color(0x0082C8FF),
          ],
          const [0.0, 0.35, 1.0],
        );
      canvas.drawLine(Offset(sx, sy), Offset(ex, ey), _strokePaint);
    }

    // Atmosphere and planet disc sit above the trails, same as before.
    canvas.drawPicture(layers.front);

    // Visible limb of the old w*1.85 circle: y = 0.88h + (x - w/2)^2 / (2R).
    final planetR = w * 1.85;
    final yTop = h * 0.88;
    final sag = (w * 0.5) * (w * 0.5) / (2 * planetR);
    _path
      ..reset()
      ..moveTo(0, yTop + sag)
      ..quadraticBezierTo(w * 0.5, yTop - sag, w, yTop + sag);
    final rimCenter = (0.5 + math.sin(t * 0.25) * 0.04).clamp(0.35, 0.65);
    _strokePaint
      ..strokeWidth = math.max(1.4, 2.2 * lwScale)
      ..shader = ui.Gradient.linear(
        Offset(w * 0.12, 0),
        Offset(w * 0.88, 0),
        const [
          Color(0x004892F0),
          Color(0x8C68C4FF),
          Color(0xF2E8F8FF),
          Color(0x8C68C4FF),
          Color(0x004892F0),
        ],
        [0.0, 0.28, rimCenter, 0.72, 1.0],
      );
    canvas.drawPath(_path, _strokePaint);
  }

  static double _wrapAngle(double radians) {
    const tau = math.pi * 2;
    final wrapped = radians % tau;
    return wrapped < 0 ? wrapped + tau : wrapped;
  }

  // ===========================================================================
  // 6. 丝绒鎏金 (Velvet Dunes)
  // ===========================================================================
  void _paintVelvetDunes(Canvas canvas, double w, double h, double t) {
    final full = Rect.fromLTWH(0, 0, w, h);

    // Deep espresso-obsidian base
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        const [Color(0xFF09080B), Color(0xFF131012), Color(0xFF080709)],
        const [0.0, 0.5, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    // Warm champagne ambient ceiling glow
    _fillPaint.shader = ui.Gradient.radial(
      Offset(w * (0.52 + math.sin(t * 0.2) * 0.08), h * 0.24),
      w * 0.58,
      const [Color(0x24E2AC72), Color(0x0D8A5A38), Color(0x00000000)],
      const [0.0, 0.55, 1.0],
    );
    canvas.drawRect(full, _fillPaint);

    // 7 dune waves. Each body used to fill from its crest to the bottom of
    // the screen, so the lower half was painted seven times. A dune now fills
    // only down to the next crest; the front dune still closes the foreground.
    // The gradient stays anchored to the crest, so the visible sheen matches.
    const layers = 7;
    final segs = w < 480 ? 36 : 56;
    final stride = segs + 1;
    _ensureContourBuffers(layers, stride);
    final lwScale = w / 960.0;
    for (var i = 0; i <= segs; i++) {
      _ridgeX[i] = (i / segs) * w;
    }
    for (var l = 0; l < layers; l++) {
      final f = l / (layers - 1);
      final baseY = h * (0.26 + f * 0.62);
      final amp = h * (0.068 - f * 0.012);
      final phase = l * 1.35;
      final spd = 0.24 + f * 0.14;
      final base = l * stride;
      var minY = h;
      for (var i = 0; i <= segs; i++) {
        final u = i / segs;
        final wave =
            math.sin(u * math.pi * (1.85 + f * 0.55) + t * spd + phase) * 0.62 +
                math.cos(u * math.pi * 3.4 - t * (spd * 0.72) + phase * 1.6) *
                    0.28 +
                math.sin(u * math.pi * 0.9 + t * 0.16) * 0.22;
        final y = baseY + wave * amp;
        _ridgeY[base + i] = y;
        if (y < minY) minY = y;
      }
      _ridgeZ[l] = minY;
    }

    _strokePaint
      ..blendMode = BlendMode.srcOver
      ..strokeCap = StrokeCap.butt;

    for (var l = 0; l < layers; l++) {
      final f = l / (layers - 1);
      final base = l * stride;
      final minY = _ridgeZ[l];

      _path
        ..reset()
        ..moveTo(_ridgeX[0], _ridgeY[base]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(_ridgeX[i], _ridgeY[base + i]);
      }
      if (l + 1 < layers) {
        final next = (l + 1) * stride;
        for (var i = segs; i >= 0; i--) {
          _path.lineTo(_ridgeX[i], _ridgeY[next + i]);
        }
      } else {
        _path
          ..lineTo(w, h)
          ..lineTo(0, h);
      }
      _path.close();

      final sheen = 0.10 + f * 0.12;
      _fillPaint.shader = ui.Gradient.linear(
        Offset(0, minY),
        Offset(0, minY + h * 0.26),
        [
          const Color(0xFFB28458).withValues(alpha: sheen),
          const Color(0xFF2A201C).withValues(alpha: 0.88 + f * 0.1),
          const Color(0xFF120F11),
          const Color(0xFF080709),
        ],
        const [0.0, 0.24, 0.65, 1.0],
      );
      canvas.drawPath(_path, _fillPaint);

      // Subtle woven-silk parallel echo hairlines
      _strokePaint
        ..shader = null
        ..strokeWidth = math.max(0.6, 0.85 * lwScale);
      for (var e = 1; e <= 2; e++) {
        final off = e * h * 0.016;
        _path
          ..reset()
          ..moveTo(_ridgeX[0], _ridgeY[base] + off);
        for (var i = 1; i <= segs; i++) {
          _path.lineTo(_ridgeX[i], _ridgeY[base + i] + off);
        }
        _strokePaint.color = const Color(0xFFE4B884).withValues(
            alpha: ((0.07 - e * 0.022) * (0.6 + f * 0.6)).clamp(0.0, 1.0));
        canvas.drawPath(_path, _strokePaint);
      }

      // Gliding anisotropic champagne specular highlight along ridge
      final glintCenter =
          (0.5 + 0.34 * math.sin(t * (0.28 + l * 0.04) + l * 1.9))
              .clamp(0.12, 0.88);
      final gL = math.max(0.02, glintCenter - 0.28);
      final gR = math.min(0.98, glintCenter + 0.28);
      _strokePaint
        ..strokeWidth = math.max(1.0, (1.1 + f * 0.9) * lwScale)
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          [
            const Color(0x14B4875C),
            const Color(0xFFCC9A66).withValues(alpha: 0.18 + f * 0.16),
            const Color(0xFFFFE4BA).withValues(alpha: 0.55 + f * 0.38),
            const Color(0xFFCC9A66).withValues(alpha: 0.18 + f * 0.16),
            const Color(0x14B4875C),
          ],
          [0.0, gL, glintCenter, gR, 1.0],
        );

      _path
        ..reset()
        ..moveTo(_ridgeX[0], _ridgeY[base]);
      for (var i = 1; i <= segs; i++) {
        _path.lineTo(_ridgeX[i], _ridgeY[base + i]);
      }
      canvas.drawPath(_path, _strokePaint);
    }
  }

  // ===========================================================================
  // 7. 领克星澜 (Solaris Halo)
  // ===========================================================================
  ui.Picture _solarisBackdropFor(double w, double h) {
    final key = Object.hash(w, h);
    final cached = _solarisBackdropCache[key];
    if (cached != null) return cached;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final full = Rect.fromLTWH(0, 0, w, h);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        const [Color(0xFF04070E), Color(0xFF0A1322), Color(0xFF04060A)],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRect(full, _fillPaint);
    _fillPaint.shader = null;
    final rScale = w / 960.0;
    for (var i = 0; i < 44; i++) {
      final st = _auroraStars[i];
      _fillPaint.color = const Color(0xFFD7EBFF).withValues(alpha: 0.24);
      canvas.drawCircle(
          Offset(st.x * w, st.y * h * 0.9), st.rad * rScale, _fillPaint);
    }
    final pic = recorder.endRecording();
    _solarisBackdropCache[key] = pic;
    if (_solarisBackdropCache.length > 4) {
      _solarisBackdropCache.remove(_solarisBackdropCache.keys.first)?.dispose();
    }
    return pic;
  }

  void _paintSolarisHalo(Canvas canvas, double w, double h, double t) {
    canvas.drawPicture(_solarisBackdropFor(w, h));
    final full = Rect.fromLTWH(0, 0, w, h);

    final sweep1 = 0.5 + 0.34 * math.sin(t * 0.65);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.radial(
        Offset(w * sweep1, h * 0.44),
        w * 0.46,
        const [Color(0x5C2AD4FF), Color(0x241876CE), Color(0x00000000)],
        const [0.0, 0.42, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    final sweep2 = 0.5 - 0.32 * math.sin(t * 0.58 + 0.7);
    _fillPaint.shader = ui.Gradient.radial(
      Offset(w * sweep2, h * 0.48),
      w * 0.44,
      const [Color(0x57FF863A), Color(0x1FB83E18), Color(0x00000000)],
      const [0.0, 0.45, 1.0],
    );
    canvas.drawRect(full, _fillPaint);

    final arcX = w * 0.5;
    final arcY = h * 1.66;
    final arcR = h * 1.18;

    // Expanding corona pulse arcs outward from planetary horizon
    _strokePaint
      ..blendMode = BlendMode.srcOver
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < 2; k++) {
      final p = (t * 0.24 + k * 0.5) % 1.0;
      final rPulse = arcR + p * h * 0.28;
      final alpha = ((1.0 - p) * (1.0 - p) * 0.38).clamp(0.0, 1.0);
      _strokePaint
        ..strokeWidth = math.max(2.0, h * 0.012 * (1.0 - p * 0.4))
        ..shader = ui.Gradient.linear(
          Offset(w * 0.12, 0),
          Offset(w * 0.88, 0),
          [
            const Color(0x0040D6FF),
            const Color(0xFF40D6FF).withValues(alpha: alpha),
            const Color(0xFFFF9248).withValues(alpha: alpha),
            const Color(0x00FF9248),
          ],
          const [0.05, 0.32, 0.68, 0.95],
        );
      canvas.drawArc(
          Rect.fromCircle(center: Offset(arcX, arcY), radius: rPulse),
          math.pi * 1.16,
          math.pi * 0.68,
          false,
          _strokePaint);
    }

    // Travelling bright hotspot along the main horizon arc (nested bloom + crisp core)
    final hot = (0.5 + 0.36 * math.sin(t * 0.85)).clamp(0.08, 0.92);
    final hL = math.max(0.04, hot - 0.22);
    final hR = math.min(0.96, hot + 0.22);
    final rimRect = Rect.fromCircle(center: Offset(arcX, arcY), radius: arcR);
    final rimShader = ui.Gradient.linear(
      Offset.zero,
      Offset(w, 0),
      const [
        Color(0x0038D2FF),
        Color(0x5940D4FF),
        Color(0xEBFFF0E0),
        Color(0x61FF8C42),
        Color(0x00FF8C42),
      ],
      [0.02, hL, hot, hR, 0.98],
    );
    _strokePaint
      ..shader = rimShader
      ..strokeWidth = math.max(5.0, h * 0.032);
    canvas.drawArc(rimRect, math.pi * 1.18, math.pi * 0.64, false, _strokePaint);

    _strokePaint.strokeWidth = math.max(1.5, h * 0.004);
    canvas.drawArc(rimRect, math.pi * 1.18, math.pi * 0.64, false, _strokePaint);

    // Planet dark silhouette
    _fillPaint.shader = ui.Gradient.linear(
      Offset(0, h * 0.46),
      Offset(0, h),
      const [Color(0xFF0B1422), Color(0xFF050912), Color(0xFF030508)],
      const [0.0, 0.22, 1.0],
    );
    canvas.drawCircle(Offset(arcX, arcY), arcR - 1, _fillPaint);
  }

  // ===========================================================================
  // 8. 极境流缎 (Silk Horizon)
  // ===========================================================================
  void _paintSilkHorizon(Canvas canvas, double w, double h, double t) {
    final full = Rect.fromLTWH(0, 0, w, h);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        const [Color(0xFF050811), Color(0xFF0B1426), Color(0xFF04060D)],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRect(full, _fillPaint);

    const specs = [
      (
        yBase: 0.40,
        amp: 0.11,
        speed: 0.72,
        phase: 0.2,
        top: Color(0x522AD2E8),
        bot: Color(0x0A0C2A52),
        glint: Color(0xD982F0FF),
        gSpeed: 0.95
      ),
      (
        yBase: 0.56,
        amp: 0.12,
        speed: 0.62,
        phase: 2.1,
        top: Color(0x57588AFF),
        bot: Color(0x14121C48),
        glint: Color(0xE0B4D2FF),
        gSpeed: -0.82
      ),
      (
        yBase: 0.72,
        amp: 0.09,
        speed: 0.85,
        phase: 4.0,
        top: Color(0x4DFF9256),
        bot: Color(0x1F160E22),
        glint: Color(0xE6FFCE9C),
        gSpeed: 1.05
      ),
    ];

    _strokePaint
      ..blendMode = BlendMode.srcOver
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.4, h * 0.004);

    for (final l in specs) {
      final yL = h * (l.yBase + l.amp * 0.6 * math.sin(t * l.speed + l.phase));
      final yM =
          h * (l.yBase - l.amp * 0.8 * math.cos(t * l.speed * 0.9 + l.phase));
      final yR =
          h * (l.yBase + l.amp * 0.6 * math.sin(t * l.speed + l.phase + 2.4));
      final cp1y =
          h * (l.yBase - l.amp * 1.1 * math.sin(t * l.speed + l.phase + 0.8));
      final cp2y =
          h * (l.yBase + l.amp * 1.1 * math.cos(t * l.speed + l.phase + 1.6));
      final topY = math.min(yL, math.min(yM, yR)) - h * 0.04;

      _path
        ..reset()
        ..moveTo(0, h + 10)
        ..lineTo(0, yL)
        ..cubicTo(w * 0.25, cp1y, w * 0.35, yM, w * 0.5, yM)
        ..cubicTo(w * 0.68, yM, w * 0.78, cp2y, w, yR)
        ..lineTo(w, h + 10)
        ..close();

      _fillPaint.shader = ui.Gradient.linear(
        Offset(0, topY),
        Offset(0, h),
        [l.top, l.bot, const Color(0xFF04060C)],
        const [0.0, 0.45, 1.0],
      );
      canvas.drawPath(_path, _fillPaint);

      final gCenter = (0.5 + 0.38 * math.sin(t * l.gSpeed + l.phase)).clamp(0.06, 0.94);
      final gL = math.max(0.02, gCenter - 0.22);
      final gR = math.min(0.98, gCenter + 0.22);
      _strokePaint.shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w, 0),
        [
          const Color(0x00FFFFFF),
          const Color(0x14FFFFFF),
          l.glint,
          const Color(0x14FFFFFF),
          const Color(0x00FFFFFF),
        ],
        [0.0, gL, gCenter, gR, 1.0],
      );
      _path
        ..reset()
        ..moveTo(0, yL)
        ..cubicTo(w * 0.25, cp1y, w * 0.35, yM, w * 0.5, yM)
        ..cubicTo(w * 0.68, yM, w * 0.78, cp2y, w, yR);
      canvas.drawPath(_path, _strokePaint);
    }
  }

  // ===========================================================================
  // 9. 晨汐折光 (Prism Tide)
  // ===========================================================================
  ui.Picture _prismTideBackdropFor(double w, double h) {
    final key = Object.hash(w, h);
    final cached = _prismTideBackdropCache[key];
    if (cached != null) return cached;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    _fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w, h),
        const [Color(0xFFD4E4F4), Color(0xFFE7F0FA), Color(0xFFCFE0F2)],
        const [0.0, 0.5, 1.0],
      );
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), _fillPaint);
    final pic = recorder.endRecording();
    _prismTideBackdropCache[key] = pic;
    if (_prismTideBackdropCache.length > 4) {
      _prismTideBackdropCache
          .remove(_prismTideBackdropCache.keys.first)
          ?.dispose();
    }
    return pic;
  }

  void _paintPrismTide(Canvas canvas, double w, double h, double t) {
    canvas.drawPicture(_prismTideBackdropFor(w, h));
    _fillPaint.blendMode = BlendMode.srcOver;

    final beams = [
      (
        cx: 0.5 + 0.30 * math.sin(t * 0.52),
        bw: 0.28,
        ang: -0.36,
        color: const Color(0xB8FFFFFF)
      ),
      (
        cx: 0.5 + 0.32 * math.cos(t * 0.44 + 0.6),
        bw: 0.32,
        ang: -0.31,
        color: const Color(0x5760C2FF)
      ),
      (
        cx: 0.5 - 0.26 * math.sin(t * 0.60 + 1.5),
        bw: 0.22,
        ang: -0.39,
        color: const Color(0x4D80E4D4)
      ),
    ];
    final bh = h * 2.0;
    for (final b in beams) {
      final bw = w * b.bw;
      canvas.save();
      canvas.translate(w * b.cx, h * 0.5);
      canvas.rotate(b.ang);
      _fillPaint.shader = ui.Gradient.linear(
        Offset(-bw * 0.5, 0),
        Offset(bw * 0.5, 0),
        [
          const Color(0x00FFFFFF),
          b.color,
          b.color,
          const Color(0x00FFFFFF),
        ],
        const [0.0, 0.44, 0.56, 1.0],
      );
      canvas.drawRect(Rect.fromLTWH(-bw * 0.5, -bh * 0.5, bw, bh), _fillPaint);
      canvas.restore();
    }

    for (final bk in _prismBokehs) {
      final life = (t * bk.speed + bk.phase) % 1.0;
      final y = h * (1.1 - life * 1.25);
      final x = w * (bk.x + bk.sway * math.sin(t * 0.7 + bk.phase * 6.28));
      final r = h * bk.radius;
      final fade = math.sin(life * math.pi).clamp(0.0, 1.0);
      final base = bk.white ? const Color(0xFFFFFFFF) : const Color(0xFF6ECEFF);
      final center = Offset(x, y);
      _fillPaint.shader = ui.Gradient.radial(
        center,
        r,
        [
          base.withValues(alpha: 0.55 * fade),
          base.withValues(alpha: 0.22 * fade),
          base.withValues(alpha: 0.0),
        ],
        const [0.0, 0.55, 1.0],
      );
      canvas.drawCircle(center, r, _fillPaint);
    }
  }
}

/// Static preview of a dynamic preset for grids (wallpaper library, settings).
///
/// A live [DynamicWallpaper] tile records the full vector scene and keeps a
/// complex raster-cached layer per tile; eight of them in the library cost the
/// 820A several heavy frames on open. This paints each preset once, at
/// [DynamicWallpaper.staticHeroTime], into a small raster kept for the process
/// lifetime (8 × 384×216 ≈ 2.6 MB), so reopening the library is instant.
class DynamicWallpaperThumbnail extends StatefulWidget {
  static const int renderWidth = 384;
  static const int renderHeight = 216;

  static final Map<String, ui.Image> _cache = <String, ui.Image>{};
  static final Map<String, Future<ui.Image?>> _pending =
      <String, Future<ui.Image?>>{};

  final String presetId;
  const DynamicWallpaperThumbnail({super.key, required this.presetId});

  /// Already rasterized preview, if any.
  static ui.Image? cached(String presetId) => _cache[presetId];

  /// Rasterizes the preview once; concurrent callers share the same future.
  static Future<ui.Image?> render(String presetId) {
    final hit = _cache[presetId];
    if (hit != null) return Future<ui.Image?>.value(hit);
    return _pending[presetId] ??= _rasterize(presetId);
  }

  static Future<ui.Image?> _rasterize(String presetId) async {
    final time = ValueNotifier<double>(DynamicWallpaper.staticHeroTime);
    ui.Picture? picture;
    try {
      final recorder = ui.PictureRecorder();
      DynamicWallpaperPainter(presetId: presetId, time: time).paint(
          Canvas(recorder),
          Size(renderWidth.toDouble(), renderHeight.toDouble()));
      picture = recorder.endRecording();
      final image = await picture.toImage(renderWidth, renderHeight);
      _cache[presetId] = image;
      return image;
    } catch (_) {
      return null;
    } finally {
      picture?.dispose();
      time.dispose();
      _pending.remove(presetId);
    }
  }

  @override
  State<DynamicWallpaperThumbnail> createState() =>
      _DynamicWallpaperThumbnailState();
}

class _DynamicWallpaperThumbnailState
    extends State<DynamicWallpaperThumbnail> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DynamicWallpaperThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presetId != widget.presetId) _load();
  }

  void _load() {
    final id = widget.presetId;
    _image = DynamicWallpaperThumbnail.cached(id);
    if (_image != null) return;
    DynamicWallpaperThumbnail.render(id).then((image) {
      if (!mounted || widget.presetId != id || image == null) return;
      setState(() => _image = image);
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const SizedBox.expand();
    return RawImage(
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.low,
    );
  }
}
