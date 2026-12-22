import 'dart:math' as math;
import 'package:flutter/material.dart';

const spectrumStyleLabels = {
  'bars': '渐变音柱',
  'segments': '分段音柱',
  'mirror': '对称频带',
  'outline': '频带轮廓',
  'needles': '峰值细针',
  'dots': '圆点矩阵',
  'ribbon': '双线飘带',
  'wave': '中轴波形',
  'capsules': '圆角音柱',
};

/// 原生侧固定只报 24 个 FFT 频带；柱数取 24 时一根柱对一段，取别的值就按
/// 下标就近映射（窄卡少画几根、宽卡多排几根，视觉更匀）。
const int spectrumBandCount = 24;

/// 按宽度反推该画几根柱：每根约 11 逻辑像素，夹在 12~36 之间。
///
/// 卡片从 3 格宽到 11 格宽差三倍多，写死 24 根时窄卡挤成一排细线、
/// 宽卡又稀得像刻度。底栏和铺满档不传柱数，仍是 24。
int spectrumBarCountFor(double width) => (width / 11).clamp(12, 36).round();

/// Monotone cubic Hermite contour. A shared tangent at each band makes the
/// joins smooth; zero tangent at peaks/troughs avoids ringing or overshoot.
/// The path stays bounded and uses at most 26 points, with no retained history.
Path buildSpectrumContour(Size size, List<double> levels, {int count = 24}) {
  final path = Path();
  if (size.isEmpty || size.height < 2) return path;
  final count_ = count.clamp(4, 64);
  final base = size.height - 1, height = math.max(0.0, size.height - 3);
  final points = <Offset>[
    Offset(0, base),
    for (var i = 0; i < count_; i++)
      Offset((i + .5) * size.width / count_,
          base - (_bandLevel(levels, i, count_) * height)),
    Offset(size.width, base),
  ];
  final slopes = List<double>.filled(points.length, 0);
  for (var i = 1; i < points.length - 1; i++) {
    final before =
        (points[i].dy - points[i - 1].dy) / (points[i].dx - points[i - 1].dx);
    final after =
        (points[i + 1].dy - points[i].dy) / (points[i + 1].dx - points[i].dx);
    if (before * after > 0) slopes[i] = 2 * before * after / (before + after);
  }
  path.moveTo(points.first.dx, points.first.dy);
  for (var i = 0; i < points.length - 1; i++) {
    final start = points[i], end = points[i + 1], dx = (end.dx - start.dx) / 3;
    path.cubicTo(start.dx + dx, start.dy + slopes[i] * dx, end.dx - dx,
        end.dy - slopes[i + 1] * dx, end.dx, end.dy);
  }
  return path;
}

/// 把第 [i] 根柱映射回原生那 24 段里它覆盖的一段，取区间峰值。
///
/// 柱数等于 24 时就是原样一一对应；柱数少（窄卡）时取两段里的较大值，
/// 峰值不会被抹平；柱数多（宽卡）时相邻柱共用一个源段，看起来是同一段的斜坡。
double _bandLevel(List<double> levels, int i, int count) {
  if (levels.isEmpty) return 0;
  final from = i * levels.length ~/ count;
  final to = math.min(
      levels.length, math.max(from + 1, (i + 1) * levels.length ~/ count + 1));
  var peak = 0.0;
  for (var j = from; j < to && j < levels.length; j++) {
    final value = levels[j];
    if (value.isFinite && value > peak) peak = value;
  }
  return peak.clamp(0.0, 1.0);
}

Path _smoothThrough(List<Offset> points) {
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);
  if (points.length == 1) return path;
  final slopes = List<double>.filled(points.length, 0);
  for (var i = 1; i < points.length - 1; i++) {
    final dx0 = points[i].dx - points[i - 1].dx;
    final dx1 = points[i + 1].dx - points[i].dx;
    if (dx0 == 0 || dx1 == 0) continue;
    final before = (points[i].dy - points[i - 1].dy) / dx0;
    final after = (points[i + 1].dy - points[i].dy) / dx1;
    if (before * after > 0) slopes[i] = 2 * before * after / (before + after);
  }
  for (var i = 0; i < points.length - 1; i++) {
    final start = points[i], end = points[i + 1];
    final dx = (end.dx - start.dx) / 3;
    path.cubicTo(start.dx + dx, start.dy + slopes[i] * dx, end.dx - dx,
        end.dy - slopes[i + 1] * dx, end.dx, end.dy);
  }
  return path;
}

List<Offset> _bandPoints(Size size, List<double> levels, int count,
    {required double baseline, required double reach, double scale = 1}) {
  return [
    for (var i = 0; i < count; i++)
      Offset(
        (i + .5) * size.width / count,
        baseline - _bandLevel(levels, i, count) * reach * scale,
      ),
  ];
}

