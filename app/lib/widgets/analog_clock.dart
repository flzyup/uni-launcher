import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/screen_saver.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';

/// Minimal line-art & neon-glass 3D clock with eight switchable styles:
/// Wireframe family:
/// - `gyro`: three nested precessing 3D gimbal rings
/// - `wave`: harmonic wireframe sphere whose primary crest tracks the second hand (2A)
/// - `prism`: counter-rotating 12-gon / 6-gon depth cage with multi-Z hands
/// - `tunnel`: 7 stacked Z-depth rings with a 1 Hz back-to-front pulse and aligned spine (4A)
/// Neon-glass 3D family (with slow organic random 3D drift + floating numeral halo):
/// - `neonOrbit`: extruded chrome bezel + smoked glass dial + dual-tone neon bars
/// - `neonHolo`: open-rim hollow dial letting wallpaper breathe cleanly through
/// - `neonDual`: counter-tilting chromatic dual halo orbits around the glass dial
/// - `neonPulse`: 1 Hz expanding holographic shockwave lighting outer numerals & dust
///
/// Pure vector strokes + layered additive glow + elementary 3D projection,
/// with zero blurs, textures, or BackdropFilters. Hands and 3D drift are
/// vsync-driven through [CustomPaint.repaint], isolated in a [RepaintBoundary]
/// so the rest of the screensaver overlay never rebuilds.
class AnalogClock3D extends StatefulWidget {
  final double size;
  final String style;
  final String palette;
  final Color? accent;

  const AnalogClock3D({
    super.key,
    required this.size,
    this.style = ScreenSaverConfig.clockGyro,
    this.palette = ScreenSaverConfig.clockPaletteTheme,
    this.accent,
  });

  @override
  State<AnalogClock3D> createState() => _AnalogClock3DState();
}

class _Pose3 {
  final double rx;
  final double ry;
  final double rz;
  const _Pose3(this.rx, this.ry, this.rz);
}

class _AnalogClock3DState extends State<AnalogClock3D>
    with SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final AnimationController _clock = AnimationController(
    vsync: this,
    // Dummy linear clock; paint() reads wall time so a wrap never jumps hands.
    duration: const Duration(seconds: 600),
  );
  Timer? _reducedTimer;
  DateTime _now = DateTime.now();
  final DateTime _phaseAnchor = DateTime.now();
  bool _smooth = true;
  bool _motionArmed = false;

  // Random phase seeds for continuous, pause-free organic 3D drifting.
  late final double _p1 = _rng.nextDouble() * math.pi * 2;
  late final double _p2 = _rng.nextDouble() * math.pi * 2;
  late final double _p3 = _rng.nextDouble() * math.pi * 2;
  late final double _p4 = _rng.nextDouble() * math.pi * 2;
  late final double _p5 = _rng.nextDouble() * math.pi * 2;
  late final double _p6 = _rng.nextDouble() * math.pi * 2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    // Zero blurs here, so keep vsync-smooth hands even when AdaptiveQuality
    // turns on lowPower (which only disables real-time blur).
    final smooth = ticking && !disableAnim;
    if (_motionArmed && smooth == _smooth) return;
    _smooth = smooth;
    _motionArmed = true;
    _armMotion(ticking: ticking);
  }

  void _armMotion({required bool ticking}) {
    _reducedTimer?.cancel();
    _reducedTimer = null;
    if (!ticking) {
      _clock.stop();
      return;
    }
    if (_smooth) {
      if (!_clock.isAnimating) _clock.repeat();
      return;
    }
    _clock.stop();
    _now = DateTime.now();
    _reducedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _reducedTimer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final accent = widget.accent ?? s.accent;
    // Wallpaper clock sits over a dimmed photo; keep primary ink crisp white.
    final ink = const Color(0xFFF3F6FA);
    return RepaintBoundary(
      child: CustomPaint(
        key: const ValueKey('screensaver-analog-clock'),
        size: Size.square(widget.size),
        painter: _WireframeClockPainter(
          style: widget.style,
          palette: widget.palette,
          now: _now,
          phaseAnchor: _phaseAnchor,
          animation: _clock,
          p1: _p1,
          p2: _p2,
          p3: _p3,
          p4: _p4,
          p5: _p5,
          p6: _p6,
          ink: ink,
          accent: accent,
          smooth: _smooth,
        ),
      ),
    );
  }
}

class _Pt3 {
  final double x;
  final double y;
  final double z;
  const _Pt3(this.x, this.y, this.z);
}

class _NeonParticle {
  final double ang;
  final double rad;
  final double z;
  final double size;
  final bool isNum;
  final String ch;
  final double speed;
  final bool useC2;
  final double alpha;

  const _NeonParticle({
    required this.ang,
    required this.rad,
    required this.z,
    required this.size,
    required this.isNum,
    required this.ch,
    required this.speed,
    required this.useC2,
    required this.alpha,
  });
}

final List<_NeonParticle> _neonParticles = List.generate(84, (i) {
  final s1 = math.sin(i * 127.1 + 31.7) * 43758.5453;
  final r1 = s1 - s1.floorToDouble();
  final s2 = math.sin(i * 269.5 + 18.3) * 43758.5453;
  final r2 = s2 - s2.floorToDouble();
  final isNum = i % 3 == 0;
  return _NeonParticle(
    ang: (i / 84) * math.pi * 2 + (r1 - 0.5) * 0.08,
    rad: 1.13 + r2 * 0.25,
    z: (r1 - 0.5) * 0.16,
    size: isNum ? (0.82 + r2 * 0.44) : (0.60 + r2 * 0.85),
    isNum: isNum,
    ch: '${(r1 * 10).floor()}',
    speed: (i.isEven ? 1.0 : -0.6) * (0.045 + r2 * 0.04),
    useC2: r1 > 0.52,
    alpha: 0.42 + r2 * 0.55,
  );
});

