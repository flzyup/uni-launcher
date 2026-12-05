import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/launcher_theme.dart';

/// 封面模糊底：把当前曲目的封面放大、模糊、压暗，铺满父容器。
///
/// 参照的是主流播放器那套「封面即背景」的观感：同一张图 cover 裁切 → 高斯模糊
/// → 压暗 + 暗角，内容压在上面还能保住对比度。
///
/// ## 为什么不用 BackdropFilter
///
/// `BackdropFilter` 每帧都要采样后面的整块场景，820A 上滚一下就能看出掉帧。
/// 这里的背景是**静态图片**，`ImageFiltered` 只光栅化一次，封面不变就不重绘。
///
/// ## 三个必须守住的约束
///
/// 1. **整层包 RepaintBoundary**：进度条每 100ms 刷新一次，不隔离的话会拖着
///    整块模糊一起重绘。
/// 2. **放大 1.22 再模糊**：blur 会让边缘半透明，不放大四周会露出底色。
/// 3. **解码只做一次**：按 base64 串缓存一份 bytes，同一首歌反复挂载不重复解；
///    背景用 `cacheWidth` 降到 360，反正要模糊，纹理越小越省。
class ArtworkBackdrop extends StatelessWidget {
  final Map<String, dynamic> media;
  final bool demo;
  final Widget child;

  /// 模糊半径（逻辑像素）。再小能认出人像、抢文字；再大就只剩色块。
  static const double sigma = 90;

  /// 背景纹理的最大宽度：模糊层不需要原图分辨率。
  static const int _textureWidth = 360;

  static String _cachedKey = '';
  static Uint8List? _cachedBytes;

  const ArtworkBackdrop(
      {super.key, required this.media, required this.demo, required this.child});

  static Uint8List? _decode(String value) {
    if (value == _cachedKey) return _cachedBytes;
    _cachedKey = value;
    _cachedBytes = null;
    if (value.isEmpty || value.length >= 1000000) return null;
    try {
      _cachedBytes = base64Decode(value);
    } catch (_) {
      _cachedBytes = null;
    }
    return _cachedBytes;
  }

  Widget _image() {
    final value =
        !demo && media['artwork'] is String ? media['artwork'] as String : '';
    final bytes = _decode(value);
    if (bytes == null || bytes.isEmpty) {
      return Image.asset('assets/art/cover-default.png',
          fit: BoxFit.cover,
          cacheWidth: _textureWidth,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low);
    }
    return Image.memory(bytes,
        fit: BoxFit.cover,
        cacheWidth: _textureWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final dark = s.dark;
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
          child: ClipRect(
              child: Transform.scale(
                  scale: 1.22,
                  child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                          sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
                      child: _image())))),
      // 压暗：暗夜 58% 黑。浅色反过来用白纱，但只压到 45%——再高封面就被洗成
      // 一块灰布，深色字虽然还能读，整页却看不出是「这首歌的封面」。
      IgnorePointer(
          child: DecoratedBox(
              decoration: BoxDecoration(
                  color: (dark ? Colors.black : Colors.white)
                      .withValues(alpha: dark ? .58 : .45)))),
      // 暗角：把视线收到中间，同时保住四周文字的对比度。
      IgnorePointer(
          child: DecoratedBox(
              decoration: BoxDecoration(
                  gradient: RadialGradient(
                      center: Alignment.center,
                      radius: .95,
                      colors: [
                        (dark ? Colors.black : Colors.white)
                            .withValues(alpha: 0),
                        (dark ? Colors.black : Colors.white)
                            .withValues(alpha: dark ? .34 : .22)
                      ],
                      stops: const [.42, 1])))),
      child,
    ]);
  }
}