// All styles read the same real FFT bands. No waveform simulation, ticker,
// blur, bitmap or additional native sampler. Work is bounded to 36 * 12 cells.
//
// 淡出和整体透明度直接合成到每根音柱/梯度着色器里，全程零 saveLayer，
// 避免 Adreno 530 在 20–30 Hz 重绘时反复分配离屏 FBO 或整屏闪帧。
double _edgeFadeFactor(double norm, double fadeX) {
  if (fadeX <= 0) return 1.0;
  final edge = fadeX.clamp(0.01, 0.45);
  if (norm < edge) return (norm / edge).clamp(0.0, 1.0);
  if (norm > 1.0 - edge) return ((1.0 - norm) / edge).clamp(0.0, 1.0);
  return 1.0;
}

void paintSpectrum(Canvas canvas, Size size,
    {required List<double> levels,
    required Color accent,
    required Color edge,
    required String style,
    int count = spectrumBandCount,
    bool ambientHero = false,
    double opacity = 1,
    double fadeTop = 0,
    double fadeX = 0,
    double maxBarWidth = 9}) {
  if (size.isEmpty || size.height < 2) return;
  final alpha = opacity.clamp(0.0, 1.0);
  if (alpha <= 0.001) return;
  _paintSpectrum(canvas, size,
      levels: levels,
      accent: accent,
      edge: edge,
      style: style,
      count: count,
      ambientHero: ambientHero,
      opacity: alpha,
      fadeTop: fadeTop.clamp(0.0, 0.9),
      fadeX: fadeX.clamp(0.0, 0.45),
      maxBarWidth: maxBarWidth.clamp(1.0, 96.0));
}

/// Height from the bottom of [size] to the visual peak of band [index].
double spectrumPeakHeight(
  Size size,
  List<double> levels, {
  required String style,
  required int index,
  int count = spectrumBandCount,
  double maxBarWidth = 9,
  bool ambientHero = false,
  bool continuous = false,
}) {
  if (size.isEmpty || size.height < 2) return 0;
  final n = count.clamp(4, 64);
  final i = index.clamp(0, n - 1);
  final level = _bandLevel(levels, i, n);
  if (ambientHero) {
    return _ambientPeakHeight(
      size,
      style: style,
      index: i,
      count: n,
      level: level,
      maxBarWidth: maxBarWidth,
      continuous: continuous,
    );
  }
  switch (style) {
    case 'mirror':
      final h = (level * (size.height - 2)).clamp(1.0, size.height);
      return (size.height + h) / 2;
    case 'wave':
      final center = size.height / 2;
      final amp = math.max(4.0, center - 3);
      return center + level * amp;
    case 'outline':
    case 'ribbon':
      return 1 + level * math.max(0.0, size.height - 3);
    case 'segments':
      final segments = (size.height / 5).floor().clamp(3, 12);
      final lit = (level * segments).ceil().clamp(0, segments);
      return lit * (size.height / segments);
    case 'dots':
      final step = size.width / n;
      final rows = (size.height / math.max(7.0, step * .9)).floor().clamp(3, 8);
      final litRows = (level * rows).ceil().clamp(0, rows);
      return litRows * (size.height / rows);
    case 'needles':
      if (level <= .02) return 2.5;
      return (level * math.max(0.0, size.height - 2)).clamp(3.0, size.height);
    case 'capsules':
      final step = size.width / n;
      final width =
          (step * .72).clamp(2.0, math.max(2.0, maxBarWidth * 1.6)).toDouble();
      return math.max(width, level * (size.height - 2));
    default:
      return (level * (size.height - 2)).clamp(1.0, size.height);
  }
}

double _ambientPeakHeight(
  Size size, {
  required String style,
  required int index,
  required int count,
  required double level,
  required double maxBarWidth,
  bool continuous = false,
}) {
  final mirror = style == 'mirror';
  final baseline = mirror ? size.height / 2 : size.height * .72;
  final upMax = math.max(1.0, baseline - 4);
  final norm = (index + .5) / count;
  final edgeTaper = math.sin(norm * math.pi).clamp(0.25, 1.0);
  final value = level * (0.45 + 0.55 * edgeTaper);
  final floor = size.height - baseline;
  switch (style) {
    case 'wave':
      final center = size.height / 2;
      final amp = math.max(4.0, center - 3);
      return center + level * amp;
    case 'ribbon':
      return floor + value * upMax;
    case 'outline':
      final base = baseline - 1;
      final height = math.max(0.0, baseline - 3);
      return size.height - (base - level * height);
    case 'mirror':
      final h = (value * (size.height - 8)).clamp(4.0, size.height - 8);
      return (size.height + h) / 2;
    case 'segments':
      if (continuous) return floor + value * upMax;
      final segments = (upMax / 9.0).floor().clamp(6, 14);
      final lit =
          value > .012 ? (value * segments).ceil().clamp(1, segments) : 0;
      return floor + lit * (upMax / segments);
    case 'dots':
      if (continuous) return floor + value * upMax;
      final step = size.width / count;
      final rows = (upMax / math.max(7.0, step * .9)).floor().clamp(3, 8);
      final litRows = (value * rows).ceil().clamp(0, rows);
      return floor + litRows * (upMax / rows);
    case 'needles':
      if (value <= .02) return floor + 2.5;
      return floor + (value * upMax).clamp(3.0, upMax);
    case 'capsules':
      final step = size.width / count;
      final capMax = maxBarWidth > 9 ? math.max(14.0, maxBarWidth * .7) : 14.0;
      final capW = (step * .68).clamp(3.5, capMax);
      final h = value <= .012
          ? capW
          : math.max(capW, (value * upMax).clamp(capW, upMax));
      return floor + h;
    default:
      final h = (value * upMax).clamp(3.0, upMax);
      return floor + h;
  }
}

