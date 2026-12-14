import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'glass_surface.dart';
import '../l10n/uni_l10n.dart';

/// 设计稿 `.blk`：分组块。
///
/// ```css
/// .blk{border:1px solid rgba(ink,.07);border-radius:18px;padding:12px 17px 14px;
///      background:rgba(ink,.02);margin-bottom:11.67px}
/// .blk .bt{font-size:19px;font-weight:500}
/// .blk .bn{font-size:12.5px;color:rgba(ink,.4);margin-top:3px;margin-bottom:10px}
/// ```
///
/// 两处容易写错、之前就写错了：
/// 1. **说明在标题正下方**（12.5 号、白 40%），不是右对齐挂在标题旁边；
///    `trailing` 才是标题行右端那一小块（「已安装 3 套」「查看全部 24」）。
/// 2. 暗夜的面是**平的 2% 白**，没有玻璃高光、没有外投影——那是桌面卡片的
///    画法，设置页的块一直比稿子「厚」就是这里来的。
class SettingBlock extends StatelessWidget {
  /// 可以为空：f13 的第二、三块在设计稿里只有内容、没有标题行。
  final String? title;
  final String? note;
  final Widget? trailing;
  final Widget child;

  /// 设计稿里被单独收紧过的块（f9「外观与壁纸」、f38「仪表投屏」）用它：
  /// 内边距默认 10/11，标题与内容的间距也从 10 收到 8。
  ///
  /// 这两页都是「一屏必须放完」的长表单——多出来的两三个像素不会被人看见，
  /// 但十来个块各让 2px，就是底部能少切掉一整行说明。
  final bool dense;
  final bool expandChild;
  final EdgeInsetsGeometry? padding;
  const SettingBlock(
      {super.key,
      this.title,
      this.note,
      this.trailing,
      required this.child,
      this.dense = false,
      this.expandChild = false,
      this.padding});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: expandChild ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (title != null)
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                  child: Text(l10n(title!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.dz(19),
                          fontWeight: FontWeight.w500))),
              if (trailing != null) trailing!
            ]),
          if (note != null)
            Padding(
                padding: EdgeInsets.only(top: Design.dz(3)),
                child: Text(l10n(note!),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: Design.dz(12.5), color: s.muted))),
          if (title != null) SizedBox(height: Design.dz(dense ? 8 : 10)),
          if (expandChild) Expanded(child: child) else child
        ]);
    final pad = padding ??
        EdgeInsets.fromLTRB(Design.dz(17), Design.dz(dense ? 10 : 12),
            Design.dz(17), Design.dz(dense ? 11 : 14));
    if (!s.nocturne) {
      // 经典/玻璃皮肤沿用玻璃材质：这两套没有「平面块」的设定，
      // 换掉会让原来的层次塌掉。
      return GlassSurface(padding: pad, child: body);
    }
    final lightNocturne = !s.dark;
    return DecoratedBox(
        decoration: BoxDecoration(
            color: lightNocturne
                ? (s.wallpaperBacked
                    ? Colors.white.withValues(alpha: .72)
                    : s.text.withValues(alpha: .04))
                : s.text.withValues(alpha: .042),
            borderRadius: BorderRadius.circular(s.radius),
            border: Border.all(
                color: lightNocturne
                    ? const Color(0x140F1E30)
                    : s.text.withValues(alpha: .09))),
        child: Padding(padding: pad, child: body));
  }
}

/// 设置页通用细分割线：更细且左右两端渐隐消失，弱化跨行突兀感。
class SettingsDivider extends StatelessWidget {
  final EdgeInsetsGeometry margin;
  const SettingsDivider({super.key, this.margin = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final peakAlpha = s.nocturne ? .09 : (s.liquidGlass ? .42 : .55);
    final midAlpha = peakAlpha * .42;
    final baseColor = s.nocturne ? s.text : s.edge;
    final peak = baseColor.withValues(alpha: peakAlpha);
    final mid = baseColor.withValues(alpha: midAlpha);
    final transparent = baseColor.withValues(alpha: 0);
    return Padding(
      padding: margin,
      child: SizedBox(
        height: 0.75,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [transparent, mid, peak, mid, transparent],
              stops: const [0.0, 0.16, 0.5, 0.84, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}

/// 主题配色与氛围灯共用的色卡示例：无勾号，三套皮肤各自呈现对应质感。
class ThemeColorSwatch extends StatelessWidget {
  final Color accent;
  final double size;
  final Color? dotTop;
  final Color? dotBottom;
  final List<Color>? sweepColors;
  final Widget? child;

  const ThemeColorSwatch({
    super.key,
    required this.accent,
    this.size = 38,
    this.dotTop,
    this.dotBottom,
    this.sweepColors,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final dim = Design.dz(size);
    final corner = s.nocturne
        ? Design.dz(size * (13 / 38))
        : (s.controlRadius * .72).clamp(0.0, Design.dz(size * (13 / 38)));
    final radius = BorderRadius.circular(corner);
    final isSweep = sweepColors != null && sweepColors!.isNotEmpty;

    final BoxDecoration deco;
    if (s.nocturne) {
      final top = dotTop ?? Color.lerp(accent, Colors.white, .24)!;
      final mid = accent;
      final bottom = dotBottom ?? Color.lerp(accent, Colors.black, .20)!;
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: s.text.withValues(alpha: .14)),
          boxShadow: [
            BoxShadow(
                color: accent.withValues(alpha: s.dark ? .38 : .24),
                offset: Offset(0, Design.dz(5)),
                blurRadius: Design.dz(14),
                spreadRadius: -Design.dz(4))
          ],
          gradient: isSweep
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: sweepColors!)
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .55, 1],
                  colors: [top, mid, bottom]));
    } else if (s.liquidGlass) {
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(
              color: Colors.white.withValues(alpha: s.dark ? .46 : .78),
              width: 1.2),
          boxShadow: [
            BoxShadow(
                color: accent.withValues(alpha: s.dark ? .34 : .24),
                offset: Offset(0, Design.dz(4)),
                blurRadius: Design.dz(11),
                spreadRadius: -Design.dz(3))
          ],
          gradient: isSweep
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: sweepColors!)
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(accent, Colors.white, .28)!
                        .withValues(alpha: .94),
                    accent.withValues(alpha: .86),
                  ]));
    } else {
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(
              color: s.dark
                  ? Colors.white.withValues(alpha: .18)
                  : Colors.black.withValues(alpha: .10)),
          gradient: isSweep
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: sweepColors!)
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(accent, Colors.white, .18)!,
                    accent,
                  ]));
    }

    return Container(
      width: dim,
      height: dim,
      decoration: deco,
      child: ClipRRect(
          borderRadius: radius,
          child: Stack(children: [
            if (s.nocturne)
              Positioned(
                  left: Design.dz(3),
                  right: Design.dz(3),
                  top: Design.dz(2),
                  height: dim * .45,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.vertical(
                              top: Radius.circular(Design.dz(12)),
                              bottom: Radius.circular(Design.dz(10))),
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: .32),
                                Colors.white.withValues(alpha: 0)
                              ]))))
            else if (s.liquidGlass)
              Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: dim * .34,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: .24),
                                Colors.white.withValues(alpha: 0)
                              ])))),
            if (child != null) Center(child: child),
          ])),
    );
  }
}