final Map<String, TextPainter> _glyphCache = {};

TextPainter _cachedGlyph(String ch, Color color, double fontSize, double alpha) {
  final szKey = fontSize.round();
  // Quantize alpha into 4 buckets so floating numerals never trigger saveLayer.
  final aBucket = alpha >= 0.88
      ? 100
      : alpha >= 0.66
          ? 78
          : alpha >= 0.45
              ? 55
              : 35;
  final key = '$ch|${color.toARGB32()}|$szKey|$aBucket';
  return _glyphCache.putIfAbsent(key, () {
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          color: color.withValues(alpha: aBucket / 100.0),
          fontSize: szKey.toDouble(),
          fontWeight: FontWeight.w600,
          fontFamily: 'monospace',
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp;
  });
}

class _WireframeClockPainter extends CustomPainter {
  final String style;
  final String palette;
  final DateTime now;
  final DateTime phaseAnchor;
  final Animation<double> animation;
  final double p1;
  final double p2;
  final double p3;
  final double p4;
  final double p5;
  final double p6;
  final Color ink;
  final Color accent;
  final bool smooth;

  _WireframeClockPainter({
    required this.style,
    required this.palette,
    required this.now,
    required this.phaseAnchor,
    required this.animation,
    required this.p1,
    required this.p2,
    required this.p3,
    required this.p4,
    required this.p5,
    required this.p6,
    required this.ink,
    required this.accent,
    required this.smooth,
  }) : super(repaint: smooth ? animation : null);

  _Pose3 _poseAt(double t) {
    if (!smooth) return const _Pose3(0.44, -0.28, -0.14);
    // Incommensurate frequencies keep the 3D attitude continuously gliding
    // with zero start/stop pauses while staying legible from a car seat.
    final rx = math.sin(t * 0.21 + p1) * 0.30 + math.cos(t * 0.089 + p2) * 0.16;
    final ry = math.cos(t * 0.17 + p3) * 0.32 + math.sin(t * 0.073 + p4) * 0.18;
    final rz = math.sin(t * 0.13 + p5) * 0.22 + math.cos(t * 0.061 + p6) * 0.10;
    return _Pose3(rx, ry, rz);
  }

  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _fill = Paint()..style = PaintingStyle.fill;

  double _angDiff(double a, double b) {
    var d = (a - b) % (math.pi * 2);
    if (d > math.pi) d -= math.pi * 2;
    if (d < -math.pi) d += math.pi * 2;
    return d;
  }

  _Pt3 _proj(
    double x,
    double y,
    double z, {
    required double rx,
    required double ry,
    required double rz,
    required double focal,
    required Offset center,
    required double radius,
  }) {
    var cx = math.cos(rx), sx = math.sin(rx);
    final y1 = y * cx - z * sx;
    final z1 = y * sx + z * cx;
    final cy = math.cos(ry), sy = math.sin(ry);
    final x2 = x * cy + z1 * sy;
    final z2 = -x * sy + z1 * cy;
    final cz = math.cos(rz), sz = math.sin(rz);
    final x3 = x2 * cz - y1 * sz;
    final y3 = x2 * sz + y1 * cz;
    final p = focal / (focal + z2);
    return _Pt3(center.dx + x3 * radius * p, center.dy + y3 * radius * p, z2);
  }