void _paintSpectrum(Canvas canvas, Size size,
    {required List<double> levels,
    required Color accent,
    required Color edge,
    required String style,
    int count = spectrumBandCount,
    bool ambientHero = false,
    double opacity = 1.0,
    double fadeTop = 0.0,
    double fadeX = 0.0,
    double maxBarWidth = 9.0}) {
  if (size.isEmpty || size.height < 2) return;
  final n = count.clamp(4, 64);
  if (ambientHero) {
    _paintAmbientHeroSpectrum(canvas, size,
        levels: levels,
        accent: accent,
        style: style,
        count: n,
        opacity: opacity,
        fadeTop: fadeTop,
        fadeX: fadeX,
        maxBarWidth: maxBarWidth);
    return;
  }
  final step = size.width / n;
  final width = (step * .56).clamp(1.0, maxBarWidth);
  final trackBaseAlpha = .5 * opacity;
  final track = Paint()..color = edge.withValues(alpha: trackBaseAlpha);
  final topColor = Color.lerp(accent, Colors.white, .25)!;
  final bounds = Offset.zero & size;
  final ink = Paint()
    ..shader = (fadeTop > 0
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [
                    0.0,
                    fadeTop.clamp(0.02, 0.85),
                    1.0
                  ],
                colors: [
                    topColor.withValues(alpha: 0.0),
                    accent.withValues(alpha: opacity),
                    accent.withValues(alpha: .35 * opacity),
                  ])
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                    topColor.withValues(alpha: opacity),
                    accent.withValues(alpha: opacity),
                    accent.withValues(alpha: .35 * opacity),
                  ]))
        .createShader(bounds);
  double level(int i) => _bandLevel(levels, i, n);
  if (style == 'outline') {
    final path = buildSpectrumContour(size, levels, count: n);
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final fillPaint = Paint();
    if (fadeX > 0) {
      fillPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        stops: [0, fadeX, 1 - fadeX, 1],
        colors: [
          accent.withValues(alpha: 0),
          accent.withValues(alpha: .12 * opacity),
          accent.withValues(alpha: .12 * opacity),
          accent.withValues(alpha: 0),
        ],
      ).createShader(bounds);
    } else {
      fillPaint.color = accent.withValues(alpha: .12 * opacity);
    }
    canvas.drawPath(fill, fillPaint);
    if (fadeX > 0) {
      ink.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        stops: [0, fadeX, 1 - fadeX, 1],
        colors: [
          accent.withValues(alpha: 0),
          accent.withValues(alpha: opacity),
          accent.withValues(alpha: opacity),
          accent.withValues(alpha: 0),
        ],
      ).createShader(bounds);
    }
    canvas.drawPath(
        path,
        ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round);
    return;
  }
  if (style == 'segments') {
    final segments = (size.height / 5).floor().clamp(3, 12);
    final cell = size.height / segments;
    final cellH = math.max(1.0, cell - 1.6);
    final lits = List<int>.generate(n, (i) => (level(i) * segments).ceil(),
        growable: false);
    // Batch all track rects in Pass 1 and all shader ink rects in Pass 2 so
    // Skia issues 2 batched draw calls instead of switching Paint 48 times.
    for (var i = 0; i < n; i++) {
      final ef = _edgeFadeFactor((i + .5) / n, fadeX);
      if (ef <= 0.01) continue;
      if (fadeX > 0) track.color = edge.withValues(alpha: trackBaseAlpha * ef);
      final x = (i + .5) * step - width / 2;
      final lit = lits[i];
      for (var j = lit; j < segments; j++) {
        canvas.drawRect(
            Rect.fromLTWH(x, size.height - (j + 1) * cell, width, cellH),
            track);
      }
    }
    for (var i = 0; i < n; i++) {
      final ef = _edgeFadeFactor((i + .5) / n, fadeX);
      if (ef <= 0.01) continue;
      if (fadeX > 0) ink.color = Colors.white.withValues(alpha: ef);
      final x = (i + .5) * step - width / 2;
      final lit = lits[i];
      for (var j = 0; j < lit; j++) {
        canvas.drawRect(
            Rect.fromLTWH(x, size.height - (j + 1) * cell, width, cellH), ink);
      }
    }
    return;
  }
  if (style == 'needles') {
    _paintNeedles(canvas, size, level, n, step, accent, track,
        ambient: false, opacity: opacity, fadeX: fadeX);
    return;
  }
  if (style == 'dots') {
    _paintDots(canvas, size, level, n, step, ink, track,
        ambient: false, fadeX: fadeX);
    return;
  }
  if (style == 'ribbon') {
    _paintRibbon(canvas, size, levels, n, accent,
        baseline: size.height - 1,
        reach: math.max(0.0, size.height - 3),
        opacity: opacity,
        fadeX: fadeX);
    return;
  }
  if (style == 'wave') {
    _paintWave(canvas, size, levels, n, accent, opacity: opacity, fadeX: fadeX);
    return;
  }
  if (style == 'capsules') {
    _paintCapsules(canvas, size, level, n, step, accent, edge,
        opacity: opacity, fadeX: fadeX, maxBarWidth: maxBarWidth);
    return;
  }
  final mirror = style == 'mirror';
  final vals = List<double>.generate(n, level, growable: false);
  for (var i = 0; i < n; i++) {
    final value = vals[i];
    if (value > .015) continue;
    final ef = _edgeFadeFactor((i + .5) / n, fadeX);
    if (ef <= 0.01) continue;
    if (fadeX > 0) track.color = edge.withValues(alpha: trackBaseAlpha * ef);
    final x = (i + .5) * step - width / 2;
    final h = (value * (size.height - 2)).clamp(1.0, size.height);
    final rect = Rect.fromLTWH(
        x, mirror ? (size.height - h) / 2 : size.height - h, width, h);
    canvas.drawRect(rect, track);
  }
  for (var i = 0; i < n; i++) {
    final value = vals[i];
    if (value <= .015) continue;
    final ef = _edgeFadeFactor((i + .5) / n, fadeX);
    if (ef <= 0.01) continue;
    if (fadeX > 0) ink.color = Colors.white.withValues(alpha: ef);
    final x = (i + .5) * step - width / 2;
    final h = (value * (size.height - 2)).clamp(1.0, size.height);
    final rect = Rect.fromLTWH(
        x, mirror ? (size.height - h) / 2 : size.height - h, width, h);
    canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1)), ink);
  }
}

