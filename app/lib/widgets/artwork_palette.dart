import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'media_artwork.dart';

/// 从当前曲目的封面里取一个「发光色」，供音乐页的封面色晕、投影与底部光溢使用。
///
/// 为什么不再固定用稿子的粉（[fallback]）：那一圈粉是配设计稿那张暗紫封面调的，
/// 换成绿色 / 蓝色 / 灰白的专辑封面时，整块封面像镶了一圈不相干的红灯
/// （用户 2026-11-27 截图指出）。改成跟着封面走；取不到封面（示例模式、原车
/// 没给 artwork、解码失败）才退回设计稿的粉。
///
/// 取色只做一次：解码到 24px、按色相分桶、挑「又鲜艳又不过曝」的那一桶，
/// 结果按 base64 串缓存。同一首曲子切来切去不会重复解码。
class ArtworkPalette {
  ArtworkPalette._();

  /// 设计稿 `.pl-cv::before` 那圈粉。没有封面时的兜底。
  static const Color fallback = Color(0xFFFF5FA8);

  /// 最多缓存多少首的取色结果，超出按插入顺序丢最早的。
  static const int _cacheLimit = 24;

  static final Map<String, Color?> _cache = {};
  static final Map<String, Future<Color?>> _pending = {};

  /// 曲目标识：返回封面原文用于调用方校验，示例模式与无封面返回空串。
  static String tokenFor(Map<String, dynamic> media, bool demo) {
    if (demo) return '';
    final value = media['artwork'];
    if (value is! String || value.length < 64 || value.length > 1000000) {
      return '';
    }
    return value;
  }

  static String _cacheKey(Map<String, dynamic> media, bool demo) {
    final raw = tokenFor(media, demo);
    return raw.isEmpty ? '' : ArtworkStore.fingerprint(raw);
  }

  /// 已算好的颜色；没算过、没封面都返回 null（调用方用 [fallback]）。
  static Color? cached(Map<String, dynamic> media, bool demo) {
    final key = _cacheKey(media, demo);
    return key.isEmpty ? null : _cache[key];
  }

  /// 算一次。并发调用共用同一次解码，重复调用直接命中缓存。
  static Future<Color?> resolve(Map<String, dynamic> media, bool demo) {
    final raw = tokenFor(media, demo);
    if (raw.isEmpty) return Future<Color?>.value();
    final key = ArtworkStore.fingerprint(raw);
    if (_cache.containsKey(key)) {
      return Future<Color?>.value(_cache[key]);
    }
    return _pending[key] ??= _compute(key, raw);
  }

  static Future<Color?> _compute(String token, String raw) async {
    try {
      final bytes = ArtworkStore.decode(raw);
      if (bytes == null) {
        _remember(token, null);
        return null;
      }
      final color = dominantOf(await _decode(bytes));
      _remember(token, color);
      return color;
    } catch (_) {
      // 坏图、解码失败：记住「没有颜色」，别每帧重试。
      _remember(token, null);
      return null;
    } finally {
      _pending.remove(token);
    }
  }

  static void _remember(String token, Color? color) {
    _cache[token] = color;
    while (_cache.length > _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<Uint8List> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 24);
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) throw StateError('artwork has no pixels');
        return data.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  /// 主色：按色相 15° 一桶，权重看「鲜艳度 × 亮度是否居中」。
  ///
  /// 纯黑、纯白、大面积灰底都不投票（否则深色封面的平均色永远是灰）；
  /// 某一桶占比不到 12% 认为「这张图没有主色」，交给兜底粉。
  @visibleForTesting
  static Color? dominantOf(Uint8List rgba) {
    const buckets = 24;
    final weight = List<double>.filled(buckets, 0);
    final sumR = List<double>.filled(buckets, 0);
    final sumG = List<double>.filled(buckets, 0);
    final sumB = List<double>.filled(buckets, 0);
    var total = 0.0;
    var pixels = 0;
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      if (rgba[i + 3] < 160) continue;
      final hsv = HSVColor.fromColor(
          Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]));
      final v = hsv.value;
      if (v < .16) continue; // 近黑不投票
      if (v > .94 && hsv.saturation < .30) continue; // 近白不投票
      pixels++;
      // 鲜艳优先；过暗的像素降权，免得深色封面的平均色永远发灰。
      final w = math.pow(hsv.saturation, 1.3) * (v >= .3 ? 1.0 : v / .3);
      if (w <= 0) continue;
      final index = (hsv.hue / (360 / buckets)).floor().clamp(0, buckets - 1);
      weight[index] += w;
      sumR[index] += rgba[i] * w;
      sumG[index] += rgba[i + 1] * w;
      sumB[index] += rgba[i + 2] * w;
      total += w;
    }
    // 黑白 / 银盐封面：色相是噪声（灰的 hue 恒为 0），照搬会变成一圈红边。
    // 彩色像素占比几乎为零时给中性冷白，任何封面都压得住。
    if (pixels == 0 || total < pixels * .02) return const Color(0xFFD7DEE7);
    var best = 0;
    for (var i = 1; i < buckets; i++) {
      if (weight[i] > weight[best]) best = i;
    }
    // 颜色太散（拼贴、彩虹渐变）也不硬挑一个，中性冷白更稳。
    if (weight[best] < total * .12) return const Color(0xFFD7DEE7);
    final w = weight[best];
    final hsv = HSVColor.fromColor(Color.fromARGB(
        255, (sumR[best] / w).round(), (sumG[best] / w).round(), (sumB[best] / w).round()));
    // 黑白 / 银盐封面：色相是噪声（灰的 hue 恒为 0），照搬会变成一圈红边。
    // 给中性冷白，任何封面都压得住。
    if (hsv.saturation < .12) return const Color(0xFFD7DEE7);
    // 归一成「能当光用的高调」：饱和度设下限，否则淡雅封面（灰蓝天、米色）
    // 取出来的光跟背景一个色、肉眼看不见；亮度也抬一档，暗封面才不会自己发黑。
    return HSVColor.fromAHSV(1, hsv.hue, hsv.saturation.clamp(.40, .84),
            hsv.value.clamp(.70, .88))
        .toColor();
  }
}

/// 订阅当前曲目的封面主色，算好之前给 null。
///
/// 音乐页里封面色晕、投影、底部光溢和整页那两团背景光都吃这一个颜色，
/// 所以取色在页面这一层做一次，不要每个部件各解一遍图。
class ArtworkTintBuilder extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final Widget Function(BuildContext context, Color? tint) builder;
  const ArtworkTintBuilder(
      {super.key,
      required this.media,
      required this.demo,
      required this.builder});

  /// 同色相偏 [degrees] 度，用来配第二团光。
  static Color shift(Color color, double degrees) {
    final hsv = HSVColor.fromColor(color);
    return hsv.withHue((hsv.hue + degrees) % 360).toColor();
  }

  @override
  State<ArtworkTintBuilder> createState() => _ArtworkTintBuilderState();
}

class _ArtworkTintBuilderState extends State<ArtworkTintBuilder> {
  Color? _tint;
  String _token = '';

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant ArtworkTintBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final token = ArtworkPalette._cacheKey(widget.media, widget.demo);
    if (token == _token) return;
    _token = token;
    _tint = ArtworkPalette.cached(widget.media, widget.demo);
    if (token.isEmpty || _tint != null) return;
    ArtworkPalette.resolve(widget.media, widget.demo).then((color) {
      if (!mounted || _token != token) return;
      setState(() => _tint = color);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _tint);
}