  void _drawRing(
    Canvas canvas,
    List<_Pt3> pts, {
    required double width,
    required double backAlpha,
    required double frontAlpha,
    bool useAccent = false,
    List<double>? hotMask,
  }) {
    final n = pts.length - 1;
    for (var i = 0; i < n; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final depth = (((a.z + b.z) * 0.5 + 1.2) / 2.4).clamp(0.0, 1.0);
      final baseA = backAlpha + (frontAlpha - backAlpha) * (1.0 - depth);
      final hot = hotMask != null ? hotMask[i] : 0.0;
      final baseColor = useAccent ? accent : ink;
      final color = hotMask != null
          ? Color.lerp(baseColor, accent, hot) ?? baseColor
          : baseColor;
      _stroke
        ..strokeWidth = width * (0.68 + 0.50 * (1.0 - depth) + hot * 0.85)
        ..color = color.withValues(alpha: (baseA + hot * 0.52).clamp(0.0, 1.0));
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), _stroke);
    }
  }

  void _drawHand(
    Canvas canvas,
    _Pt3 p0,
    _Pt3 p1, {
    required Color color,
    required double width,
    bool tipDot = false,
  }) {
    _stroke
      ..strokeWidth = width
      ..color = color;
    canvas.drawLine(Offset(p0.x, p0.y), Offset(p1.x, p1.y), _stroke);
    if (tipDot) {
      _fill.color = color;
      canvas.drawCircle(Offset(p1.x, p1.y), width * 2.0, _fill);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.shortestSide;
    final clock = smooth ? DateTime.now() : now;
    final sec = smooth
        ? clock.second +
            clock.millisecond / 1000.0 +
            clock.microsecond / 1000000.0
        : clock.second.toDouble();
    final frac = sec - sec.floorToDouble();
    final min = clock.minute + sec / 60.0;
    final hr = (clock.hour % 12) + min / 60.0;
    final aSec = sec * math.pi / 30.0 - math.pi / 2.0;
    final aMin = min * math.pi / 30.0 - math.pi / 2.0;
    final aHr = hr * math.pi / 6.0 - math.pi / 2.0;
    final t = smooth
        ? clock.difference(phaseAnchor).inMicroseconds / 1e6
        : clock.second.toDouble();

    switch (style) {
      case ScreenSaverConfig.clockWave:
        _paintWave(canvas, center, unit, t, frac, aHr, aMin, aSec);
      case ScreenSaverConfig.clockPrism:
        _paintPrism(canvas, center, unit, t, hr, aHr, aMin, aSec);
      case ScreenSaverConfig.clockTunnel:
        _paintTunnel(canvas, center, unit, t, frac, aHr, aMin, aSec);
      case ScreenSaverConfig.clockNeonOrbit:
      case ScreenSaverConfig.clockNeonHolo:
      case ScreenSaverConfig.clockNeonDual:
      case ScreenSaverConfig.clockNeonPulse:
        _paintNeon(canvas, center, unit, t, frac, aHr, aMin, aSec);
      default:
        _paintGyro(canvas, center, unit, t, aHr, aMin, aSec);
    }
  }

  /// Style 1: Gyro Orbital Wireframe — three nested precessing 3D gimbal rings.
  void _paintGyro(
    Canvas canvas,
    Offset center,
    double unit,
    double t,
    double aHr,
    double aMin,
    double aSec,
  ) {
    final r = unit * 0.44;
    const f = 3.8;
    final rx1 = (math.sin(t * 0.42) * 0.28 + 0.26) * 0.65;
    final ry1 = math.cos(t * 0.31) * 0.32 * 0.65;

    final outer = <_Pt3>[];
    for (var i = 0; i <= 96; i++) {
      final a = i / 96 * math.pi * 2;
      outer.add(_proj(math.cos(a), math.sin(a), 0,
          rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r));
    }
    _drawRing(canvas, outer,
        width: unit * 0.0052, backAlpha: 0.14, frontAlpha: 0.56);

    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6 - math.pi / 2;
      final major = i % 3 == 0;
      final p1 = _proj(
          math.cos(a) * (major ? 0.89 : 0.94),
          math.sin(a) * (major ? 0.89 : 0.94),
          0,
          rx: rx1,
          ry: ry1,
          rz: 0,
          focal: f,
          center: center,
          radius: r);
      final p2 = _proj(math.cos(a) * 1.03, math.sin(a) * 1.03, 0,
          rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);
      _stroke
        ..strokeWidth = unit * (major ? 0.009 : 0.005)
        ..color = ink.withValues(alpha: major ? 0.86 : 0.44);
      canvas.drawLine(Offset(p1.x, p1.y), Offset(p2.x, p2.y), _stroke);
    }

    final rx2 = 0.72 + math.sin(t * 0.55) * 0.36;
    final ry2 = t * 0.28;
    final rz2 = math.cos(t * 0.38) * 0.22;
    final mid = <_Pt3>[];
    for (var i = 0; i <= 84; i++) {
      final a = i / 84 * math.pi * 2;
      mid.add(_proj(math.cos(a) * 0.84, math.sin(a) * 0.84, 0,
          rx: rx2, ry: ry2, rz: rz2, focal: f, center: center, radius: r));
    }
    _drawRing(canvas, mid,
        width: unit * 0.0040, backAlpha: 0.09, frontAlpha: 0.38);

    final rx3 = -0.64 + math.cos(t * 0.65) * 0.34;
    final ry3 = -t * 0.42 + 1.1;
    final rz3 = math.sin(t * 0.50) * 0.26;
    final inner = <_Pt3>[];
    for (var i = 0; i <= 84; i++) {
      final a = i / 84 * math.pi * 2;
      inner.add(_proj(math.cos(a) * 0.68, math.sin(a) * 0.68, 0,
          rx: rx3, ry: ry3, rz: rz3, focal: f, center: center, radius: r));
    }
    _drawRing(canvas, inner,
        width: unit * 0.0048,
        backAlpha: 0.14,
        frontAlpha: 0.72,
        useAccent: true);

    final bead = _proj(math.cos(aMin) * 0.84, math.sin(aMin) * 0.84, 0,
        rx: rx2, ry: ry2, rz: rz2, focal: f, center: center, radius: r);
    _fill.color = ink.withValues(alpha: 0.90);
    canvas.drawCircle(Offset(bead.x, bead.y), unit * 0.013, _fill);

    // Outer second trail arc
    final trail = <_Pt3>[];
    for (var i = 0; i <= 24; i++) {
      final a = aSec - (24 - i) * 0.045;
      trail.add(_proj(math.cos(a), math.sin(a), 0,
          rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r));
    }
    for (var i = 0; i < trail.length - 1; i++) {
      _stroke
        ..strokeWidth = unit * 0.011
        ..color = accent.withValues(alpha: (i / 24) * 0.88);
      canvas.drawLine(
          Offset(trail[i].x, trail[i].y),
          Offset(trail[i + 1].x, trail[i + 1].y),
          _stroke);
    }

    final c = _proj(0, 0, 0,
        rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);
    final pHr = _proj(math.cos(aHr) * 0.50, math.sin(aHr) * 0.50, 0.06,
        rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);
    final pMin = _proj(math.cos(aMin) * 0.72, math.sin(aMin) * 0.72, 0.12,
        rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);
    final pSec = _proj(math.cos(aSec) * 0.96, math.sin(aSec) * 0.96, 0.18,
        rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);
    final pTail = _proj(-math.cos(aSec) * 0.18, -math.sin(aSec) * 0.18, 0.18,
        rx: rx1, ry: ry1, rz: 0, focal: f, center: center, radius: r);

    _drawHand(canvas, c, pHr,
        color: ink.withValues(alpha: 0.94), width: unit * 0.018);
    _drawHand(canvas, c, pMin,
        color: ink.withValues(alpha: 0.90), width: unit * 0.012);
    _drawHand(canvas, pTail, pSec,
        color: accent, width: unit * 0.0068, tipDot: true);

    _stroke
      ..strokeWidth = unit * 0.0068
      ..color = accent;
    canvas.drawCircle(Offset(c.x, c.y), unit * 0.019, _stroke);
  }

  /// Style 2 (2A): Harmonic Ribbon — primary wave crest locked directly to the second hand
  /// plus a 1 Hz radial center ripple.
  void _paintWave(
    Canvas canvas,
    Offset center,
    double unit,
    double t,
    double frac,
    double aHr,
    double aMin,
    double aSec,
  ) {
    final r = unit * 0.44;
    const f = 3.8;
    final rx = 0.22 + math.sin(aSec) * 0.10;
    final ry = math.cos(aSec) * 0.12;
    final pulseEnv = math.exp(-frac * 3.2);
    final pulsePhi = (frac * 1.15 - 0.1) * math.pi * 0.5;

    const ringCount = 11;
    const segs = 72;
    for (var ri = 0; ri < ringCount; ri++) {
      final phi = (ri / (ringCount - 1) - 0.5) * math.pi * 0.86;
      final latWeight = math.cos(phi);
      final baseR = math.cos(phi);
      final baseZ = math.sin(phi) * 0.80;
      final dPulse = (phi.abs() - pulsePhi).abs();
      final ringRipple = math.exp(-dPulse * dPulse * 14.0) * pulseEnv * 0.11;

      final pts = <_Pt3>[];
      final hot = <double>[];
      for (var i = 0; i <= segs; i++) {
        final theta = (i / segs) * math.pi * 2;
        final dSec = _angDiff(theta, aSec);
        final secLobe = math.exp(-(dSec * dSec) / 0.28);
        final breath = math.sin(theta * 3 + t * 1.2 + phi * 2.2) * 0.022;
        final rad = baseR * (0.90 + breath + ringRipple + secLobe * 0.17 * latWeight);
        final zWarp = baseZ + secLobe * 0.14 * math.sin(phi * 1.5);
        pts.add(_proj(math.cos(theta) * rad, math.sin(theta) * rad, zWarp,
            rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r));
        hot.add((secLobe * (0.55 + latWeight * 0.45) + ringRipple * 3.5)
            .clamp(0.0, 1.0));
      }
      final isEq = phi.abs() < 0.16;
      _drawRing(canvas, pts,
          width: unit * (isEq ? 0.0064 : 0.0036),
          backAlpha: 0.08,
          frontAlpha: isEq ? 0.68 : 0.36,
          hotMask: hot);
    }

    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6 - math.pi / 2;
      final major = i % 3 == 0;
      final dSec = _angDiff(a, aSec);
      final flare = math.exp(-(dSec * dSec) / 0.25);
      final p1 = _proj(
          math.cos(a) * (major ? 0.84 : 0.88),
          math.sin(a) * (major ? 0.84 : 0.88),
          0,
          rx: rx,
          ry: ry,
          rz: 0,
          focal: f,
          center: center,
          radius: r);
      final p2 = _proj(
          math.cos(a) * (0.93 + flare * 0.06),
          math.sin(a) * (0.93 + flare * 0.06),
          0,
          rx: rx,
          ry: ry,
          rz: 0,
          focal: f,
          center: center,
          radius: r);
      _stroke
        ..strokeWidth = unit * (major ? 0.009 : 0.0048)
        ..color = flare > 0.35
            ? accent.withValues(alpha: (0.65 + flare * 0.35).clamp(0.0, 1.0))
            : ink.withValues(alpha: major ? 0.78 : 0.38);
      canvas.drawLine(Offset(p1.x, p1.y), Offset(p2.x, p2.y), _stroke);
    }

    final secTipRad = 0.90 + 0.17 + pulseEnv * 0.05;
    final c = _proj(0, 0, 0,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pHr = _proj(math.cos(aHr) * 0.48, math.sin(aHr) * 0.48, 0.08,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pMin = _proj(math.cos(aMin) * 0.68, math.sin(aMin) * 0.68, 0.14,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pSec = _proj(
        math.cos(aSec) * secTipRad, math.sin(aSec) * secTipRad, 0.02,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);

    _drawHand(canvas, c, pHr,
        color: ink.withValues(alpha: 0.94), width: unit * 0.018);
    _drawHand(canvas, c, pMin,
        color: ink.withValues(alpha: 0.90), width: unit * 0.012);
    _drawHand(canvas, c, pSec,
        color: accent, width: unit * 0.0068, tipDot: true);

    _stroke
      ..strokeWidth = unit * 0.0052
      ..color = accent.withValues(alpha: (0.38 + pulseEnv * 0.55).clamp(0.0, 1.0));
    canvas.drawCircle(
        Offset(c.x, c.y), unit * (0.016 + pulseEnv * 0.018), _stroke);
  }

  /// Style 3: Kinetic Prism Cage — nested 12-gon / 6-gon frames with multi-Z parallax hands.
  void _paintPrism(
    Canvas canvas,
    Offset center,
    double unit,
    double t,
    double hr,
    double aHr,
    double aMin,
    double aSec,
  ) {
    final r = unit * 0.44;
    const f = 3.6;
    final breathe = 1.0 + math.sin(t * 0.9) * 0.045;
    final rx = 0.26 + math.sin(t * 0.45) * 0.20;
    final ry = math.cos(t * 0.33) * 0.36;
    final rzA = t * 0.05;
    final rzB = -t * 0.12;

    final front = <_Pt3>[];
    final back = <_Pt3>[];
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6 - math.pi / 2;
      front.add(_proj(
          math.cos(a) * breathe, math.sin(a) * breathe, 0.22,
          rx: rx, ry: ry, rz: rzA, focal: f, center: center, radius: r));
      back.add(_proj(
          math.cos(a) * breathe, math.sin(a) * breathe, -0.22,
          rx: rx, ry: ry, rz: rzA, focal: f, center: center, radius: r));
    }

    _drawRing(canvas, [...back, back.first],
        width: unit * 0.0040, backAlpha: 0.10, frontAlpha: 0.30);

    for (var i = 0; i < 12; i++) {
      final quarter = i % 3 == 0;
      _stroke
        ..strokeWidth = unit * (quarter ? 0.0064 : 0.0032)
        ..color = (quarter ? accent : ink).withValues(alpha: quarter ? 0.48 : 0.20);
      canvas.drawLine(
          Offset(back[i].x, back[i].y), Offset(front[i].x, front[i].y), _stroke);
    }

    _drawRing(canvas, [...front, front.first],
        width: unit * 0.0056, backAlpha: 0.26, frontAlpha: 0.76);

    final hex = <_Pt3>[];
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      hex.add(_proj(math.cos(a) * 0.64, math.sin(a) * 0.64, 0.06,
          rx: rx + 0.14, ry: ry - 0.16, rz: rzB, focal: f, center: center, radius: r));
    }
    _drawRing(canvas, [...hex, hex.first],
        width: unit * 0.0052,
        backAlpha: 0.20,
        frontAlpha: 0.68,
        useAccent: true);

    final activeIdx = hr.round() % 12;
    _fill.color = accent.withValues(alpha: 0.94);
    canvas.drawCircle(
        Offset(front[activeIdx].x, front[activeIdx].y), unit * 0.018, _fill);

    final cHr = _proj(0, 0, -0.12,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pHr = _proj(math.cos(aHr) * 0.52, math.sin(aHr) * 0.52, -0.12,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final cMin = _proj(0, 0, 0.06,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pMin = _proj(math.cos(aMin) * 0.76, math.sin(aMin) * 0.76, 0.06,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final cSec = _proj(0, 0, 0.24,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pSec = _proj(math.cos(aSec) * 0.96, math.sin(aSec) * 0.96, 0.24,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);

    _stroke
      ..strokeWidth = unit * 0.0048
      ..color = accent.withValues(alpha: 0.55);
    canvas.drawLine(Offset(cHr.x, cHr.y), Offset(cSec.x, cSec.y), _stroke);

    _drawHand(canvas, cHr, pHr,
        color: ink.withValues(alpha: 0.80), width: unit * 0.020);
    _drawHand(canvas, cMin, pMin,
        color: ink.withValues(alpha: 0.94), width: unit * 0.012);
    _drawHand(canvas, cSec, pSec,
        color: accent, width: unit * 0.0068, tipDot: true);
  }

  /// Style 4 (4A): Perspective Depth Tunnel — 1 Hz shockwave travels back -> front
  /// with a glowing perspective spine piercing all 7 rings along `aSec`.
  void _paintTunnel(
    Canvas canvas,
    Offset center,
    double unit,
    double t,
    double frac,
    double aHr,
    double aMin,
    double aSec,
  ) {
    final r = unit * 0.42;
    const f = 3.2;
    final rx = math.sin(t * 0.36) * 0.12 + 0.10 + math.sin(aSec) * 0.05;
    final ry = math.cos(t * 0.28) * 0.16 + math.cos(aSec) * 0.05;
    final wavePos = frac * 1.15 - 0.05;

    const layers = 7;
    const segs = 64;
    final spinePts = <_Pt3>[];
    final spinePulse = <double>[];

    for (var l = 0; l < layers; l++) {
      final k = l / (layers - 1);
      final dWave = (k - wavePos).abs();
      final pulse = math.exp(-(dWave * dWave) / 0.042);
      final z = (0.5 - k) * 1.12;
      final baseRad = 0.52 + k * 0.44 + pulse * 0.055;

      final pts = <_Pt3>[];
      final hot = <double>[];
      for (var i = 0; i <= segs; i++) {
        final a = (i / segs) * math.pi * 2;
        final dSec = _angDiff(a, aSec);
        final angFlare = math.exp(-(dSec * dSec) / 0.24);
        final rad = baseRad + angFlare * 0.042;
        pts.add(_proj(math.cos(a) * rad, math.sin(a) * rad, z,
            rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r));
        hot.add((pulse * 0.72 + angFlare * 0.78 * (0.45 + k * 0.55))
            .clamp(0.0, 1.0));
      }
      final isFront = l == layers - 1;
      _drawRing(canvas, pts,
          width: unit * (isFront ? 0.0064 : 0.0034 + pulse * 0.0026),
          backAlpha: 0.05 + k * 0.12,
          frontAlpha: 0.16 + k * (isFront ? 0.56 : 0.26) + pulse * 0.25,
          hotMask: hot);

      final nodeRad = baseRad + 0.042;
      spinePts.add(_proj(math.cos(aSec) * nodeRad, math.sin(aSec) * nodeRad, z,
          rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r));
      spinePulse.add(pulse);
    }

    for (var i = 0; i < spinePts.length - 1; i++) {
      final a = spinePts[i];
      final b = spinePts[i + 1];
      _stroke
        ..strokeWidth = unit * (0.0036 + (spinePulse[i] + spinePulse[i + 1]) * 0.0032)
        ..color = accent.withValues(
            alpha: (0.24 + (i / spinePts.length) * 0.42 + spinePulse[i + 1] * 0.32)
                .clamp(0.0, 1.0));
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), _stroke);
    }

    for (var i = 0; i < spinePts.length; i++) {
      final k = i / (layers - 1);
      _fill.color = accent.withValues(
          alpha: (0.38 + k * 0.42 + spinePulse[i] * 0.35).clamp(0.0, 1.0));
      canvas.drawCircle(
          Offset(spinePts[i].x, spinePts[i].y),
          unit * (0.0055 + k * 0.0065 + spinePulse[i] * 0.009),
          _fill);
    }

    const zFront = -0.56;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6 - math.pi / 2;
      final major = i % 3 == 0;
      final p1 = _proj(
          math.cos(a) * (major ? 0.84 : 0.90),
          math.sin(a) * (major ? 0.84 : 0.90),
          zFront,
          rx: rx,
          ry: ry,
          rz: 0,
          focal: f,
          center: center,
          radius: r);
      final p2 = _proj(math.cos(a) * 0.96, math.sin(a) * 0.96, zFront,
          rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
      _stroke
        ..strokeWidth = unit * (major ? 0.009 : 0.0046)
        ..color = ink.withValues(alpha: major ? 0.90 : 0.44);
      canvas.drawLine(Offset(p1.x, p1.y), Offset(p2.x, p2.y), _stroke);
    }

    final frontPulse = math.exp(-math.pow(1 - wavePos, 2) / 0.042);
    final sweep = <_Pt3>[];
    for (var i = 0; i <= 26; i++) {
      final a = aSec - (26 - i) / 26 * 0.95;
      final sr = 0.96 + frontPulse * 0.055;
      sweep.add(_proj(math.cos(a) * sr, math.sin(a) * sr, zFront,
          rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r));
    }
    for (var i = 0; i < sweep.length - 1; i++) {
      _stroke
        ..strokeWidth = unit * 0.012
        ..color = accent.withValues(alpha: (i / 26) * 0.94);
      canvas.drawLine(
          Offset(sweep[i].x, sweep[i].y),
          Offset(sweep[i + 1].x, sweep[i + 1].y),
          _stroke);
    }

    final c = _proj(0, 0, zFront,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pHr = _proj(math.cos(aHr) * 0.48, math.sin(aHr) * 0.48, zFront,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pMin = _proj(math.cos(aMin) * 0.70, math.sin(aMin) * 0.70, zFront,
        rx: rx, ry: ry, rz: 0, focal: f, center: center, radius: r);
    final pSec = spinePts.last;

    _drawHand(canvas, c, pHr,
        color: ink.withValues(alpha: 0.94), width: unit * 0.018);
    _drawHand(canvas, c, pMin,
        color: ink.withValues(alpha: 0.90), width: unit * 0.012);
    _drawHand(canvas, c, pSec,
        color: accent, width: unit * 0.0068, tipDot: true);

    _fill.color = accent;
    canvas.drawCircle(Offset(c.x, c.y), unit * 0.016, _fill);
  }

  /// Layered additive neon stroke with crisp white core (zero expensive blurs).
  void _neonLine(
    Canvas canvas,
    Offset p1,
    Offset p2, {
    required Color color,
    required double width,
    bool coreWhite = true,
    double boost = 1.0,
  }) {
    _stroke
      ..strokeWidth = width * 4.4
      ..color = color.withValues(alpha: (0.14 * boost).clamp(0.0, 1.0));
    canvas.drawLine(p1, p2, _stroke);
    _stroke
      ..strokeWidth = width * 2.2
      ..color = color.withValues(alpha: (0.34 * boost).clamp(0.0, 1.0));
    canvas.drawLine(p1, p2, _stroke);
    _stroke
      ..strokeWidth = width * 1.15
      ..color = color.withValues(alpha: (0.95 * boost).clamp(0.0, 1.0));
    canvas.drawLine(p1, p2, _stroke);
    if (coreWhite) {
      _stroke
        ..strokeWidth = math.max(0.8, width * 0.45)
        ..color = Colors.white.withValues(alpha: (0.90 * boost).clamp(0.0, 1.0));
      canvas.drawLine(p1, p2, _stroke);
    }
  }

  /// 3D Neon Glass family (`neonOrbit`, `neonHolo`, `neonDual`, `neonPulse`)
  /// using TRUE 3D perspective projection (`rx, ry, rz`) driven by smooth random
  /// attitude wandering, plus translucent smoked glass that blends naturally
  /// into any photo wallpaper (zero hard-edged backdrop circle).
  void _paintNeon(
    Canvas canvas,
    Offset center,
    double unit,
    double t,
    double frac,
    double aHr,
    double aMin,
    double aSec,
  ) {
    final isHolo = style == ScreenSaverConfig.clockNeonHolo;
    final isDual = style == ScreenSaverConfig.clockNeonDual;
    final isPulse = style == ScreenSaverConfig.clockNeonPulse;
    final pulseEnv = math.exp(-frac * 3.0);

    final useCyber = palette == ScreenSaverConfig.clockPaletteCyber;
    final c1 = useCyber ? const Color(0xFF2DF2FF) : accent;
    // Follow-theme mode stays strictly single-hue (accent + soft white-tinted companion).
    final c2 = useCyber
        ? const Color(0xFFFF3BD4)
        : (Color.lerp(accent, const Color(0xFFF3F6FA), 0.58) ?? accent);

    final pose = _poseAt(t);
    final rx = pose.rx;
    final ry = pose.ry;
    final rz = pose.rz;
    final r = unit * 0.36;
    const f = 3.4;

    _Pt3 pr(double x, double y, double z) => _proj(
          x,
          y,
          z,
          rx: rx,
          ry: ry,
          rz: rz,
          focal: f,
          center: center,
          radius: r,
        );

    Path circlePath(double rad, double z, {int segs = 72}) {
      final path = Path();
      for (var i = 0; i <= segs; i++) {
        final a = (i / segs) * math.pi * 2;
        final p = pr(math.cos(a) * rad, math.sin(a) * rad, z);
        if (i == 0) {
          path.moveTo(p.x, p.y);
        } else {
          path.lineTo(p.x, p.y);
        }
      }
      return path;
    }

    void drawOrbitRing(
      double rad, {
      required double z,
      required Color color,
      required double width,
      required double alpha,
      double orx = 0,
      double ory = 0,
      double orz = 0,
    }) {
      final pts = <_Pt3>[];
      for (var i = 0; i <= 72; i++) {
        final a = (i / 72) * math.pi * 2;
        pts.add(_proj(
          math.cos(a) * rad,
          math.sin(a) * rad,
          z,
          rx: rx + orx,
          ry: ry + ory,
          rz: rz + orz,
          focal: f,
          center: center,
          radius: r,
        ));
      }
      for (var i = 0; i < pts.length - 1; i++) {
        final p0 = pts[i];
        final p1 = pts[i + 1];
        final depth = (((p0.z + p1.z) * 0.5 + 1.0) / 2.0).clamp(0.0, 1.0);
        final a = alpha * (0.40 + 0.65 * (1.0 - depth));
        _stroke
          ..strokeWidth = width
          ..color = color.withValues(alpha: a.clamp(0.0, 1.0));
        canvas.drawLine(Offset(p0.x, p0.y), Offset(p1.x, p1.y), _stroke);
      }
    }

    // Scheme 4: expanding 1 Hz holographic shockwave in true 3D space.
    if (isPulse) {
      final prRad = 1.03 + frac * 0.48;
      drawOrbitRing(prRad,
          z: 0, color: c1, width: unit * 0.015, alpha: pulseEnv * 0.16);
      drawOrbitRing(prRad,
          z: 0, color: c2, width: unit * 0.0038, alpha: pulseEnv * 0.78);
    }

    // Detached orbital halo rings
    drawOrbitRing(1.16,
        z: 0.02, color: c1, width: unit * 0.0024, alpha: 0.28);
    drawOrbitRing(1.30,
        z: -0.02, color: c2, width: unit * 0.0018, alpha: 0.18);

    // Scheme 3: counter-tilting chromatic dual-halo orbits
    if (isDual) {
      drawOrbitRing(1.22,
          z: 0,
          color: c1,
          width: unit * 0.011,
          alpha: 0.12,
          orx: 0.34,
          ory: math.sin(t * 0.38) * 0.22);
      drawOrbitRing(1.22,
          z: 0,
          color: c1,
          width: unit * 0.0030,
          alpha: 0.68,
          orx: 0.34,
          ory: math.sin(t * 0.38) * 0.22);
      drawOrbitRing(1.19,
          z: 0,
          color: c2,
          width: unit * 0.011,
          alpha: 0.12,
          orx: -0.32,
          ory: math.cos(t * 0.34) * 0.22);
      drawOrbitRing(1.19,
          z: 0,
          color: c2,
          width: unit * 0.0030,
          alpha: 0.66,
          orx: -0.32,
          ory: math.cos(t * 0.34) * 0.22);
    }

    // Floating micro-numerals & dust particles sorted by true 3D z depth
    final projectedParticles =
        <({_NeonParticle p, _Pt3 pt, double alpha, double waveHit})>[];
    for (final p in _neonParticles) {
      final a = p.ang + t * p.speed;
      final pt = pr(math.cos(a) * p.rad, math.sin(a) * p.rad, p.z);
      final waveHit = isPulse
          ? math.exp(-math.pow(p.rad - (1.03 + frac * 0.48), 2) / 0.012) *
              pulseEnv
          : 0.0;
      final alpha = (p.alpha * (pt.z < 0 ? 0.92 : 0.42) + waveHit * 0.62)
          .clamp(0.0, 1.0);
      projectedParticles.add((p: p, pt: pt, alpha: alpha, waveHit: waveHit));
    }

    final glyphSz = (unit * 0.022).clamp(7.0, 15.0);
    void drawParticlePass(bool front) {
      for (final item in projectedParticles) {
        if ((item.pt.z < 0) != front) continue;
        final p = item.p;
        final col = p.useC2 ? c2 : c1;
        if (p.isNum) {
          final tp = _cachedGlyph(p.ch, col, glyphSz * p.size, item.alpha);
          tp.paint(canvas,
              Offset(item.pt.x - tp.width / 2, item.pt.y - tp.height / 2));
        } else {
          _fill.color = (item.waveHit > 0.30 ? Colors.white : col)
              .withValues(alpha: item.alpha);
          canvas.drawCircle(
            Offset(item.pt.x, item.pt.y),
            unit * 0.0038 * p.size * (1.0 + item.waveHit * 0.75),
            _fill,
          );
        }
      }
    }

    drawParticlePass(false);

    // 3D smoked-titanium bezel wall + highly translucent glass face (for non-Holo)
    if (!isHolo) {
      const slices = 5;
      const depth = 0.085;
      final wallShader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0x66FFFFFF),
          Color(0x44424A56),
          Color(0x99DDE4EE),
          Color(0x38202630),
          Color(0x77FFFFFF),
        ],
        stops: [0.0, 0.24, 0.50, 0.76, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r * 1.12));

      for (var sIdx = slices; sIdx >= 1; sIdx--) {
        final z = (sIdx / slices) * depth;
        final slicePath = circlePath(1.03, z, segs: 64);
        _stroke
          ..shader = wallShader
          ..strokeWidth = r * 0.032;
        canvas.drawPath(slicePath, _stroke);
        _stroke.shader = null;
      }

      // Very translucent neutral smoked glass dial — wallpaper shows naturally through!
      final facePath = circlePath(0.99, 0.0, segs: 72);
      _fill.shader = RadialGradient(
        center: const Alignment(-0.25, -0.25),
        radius: 1.05,
        colors: [
          const Color(0x3022262E),
          Color.lerp(const Color(0x4210141A), c1, 0.05)!,
          const Color(0x600A0C12),
        ],
        stops: const [0.0, 0.62, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r * 1.05));
      canvas.drawPath(facePath, _fill);
      _fill.shader = null;

      // Refined thin gunmetal/glass front rim
      final rimPath = circlePath(1.01, 0.0, segs: 72);
      _stroke
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xB8FFFFFF),
            Color(0x55768090),
            Color(0xD8FFFFFF),
            Color(0x44424A56),
            Color(0xA0E4EAF2),
          ],
          stops: [0.0, 0.28, 0.52, 0.78, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: r * 1.08))
        ..strokeWidth = r * 0.044;
      canvas.drawPath(rimPath, _stroke);
      _stroke.shader = null;
    } else {
      drawOrbitRing(1.01, z: 0.0, color: c1, width: unit * 0.0052, alpha: 0.28);
      drawOrbitRing(0.98, z: 0.0, color: c2, width: unit * 0.0024, alpha: 0.42);
    }

    // Inner engraved rings on dial plane (z = 0)
    _stroke
      ..strokeWidth = unit * 0.0026
      ..color = c1.withValues(alpha: 0.34);
    canvas.drawPath(circlePath(0.915, 0.0, segs: 72), _stroke);
    _stroke
      ..strokeWidth = unit * 0.0020
      ..color = c1.withValues(alpha: 0.24);
    canvas.drawPath(circlePath(0.805, 0.0, segs: 72), _stroke);

    // 60 fine minute ticks flaring subtly near the second hand
    for (var i = 0; i < 60; i++) {
      if (i % 5 == 0) continue;
      final a = i * math.pi / 30 - math.pi / 2;
      final d = _angDiff(a, aSec);
      final near = math.exp(-(d * d) / 0.14);
      final p1 = pr(math.cos(a) * 0.835, math.sin(a) * 0.835, 0.0);
      final p2 = pr(math.cos(a) * 0.900, math.sin(a) * 0.900, 0.0);
      _stroke
        ..strokeWidth = unit * (0.0026 + near * 0.0022)
        ..color = (near > 0.25 ? c1 : ink)
            .withValues(alpha: (0.28 + near * 0.62).clamp(0.0, 1.0));
      canvas.drawLine(Offset(p1.x, p1.y), Offset(p2.x, p2.y), _stroke);
    }

    // Active second comet arc hugging inner rim
    final span = isDual ? 1.1 : 0.72;
    final trailPts = <_Pt3>[];
    for (var i = 0; i <= 20; i++) {
      final a = aSec - (20 - i) / 20 * span;
      trailPts.add(pr(math.cos(a) * 0.955, math.sin(a) * 0.955, -0.005));
    }
    for (var i = 0; i < trailPts.length - 1; i++) {
      _stroke
        ..strokeWidth = unit * 0.0072
        ..color = (i > 10 ? c1 : c2).withValues(alpha: ((i + 1) / 20) * 0.82);
      canvas.drawLine(
        Offset(trailPts[i].x, trailPts[i].y),
        Offset(trailPts[i + 1].x, trailPts[i + 1].y),
        _stroke,
      );
    }

    // 12 dual-tone white-core neon hour bars
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6 - math.pi / 2;
      final quarter = i % 3 == 0;
      final d = _angDiff(a, aSec);
      final hit = math.exp(-(d * d) / 0.18);
      final p1 = pr(
        math.cos(a) * (quarter ? 0.67 : 0.69),
        math.sin(a) * (quarter ? 0.67 : 0.69),
        -0.012,
      );
      final p2 = pr(math.cos(a) * 0.895, math.sin(a) * 0.895, -0.012);
      _neonLine(
        canvas,
        Offset(p1.x, p1.y),
        Offset(p2.x, p2.y),
        color: quarter ? c1 : c2,
        width: r * (quarter ? 0.024 : 0.020),
        boost: 0.95 + hit * (isDual ? 0.65 : 0.35),
      );
    }

    // True 3D raised hands separated along Z so parallax is unmistakable when tumbling
    final cHr = pr(0, 0, -0.028);
    final pHr = pr(math.cos(aHr) * 0.48, math.sin(aHr) * 0.48, -0.028);
    final cMin = pr(0, 0, -0.048);
    final pMin = pr(math.cos(aMin) * 0.80, math.sin(aMin) * 0.80, -0.048);
    final pSecTail =
        pr(-math.cos(aSec) * 0.16, -math.sin(aSec) * 0.16, -0.068);
    final pSec = pr(math.cos(aSec) * 0.90, math.sin(aSec) * 0.90, -0.068);

    _stroke
      ..strokeWidth = unit * 0.0040
      ..color = c1.withValues(alpha: 0.55);
    canvas.drawLine(Offset(cHr.x, cHr.y), Offset(pSecTail.x, pSecTail.y), _stroke);

    _neonLine(canvas, Offset(cHr.x, cHr.y), Offset(pHr.x, pHr.y),
        color: c1, width: r * 0.036, boost: 1.0);
    _neonLine(canvas, Offset(cMin.x, cMin.y), Offset(pMin.x, pMin.y),
        color: c1, width: r * 0.026, boost: 1.1);
    _neonLine(canvas, Offset(pSecTail.x, pSecTail.y), Offset(pSec.x, pSec.y),
        color: c1, width: r * 0.010, boost: 1.05);

    final cCap = pr(0, 0, -0.072);
    _fill.color = const Color(0xCC0C1016);
    canvas.drawCircle(Offset(cCap.x, cCap.y), r * 0.052, _fill);
    _stroke
      ..strokeWidth = r * 0.015
      ..color = c1.withValues(alpha: 0.92);
    canvas.drawCircle(Offset(cCap.x, cCap.y), r * 0.052, _stroke);
    _fill.color = Colors.white;
    canvas.drawCircle(Offset(cCap.x, cCap.y), r * 0.022, _fill);

    // Subtle glass specular highlight sheen on non-Holo face
    if (!isHolo) {
      final facePath = circlePath(0.97, 0.0, segs: 64);
      _fill.shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0x1CFFFFFF),
          Color(0x06FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, 0.34, 0.58],
      ).createShader(Rect.fromCircle(center: center, radius: r * 1.02));
      canvas.drawPath(facePath, _fill);
      _fill.shader = null;
    }

    drawParticlePass(true);
  }

  @override
  bool shouldRepaint(covariant _WireframeClockPainter old) =>
      old.style != style ||
      old.palette != palette ||
      old.now != now ||
      old.phaseAnchor != phaseAnchor ||
      old.animation != animation ||
      old.ink != ink ||
      old.accent != accent ||
      old.smooth != smooth;
}

double analogClockSize(BuildContext context) =>
    Design.px(560).clamp(280.0, 620.0);