/// Wallpaper-blended ambient visualizer for the Negative-One hero stage:
/// translucent glass-lit bars/contours with soft mirrored reflection and no
/// harsh opaque idle tracks, so the wallpaper shines seamlessly through.
void _paintAmbientHeroSpectrum(Canvas canvas, Size size,
    {required List<double> levels,
    required Color accent,
    required String style,
    required int count,
    double opacity = 1.0,
    double fadeTop = 0.0,
    double fadeX = 0.0,
    double maxBarWidth = 9.0}) {
  final mirror = style == 'mirror';
  final step = size.width / count;
  final barCap = maxBarWidth > 9 ? math.max(7.5, maxBarWidth * .45) : 7.5;
  final width = (step * .42).clamp(2.0, barCap);
  final baseline = mirror ? size.height / 2 : size.height * .72;
  final upMax = baseline - 4;
  final reflectMax = size.height - baseline - 4;
  final topTip = Color.lerp(accent, Colors.white, .46)!;
  final upRect = Rect.fromLTWH(
      0, mirror ? 4 : 0, size.width, mirror ? size.height - 8 : baseline);
  final upPaint = Paint()
    ..shader = (fadeTop > 0
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [
                  0.0,
                  fadeTop.clamp(0.04, 0.35),
                  math.max(0.45, fadeTop.clamp(0.04, 0.35) + 0.12),
                  1.0,
                ],
                colors: [
                  topTip.withValues(alpha: 0.0),
                  topTip.withValues(alpha: .82 * opacity),
                  accent.withValues(alpha: .54 * opacity),
                  accent.withValues(alpha: .10 * opacity),
                ],
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.45, 1.0],
                colors: [
                  topTip.withValues(alpha: .82 * opacity),
                  accent.withValues(alpha: .54 * opacity),
                  accent.withValues(alpha: .10 * opacity),
                ],
              ))
        .createShader(upRect);
  final reflectPaint = Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        accent.withValues(alpha: .24 * opacity),
        accent.withValues(alpha: .0),
      ],
    ).createShader(Rect.fromLTWH(0, baseline, size.width, reflectMax + 4));

  // Whisper-thin luminous horizon line anchoring the visualizer/reflection to the wallpaper
  final horizonPaint = Paint()
    ..shader = LinearGradient(
      colors: [
        accent.withValues(alpha: 0),
        topTip.withValues(alpha: .28 * opacity),
        accent.withValues(alpha: 0),
      ],
      stops: const [0.0, 0.5, 1.0],
    ).createShader(Rect.fromLTWH(0, baseline - 1, size.width, 2))
    ..strokeWidth = 1.0;
  if (style == 'wave') {
    _paintWave(canvas, size, levels, count, accent,
        ambient: true, opacity: opacity, fadeX: fadeX);
    return;
  }
  if (style == 'ribbon') {
    _paintRibbon(canvas, size, levels, count, accent,
        baseline: baseline,
        reach: upMax,
        ambient: true,
        opacity: opacity,
        fadeX: fadeX);
    canvas.drawLine(
        Offset(0, baseline), Offset(size.width, baseline), horizonPaint);
    return;
  }
  if (style == 'needles') {
    _paintNeedles(canvas, size, (i) => _bandLevel(levels, i, count), count,
        step, accent, upPaint,
        ambient: true,
        baseline: baseline,
        reach: upMax,
        reflectMax: reflectMax,
        opacity: opacity,
        fadeX: fadeX);
    canvas.drawLine(
        Offset(0, baseline), Offset(size.width, baseline), horizonPaint);
    return;
  }
  if (style == 'dots') {
    _paintDots(canvas, size, (i) => _bandLevel(levels, i, count), count, step,
        upPaint, reflectPaint,
        ambient: true, baseline: baseline, reach: upMax, fadeX: fadeX);
    canvas.drawLine(
        Offset(0, baseline), Offset(size.width, baseline), horizonPaint);
    return;
  }
  if (style == 'capsules') {
    canvas.drawLine(
        Offset(0, baseline), Offset(size.width, baseline), horizonPaint);
    final capCap = maxBarWidth > 9 ? math.max(14.0, maxBarWidth * .7) : 14.0;
    final capW = (step * .68).clamp(3.5, capCap);
    final radius = Radius.circular(capW / 2);
    for (var i = 0; i < count; i++) {
      final raw = _bandLevel(levels, i, count);
      final norm = (i + .5) / count;
      final edgeTaper = math.sin(norm * math.pi).clamp(0.25, 1.0);
      final value = raw * (0.45 + 0.55 * edgeTaper);
      final ef = _edgeFadeFactor(norm, fadeX);
      if (ef <= 0.01) continue;
      final x = (i + .5) * step - capW / 2;
      if (fadeX > 0) upPaint.color = Colors.white.withValues(alpha: ef);
      final h = value <= .012
          ? capW
          : math.max(capW, (value * upMax).clamp(capW, upMax));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, baseline - h, capW, h), radius),
        value <= .012 ? reflectPaint : upPaint,
      );
      if (value > .012) {
        final rh = (h * .42).clamp(capW * .7, reflectMax);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, baseline + 3, capW, rh), radius),
          reflectPaint,
        );
      }
    }
    return;
  }

  canvas.drawLine(
      Offset(0, baseline), Offset(size.width, baseline), horizonPaint);

  if (style == 'outline') {
    final upSize = Size(size.width, baseline);
    final path = buildSpectrumContour(upSize, levels, count: count);
    final fill = Path.from(path)
      ..lineTo(size.width, baseline)
      ..lineTo(0, baseline)
      ..close();
    final fillRect = Rect.fromLTWH(0, 0, size.width, baseline);
    canvas.drawPath(
      fill,
      Paint()
        ..shader = (fadeX > 0
                ? LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: [0, fadeX, 1 - fadeX, 1],
                    colors: [
                      accent.withValues(alpha: 0),
                      accent.withValues(alpha: .18 * opacity),
                      accent.withValues(alpha: .18 * opacity),
                      accent.withValues(alpha: 0),
                    ],
                  )
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      accent.withValues(alpha: .24 * opacity),
                      accent.withValues(alpha: .02 * opacity),
                    ],
                  ))
            .createShader(fillRect),
    );
    canvas.save();
    canvas.translate(0, baseline);
    canvas.scale(1, -(reflectMax / math.max(1.0, upMax)).clamp(0.18, 0.36));
    canvas.translate(0, -baseline);
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: .0),
            accent.withValues(alpha: .22 * opacity),
          ],
        ).createShader(fillRect),
    );
    canvas.restore();
    if (fadeX > 0) {
      upPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        stops: [0, fadeX, 1 - fadeX, 1],
        colors: [
          topTip.withValues(alpha: 0),
          topTip.withValues(alpha: .82 * opacity),
          topTip.withValues(alpha: .82 * opacity),
          topTip.withValues(alpha: 0),
        ],
      ).createShader(fillRect);
    }
    canvas.drawPath(
      path,
      upPaint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round,
    );
    return;
  }

  if (style == 'segments') {
    final segments = (upMax / 9.0).floor().clamp(6, 14);
    final cell = upMax / segments;
    final cellH = math.max(2.5, cell - 2.8);
    final r = Radius.circular(math.min(width / 2, 1.8));
    final maxReflectRows = (reflectMax / cell).floor();
    final lits = List<int>.filled(count, 0);
    final fades = List<double>.filled(count, 1.0);
    for (var i = 0; i < count; i++) {
      final raw = _bandLevel(levels, i, count);
      final norm = (i + .5) / count;
      final edgeTaper = math.sin(norm * math.pi).clamp(0.25, 1.0);
      final value = raw * (0.45 + 0.55 * edgeTaper);
      final ef = _edgeFadeFactor(norm, fadeX);
      fades[i] = ef;
      if (value > .012 && ef > 0.01) {
        lits[i] = (value * segments).ceil().clamp(1, segments);
      }
    }
    // Pass 1: upward lit segments; Pass 2: reflected segments (batched by Paint).
    for (var i = 0; i < count; i++) {
      final lit = lits[i];
      if (lit <= 0) continue;
      if (fadeX > 0) upPaint.color = Colors.white.withValues(alpha: fades[i]);
      final x = (i + .5) * step - width / 2;
      for (var j = 0; j < lit; j++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, baseline - (j + 1) * cell, width, cellH),
            r,
          ),
          upPaint,
        );
      }
    }
    for (var i = 0; i < count; i++) {
      final lit = lits[i];
      if (lit <= 0) continue;
      final reflectLit = math.min((lit * .38).ceil(), maxReflectRows);
      if (reflectLit <= 0) continue;
      if (fadeX > 0) {
        reflectPaint.color = Colors.white.withValues(alpha: fades[i]);
      }
      final x = (i + .5) * step - width / 2;
      for (var j = 0; j < reflectLit; j++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, baseline + 2 + j * cell, width, cellH),
            r,
          ),
          reflectPaint,
        );
      }
    }
    return;
  }

  final heights = List<double>.filled(count, 0.0);
  final fades = List<double>.filled(count, 1.0);
  final radius = Radius.circular(width / 2);
  for (var i = 0; i < count; i++) {
    final raw = _bandLevel(levels, i, count);
    final norm = (i + .5) / count;
    final edgeTaper = math.sin(norm * math.pi).clamp(0.25, 1.0);
    final value = raw * (0.45 + 0.55 * edgeTaper);
    final ef = _edgeFadeFactor(norm, fadeX);
    fades[i] = ef;
    if (value <= .012 || ef <= 0.01) continue;
    final x = (i + .5) * step - width / 2;
    if (fadeX > 0) upPaint.color = Colors.white.withValues(alpha: ef);
    if (mirror) {
      final h = (value * (size.height - 8)).clamp(4.0, size.height - 8);
      final top = (size.height - h) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, top, width, h), radius),
        upPaint,
      );
      continue;
    }
    final h = (value * upMax).clamp(3.0, upMax);
    heights[i] = h;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, baseline - h, width, h), radius),
      upPaint,
    );
  }
  if (!mirror) {
    for (var i = 0; i < count; i++) {
      final h = heights[i];
      if (h <= 0) continue;
      if (fadeX > 0) {
        reflectPaint.color = Colors.white.withValues(alpha: fades[i]);
      }
      final x = (i + .5) * step - width / 2;
      final rh = (h * .36).clamp(2.0, reflectMax);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, baseline + 2, width, rh), radius),
        reflectPaint,
      );
    }
  }
}

void _paintCapsules(
  Canvas canvas,
  Size size,
  double Function(int i) level,
  int count,
  double step,
  Color accent,
  Color edge, {
  required double opacity,
  required double fadeX,
  required double maxBarWidth,
}) {
  final width =
      (step * .72).clamp(2.0, math.max(2.0, maxBarWidth * 1.6)).toDouble();
  final radius = Radius.circular(width / 2);
  final track = Paint()..color = edge.withValues(alpha: .42 * opacity);
  final topColor = Color.lerp(accent, Colors.white, .55)!;
  for (var i = 0; i < count; i++) {
    final ef = _edgeFadeFactor((i + .5) / count, fadeX);
    if (ef <= 0.01) continue;
    final value = level(i);
    final h = math
        .max(width, (value * (size.height - 2)).clamp(width, size.height))
        .toDouble();
    final x = (i + .5) * step - width / 2;
    final rect = Rect.fromLTWH(x, size.height - h, width, h);
    final rrect = RRect.fromRectAndRadius(rect, radius);
    if (value <= .02) {
      if (fadeX > 0) {
        track.color = edge.withValues(alpha: .42 * opacity * ef);
      }
      canvas.drawRRect(rrect, track);
      continue;
    }
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          accent.withValues(alpha: .28 * opacity * ef),
          accent.withValues(alpha: .92 * opacity * ef),
          topColor.withValues(alpha: .88 * opacity * ef),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }
}

void _paintNeedles(
  Canvas canvas,
  Size size,
  double Function(int i) level,
  int count,
  double step,
  Color accent,
  Paint idle, {
  required bool ambient,
  double? baseline,
  double? reach,
  double reflectMax = 0,
  double opacity = 1.0,
  double fadeX = 0.0,
}) {
  final floor = baseline ?? (size.height - 1);
  final span = reach ?? math.max(1.0, size.height - 2);
  final width = (step * .16).clamp(1.0, 2.2);
  final shaftAlpha = (ambient ? .72 : .95) * opacity;
  final capColor = Color.lerp(accent, Colors.white, .62)!;
  final capAlpha = (ambient ? .88 : 1.0) * opacity;
  final reflectAlpha = .28 * opacity;
  final shaft = Paint()
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..color = accent.withValues(alpha: shaftAlpha);
  final cap = Paint()..color = capColor.withValues(alpha: capAlpha);
  final reflect = Paint()
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..color = accent.withValues(alpha: reflectAlpha);
  for (var i = 0; i < count; i++) {
    final ef = _edgeFadeFactor((i + .5) / count, fadeX);
    if (ef <= 0.01) continue;
    final value = level(i);
    final x = (i + .5) * step;
    if (value <= .02) {
      if (!ambient) {
        canvas.drawLine(Offset(x, floor), Offset(x, floor - 2.5), idle);
      }
      continue;
    }
    if (fadeX > 0) {
      shaft.color = accent.withValues(alpha: shaftAlpha * ef);
      cap.color = capColor.withValues(alpha: capAlpha * ef);
      reflect.color = accent.withValues(alpha: reflectAlpha * ef);
    }
    final h = (value * span).clamp(3.0, span);
    canvas.drawLine(Offset(x, floor), Offset(x, floor - h), shaft);
    canvas.drawCircle(Offset(x, floor - h), width * 1.45, cap);
    if (ambient && reflectMax > 2) {
      final rh = (h * .3).clamp(2.0, reflectMax);
      canvas.drawLine(
        Offset(x, floor + 2),
        Offset(x, floor + 2 + rh),
        reflect,
      );
    }
  }
}

void _paintDots(
  Canvas canvas,
  Size size,
  double Function(int i) level,
  int count,
  double step,
  Paint lit,
  Paint dim, {
  required bool ambient,
  double? baseline,
  double? reach,
  double fadeX = 0.0,
}) {
  final floor = baseline ?? size.height;
  final span = reach ?? size.height;
  final rows = (span / math.max(7.0, step * .9)).floor().clamp(3, 8);
  final cell = span / rows;
  final radius = math.min(step * .2, cell * .32).clamp(1.05, 4.2);
  final litRowsList = List<int>.generate(count, (i) => (level(i) * rows).ceil(),
      growable: false);
  // Two-pass batching: Pass 1 dim/ghost dots, Pass 2 lit dots.
  for (var i = 0; i < count; i++) {
    final ef = _edgeFadeFactor((i + .5) / count, fadeX);
    if (ef <= 0.01) continue;
    final litRows = litRowsList[i];
    final x = (i + .5) * step;
    if (fadeX > 0) dim.color = dim.color.withValues(alpha: dim.color.a * ef);
    if (!ambient) {
      for (var j = litRows; j < rows; j++) {
        canvas.drawCircle(Offset(x, floor - (j + .5) * cell), radius, dim);
      }
    } else if (litRows > 0) {
      final ghosts = math.min(2, litRows);
      for (var j = 0; j < ghosts; j++) {
        canvas.drawCircle(Offset(x, floor + (j + .7) * cell), radius * .8, dim);
      }
    }
  }
  for (var i = 0; i < count; i++) {
    final ef = _edgeFadeFactor((i + .5) / count, fadeX);
    if (ef <= 0.01) continue;
    final litRows = litRowsList[i];
    if (litRows <= 0) continue;
    if (fadeX > 0) lit.color = Colors.white.withValues(alpha: ef);
    final x = (i + .5) * step;
    for (var j = 0; j < litRows && j < rows; j++) {
      canvas.drawCircle(Offset(x, floor - (j + .5) * cell), radius, lit);
    }
  }
}

void _paintRibbon(
  Canvas canvas,
  Size size,
  List<double> levels,
  int count,
  Color accent, {
  required double baseline,
  required double reach,
  bool ambient = false,
  double opacity = 1.0,
  double fadeX = 0.0,
}) {
  final outer =
      _bandPoints(size, levels, count, baseline: baseline, reach: reach);
  final inner = _bandPoints(size, levels, count,
      baseline: baseline, reach: reach, scale: .46);
  final band = Path()..moveTo(outer.first.dx, outer.first.dy);
  for (final point in outer.skip(1)) {
    band.lineTo(point.dx, point.dy);
  }
  for (final point in inner.reversed) {
    band.lineTo(point.dx, point.dy);
  }
  band.close();
  final bounds = Offset.zero & size;
  final fillAlpha = (ambient ? .22 : .16) * opacity;
  final fillPaint = Paint();
  if (fadeX > 0) {
    fillPaint.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: fillAlpha),
        accent.withValues(alpha: fillAlpha),
        accent.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    fillPaint.color = accent.withValues(alpha: fillAlpha);
  }
  canvas.drawPath(band, fillPaint);
  final outerColor = Color.lerp(accent, Colors.white, .35)!;
  final outerAlpha = (ambient ? .78 : .92) * opacity;
  final stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = ambient ? 1.7 : 1.45;
  if (fadeX > 0) {
    stroke.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        outerColor.withValues(alpha: 0),
        outerColor.withValues(alpha: outerAlpha),
        outerColor.withValues(alpha: outerAlpha),
        outerColor.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    stroke.color = outerColor.withValues(alpha: outerAlpha);
  }
  canvas.drawPath(_smoothThrough(outer), stroke);
  final innerAlpha = (ambient ? .42 : .55) * opacity;
  stroke.strokeWidth = 1.05;
  if (fadeX > 0) {
    stroke.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: innerAlpha),
        accent.withValues(alpha: innerAlpha),
        accent.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    stroke.color = accent.withValues(alpha: innerAlpha);
  }
  canvas.drawPath(_smoothThrough(inner), stroke);
}

void _paintWave(
  Canvas canvas,
  Size size,
  List<double> levels,
  int count,
  Color accent, {
  bool ambient = false,
  double opacity = 1.0,
  double fadeX = 0.0,
}) {
  final center = size.height / 2;
  final amp = math.max(4.0, center - 3);
  final upper = _bandPoints(size, levels, count, baseline: center, reach: amp);
  final lower = [
    for (final point in upper) Offset(point.dx, center + (center - point.dy)),
  ];
  final band = Path()..moveTo(upper.first.dx, upper.first.dy);
  for (final point in upper.skip(1)) {
    band.lineTo(point.dx, point.dy);
  }
  for (final point in lower.reversed) {
    band.lineTo(point.dx, point.dy);
  }
  band.close();
  final bounds = Offset.zero & size;
  final fillAlpha = (ambient ? .2 : .15) * opacity;
  final fillPaint = Paint();
  if (fadeX > 0) {
    fillPaint.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: fillAlpha),
        accent.withValues(alpha: fillAlpha),
        accent.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    fillPaint.color = accent.withValues(alpha: fillAlpha);
  }
  canvas.drawPath(band, fillPaint);
  canvas.drawLine(
    Offset(0, center),
    Offset(size.width, center),
    Paint()
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: (ambient ? .22 : .28) * opacity),
  );
  final upperColor = Color.lerp(accent, Colors.white, .4)!;
  final upperAlpha = (ambient ? .82 : .94) * opacity;
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 1.6;
  if (fadeX > 0) {
    edge.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        upperColor.withValues(alpha: 0),
        upperColor.withValues(alpha: upperAlpha),
        upperColor.withValues(alpha: upperAlpha),
        upperColor.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    edge.color = upperColor.withValues(alpha: upperAlpha);
  }
  canvas.drawPath(_smoothThrough(upper), edge);
  final lowerAlpha = (ambient ? .36 : .5) * opacity;
  if (fadeX > 0) {
    edge.shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0, fadeX, 1 - fadeX, 1],
      colors: [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: lowerAlpha),
        accent.withValues(alpha: lowerAlpha),
        accent.withValues(alpha: 0),
      ],
    ).createShader(bounds);
  } else {
    edge.color = accent.withValues(alpha: lowerAlpha);
  }
  canvas.drawPath(_smoothThrough(lower), edge);
}

/// A labelled settings swatch, deliberately static and permission-free.
class SpectrumStylePreview extends StatelessWidget {
  final String style;
  final Color accent, edge;
  const SpectrumStylePreview(
      {super.key,
      required this.style,
      required this.accent,
      required this.edge});
  @override
  Widget build(BuildContext context) => CustomPaint(
      painter: _PreviewPainter(style, accent, edge), size: const Size(200, 38));
}

class _PreviewPainter extends CustomPainter {
  final String style;
  final Color accent, edge;
  _PreviewPainter(this.style, this.accent, this.edge);
  static const levels = [
    .18,
    .26,
    .43,
    .7,
    .89,
    .63,
    .38,
    .55,
    .78,
    .96,
    .68,
    .44,
    .25,
    .41,
    .62,
    .84,
    .7,
    .43,
    .32,
    .53,
    .76,
    .57,
    .31,
    .17
  ];
  @override
  void paint(Canvas canvas, Size size) => paintSpectrum(canvas, size,
      levels: levels, accent: accent, edge: edge, style: style);
  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.style != style || old.accent != accent || old.edge != edge;
}
