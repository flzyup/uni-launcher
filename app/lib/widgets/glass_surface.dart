import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../theme/launcher_theme.dart';
import '../theme/skin_material.dart';
import '../theme/design_tokens.dart';
import '../theme/technical_frame.dart';
import 'choice_button.dart';
import 'liquid_press.dart';
import 'liquid_material.dart';
import 'uni_icon.dart';
import 'border_beam.dart';
import '../l10n/uni_l10n.dart';

/// 把浮层面板的底色抬到至少 98% 不透明。
///
/// 面板底下压着卡片和壁纸，不是纯画布；底色太透时同一行文字在不同位置
/// 会呈现不同对比度（浅色 classic 只有 55% 白），看起来像字重变了。
/// `.98` 与暗夜分支的 `0xFA131619` 同一档；留 2% 只为让壁纸在边缘有一点点
/// 呼吸感，不会让底下的内容重新透出来。
Color _opaque(Color base) => base.a >= .98 ? base : base.withValues(alpha: .98);

enum SurfaceTone { normal, strong, soft }

/// One blur instance per sigma. A new [ui.ImageFilter] on every rebuild makes
/// Adreno 530 drop and reallocate the backdrop texture, which flashes the
/// whole frame whenever a music card or the player rebuilds.
final Map<String, ui.ImageFilter> _sharedBlurs = {};

ui.ImageFilter sharedBlur(double sigma, {ui.TileMode tileMode = ui.TileMode.clamp}) {
  final key = '${sigma.toStringAsFixed(1)}|${tileMode.index}';
  return _sharedBlurs.putIfAbsent(
      key,
      () => ui.ImageFilter.blur(
          sigmaX: sigma, sigmaY: sigma, tileMode: tileMode));
}

class GlassSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? radius;
  final SurfaceTone tone;
  final Color? borderColor;

  /// Nocturne only: bottom glow tint owned by the card type. Leave null for
  /// dialogs and settings blocks — the design gives the glow to desktop cards
  /// alone, everything else stays plain glass.
  final Color? glow;
  final bool shadow;
  final bool dock;
  final bool dockFramed;
  final bool dockBackground;

  /// Nocturne only: the dock's media block. It gets a single flat tint instead
  /// of the card glass (the white gradient plus the 66 px bottom shade would
  /// read as a smudge inside a 72 px capsule), but it must still carry *some*
  /// surface — without it the playback tint floats on pure black and reads as
  /// a loose rectangle, and the block's corners no longer answer the radius
  /// setting the way the classic theme's do.
  final bool flat;

  /// Nocturne only: floating panel (dialog sheet) rather than a desktop card.
  /// Panels need an opaque base — desktop cards sit on the near-black canvas,
  /// panels sit on other cards and would otherwise show them through.
  final bool sheet;

  /// Nocturne only: a full-screen page surface («全部应用» 这类铺满的页面)。
  ///
  /// 它和 [sheet] 是两件事：弹层压在别的**卡片**上，必须给实底；整页压在
  /// **桌面**上，给实底就等于把桌面整片盖住 —— 暗夜原来就是这么被做成一块
  /// 灰板的。这里只留一层薄雾 + 一次全屏高斯，桌面还认得出，字也压得住。
  final bool page;

  /// 关掉后不再用 [BackdropFilter] 采样背后的画面，只留静态玻璃底。
  ///
  /// 音乐卡和音乐铺满页的频谱叠在这块玻璃上、每秒重绘约 20 次。负一屏的频谱
  /// 画在壁纸上、不压着实时模糊，所以不闪；同一条频谱一旦和 BackdropFilter
  /// 的范围重叠，Adreno 530 就会把整屏背景重新采样，看起来是闪屏。
  final bool sampleBackdrop;

  /// 桌面卡片（主页那几页的卡）才为 true。
  ///
  /// 卡底压暗带**只属于桌面卡片**：设计稿里它是 `.card` 的装饰，设置面板、
  /// 弹窗、列表块（`.blk`）上都没有。默认 false，所以所有面板/弹窗/设置块
  /// 自动干净，只有卡片渲染处显式打开。
  final bool card;
  const GlassSurface(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(22),
      this.radius,
      this.tone = SurfaceTone.normal,
      this.borderColor,
      this.glow,
      this.shadow = true,
      this.dock = false,
      this.dockFramed = false,
      this.dockBackground = false,
      this.flat = false,
      this.sheet = false,
      this.page = false,
      this.card = false,
      this.sampleBackdrop = true});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final shape = s.zeroEdge
        ? BorderRadius.zero
        : BorderRadius.circular(radius ?? s.radius);
    final m = s.material;
    final effectiveRadius = s.zeroEdge ? 0.0 : (radius ?? s.radius);
    final body = Material(
        key: const ValueKey('glass-surface-body'),
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child));

    // 未开启「底栏背景」时底栏不铺自己的色板，背景直接留给壁纸；
    // 开启后按当前主题样式铺一层半透玻璃底色，确保壁纸仍能透过显现。
    // 零界即使不铺底，铺满档仍留一条顶部分界线。
    if (dock && !dockBackground) {
      if (s.zeroEdge && s.zeroEdgeHairline) {
        return DecoratedBox(
            decoration: BoxDecoration(
                border: dockFramed
                    ? Border.all(color: s.edge)
                    : Border(top: BorderSide(color: s.edge))),
            child: body);
      }
      return body;
    }

    if (s.zeroEdge) return _zeroEdge(s, body);
    if (s.nocturne) return _nocturne(s, shape, body);
    if (s.liquidGlass) return _liquid(s, shape, body);
    final color = dock && s.technicalFrame
        ? s.dock
        : (flat && !s.technicalFrame
            ? m.capsule
            : (sheet
                ? (s.dark
                    ? _opaque(switch (tone) {
                        SurfaceTone.normal => s.surface,
                        SurfaceTone.strong => s.strong,
                        SurfaceTone.soft => s.soft,
                      })
                    : (switch (tone) {
                        SurfaceTone.normal => s.surface,
                        SurfaceTone.strong => s.strong,
                        SurfaceTone.soft => s.soft,
                      }).withValues(alpha: s.samplesBackdrop ? .90 : .95))
                : switch (tone) {
                    SurfaceTone.normal => s.surface,
                    SurfaceTone.strong => s.strong,
                    SurfaceTone.soft => s.soft,
                  }));
    final bool classicCardOrDock = !s.technicalFrame && (card || dock) && !flat;
    final Gradient? classicGradient = classicCardOrDock
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dock
                ? (s.dark
                    ? const [Color(0x8516212E), Color(0x720C131D)]
                    : const [Color(0x8CF6FAFE), Color(0x78E8F0F8)])
                : s.dark
                    ? [
                        Color.alphaBlend(
                            Colors.white.withValues(alpha: .055), color),
                        Color.alphaBlend(
                            Colors.black.withValues(alpha: .12), color),
                      ]
                    : [
                        Color.alphaBlend(
                            Colors.white.withValues(alpha: .36), color),
                        color,
                      ])
        : null;
    final bgBox = DecoratedBox(
        decoration: BoxDecoration(
            color: classicGradient == null ? color : null,
            gradient: s.technicalFrame && s.glass
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                        Color.alphaBlend(
                            Colors.white.withValues(alpha: s.dark ? .035 : .22),
                            color),
                        color
                      ])
                : classicGradient,
            borderRadius: shape,
            border: s.technicalFrame
                ? (dock && !dockFramed
                    ? Border(top: BorderSide(color: s.edge))
                    : null)
                : (dock && !dockFramed
                    ? Border(top: BorderSide(color: borderColor ?? s.edge))
                    : Border.all(
                        color: borderColor ??
                            (flat && !s.technicalFrame ? m.capsuleEdge : s.edge),
                        width: borderColor != null ? 1.5 : 1))));
    // 卡底压暗带：锁在材质表里，三套皮肤各取各的值。
    // classic 浅底给 0（压暗会变脏），所以这里不能写死颜色。
    final decorated = !card
        ? bgBox
        : ClipRRect(
            borderRadius: shape,
            child: Stack(fit: StackFit.passthrough, children: [
              bgBox,
              if (kCardBottomShade && m.cardShade > 0)
                Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: Design.dz(66),
                    child: IgnorePointer(
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                          const Color(0x00000000),
                          Colors.black.withValues(alpha: m.cardShade)
                        ]))))),
            ]));
    final framedBg = s.technicalFrame && (!dock || dockFramed)
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
                shape: TechnicalFrameBorder(
                    radius: radius ?? s.radius,
                    cornerLength: Design.px(18),
                    side: BorderSide(
                        color: borderColor == null
                            ? s.edge
                            : Color.lerp(s.edge, borderColor, .24)!),
                    cornerColor: borderColor ?? s.corner)),
            child: decorated)
        : decorated;
    // 背景模糊和前景各裁一次。频谱在前景里 20Hz 重绘，若和 BackdropFilter
    // 挤在同一个 Clip 里，Adreno 530 会把整屏背景重新采样，看起来就是闪屏。
    // 实时玻璃默认降级：不创建正在采样的模糊层。频谱重绘因此不会
    // 让 Adreno 530 把整屏背景重新采一遍。
    final backdrop = s.samplesBackdrop && sampleBackdrop
        ? BackdropFilter.grouped(
            key: const ValueKey('glass-filter'),
            filter: sharedBlur(10),
            child: framedBg)
        : framedBg;
    Widget clipOf(Widget child) => effectiveRadius > 0
        ? ClipRRect(borderRadius: shape, child: child)
        : (s.liveBlur ? ClipRect(child: child) : child);
    final stack = Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(child: IgnorePointer(child: clipOf(backdrop))),
      clipOf(RepaintBoundary(child: body)),
    ]);
    final clipped = stack;
    return DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: shape,
            // A wide Gaussian is the single most expensive thing a card puts on
            // the raster pass here (Adreno 530 measured ~5-7ms per page). The
            // softer look is preserved at a third of the blur area.
            boxShadow: shadow
                ? [
                    BoxShadow(
                        color: s.shadow,
                        offset: Offset(0, Design.px(s.technicalFrame ? 5 : 10)),
                        blurRadius: Design.px(s.technicalFrame ? 12 : 20))
                  ]
                : null),
        child: clipped);
  }

  /// 零界色块：直角、静止时无投影。分界线打开时卡片只画右、下两条 1px，
  /// 相邻块拼成一条共用缝；弹层和编辑描边仍四边都在，避免内容糊成一片。
  Widget _zeroEdge(SurfaceStyle s, Widget body) {
    final toneColor = switch (tone) {
      SurfaceTone.normal => s.surface,
      SurfaceTone.strong => s.strong,
      SurfaceTone.soft => s.soft,
    };
    var fill = flat ? s.material.capsule : toneColor;
    if (sheet || page) {
      // 弹层和整页至少 0.97，背后的字不能透上来。
      if (fill.a < .97) fill = fill.withValues(alpha: .97);
    } else if (dock && s.glass) {
      // 卡片停在 68%–78%。底栏再透一档，亮壁纸才还能被认出来。
      fill = (s.dark ? const Color(0xFF141820) : const Color(0xFFF7F9FC))
          .withValues(alpha: .50);
    }
    return DecoratedBox(
        decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.zero,
            border: _zeroEdgeBorder(s)),
        child: body);
  }

  Border? _zeroEdgeBorder(SurfaceStyle s) {
    if (borderColor != null || sheet || page) {
      return Border.all(
          color: borderColor ?? s.edge, width: borderColor != null ? 1.5 : 1);
    }
    if (flat) {
      return s.zeroEdgeHairline
          ? Border.all(color: s.material.capsuleEdge)
          : null;
    }
    if (!s.zeroEdgeHairline) return null;
    if (dock && !dockFramed) return Border(top: BorderSide(color: s.edge));
    if (dock) return Border.all(color: s.edge);
    return Border(
        right: BorderSide(color: s.edge), bottom: BorderSide(color: s.edge));
  }

  Widget _liquid(SurfaceStyle s, BorderRadius shape, Widget body) {
    // 底栏内的空调与音乐胶囊（tone == soft 且非顶层浮层/卡片）采用内嵌胶囊光学层，
    // 拥有清晰的磨砂底纹与顶光折射边；其余面板与菜单保持 Regular 玻璃材质。
    final innerCapsule = tone == SurfaceTone.soft && !sheet && !dock && !card;
    return LiquidMaterial(
        radius: shape,
        dock: dock,
        sheet: !innerCapsule && !dock && (sheet || !card),
        content: card,
        shadow: shadow,
        sampleBackdrop: sampleBackdrop,
        child: body);
  }

  /// 整页玻璃：压在**桌面**上的一整张（「全部应用」这类铺满的页面）。
  ///
  /// 和 [_nocturne] 里的 sheet 分支正相反：弹层要给 98% 实底是因为底下还有
  /// 卡片会透上来，整页要是给实底，桌面就被整片盖住 —— 之前这块传的是
  /// `sheet: true`，加上 route 又是 opaque，桌面上看到的就只剩一块灰板。
  ///
  /// 质感沿用设置页那两栏（`_SettingsNav` / `_SettingsMain`）的做法：一层
  /// 半透明底 + 细描边，**不模糊、不渐变、不投影**。区别只有浓度——整页要
  /// 比那两栏再实一档，理由见 `Nocturne.pageOnPhoto`。
  Widget _nocturnePage(SurfaceStyle s, BorderRadius shape, Widget body) {
    final light = !s.dark;
    final fill = light
        ? Nocturne.pageLight
        : (s.wallpaperBacked ? Nocturne.pageOnPhoto : Nocturne.pageFlat);
    // 浅色这层到 91% 白，白描边会整条消失，改用深墨细线：边界清楚，玻璃才
    // 像「一张浮起来的片」而不是糊在壁纸上的一团。
    final edge = borderColor ??
        (light ? s.text.withValues(alpha: .12) : s.text.withValues(alpha: .08));
    return DecoratedBox(
        decoration: BoxDecoration(
            color: fill, borderRadius: shape, border: Border.all(color: edge)),
        child: ClipRRect(borderRadius: shape, child: body));
  }

  /// Nocturne surface: a hairline white-alpha gradient over the near-black
  /// canvas, an optional bottom glow, and no blur at all (the design is built
  /// for the 820A GPU — no backdrop-filter, no floating lights).
  Widget _nocturne(SurfaceStyle s, BorderRadius shape, Widget body) {
    if (page) return _nocturnePage(s, shape, body);
    if (flat) {
      // 底栏音乐块：只给一层平整的淡底和细边，不叠玻璃高光与底部压暗
      // （那两样铺在 72 高的胶囊里会糊成一块黑）。底色是必须的——没有它，
      // 播放进度染在近黑画布上就只剩一根孤立的色块，四角也不随圆角走。
      return ClipRRect(
          borderRadius: shape,
          child: Stack(fit: StackFit.passthrough, children: [
            Positioned.fill(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        // 深色：完全透明 = 和底栏外壳同一块底，不再多叠一层。
                        // 外壳本身是 95% 半透的渐变，音乐块再叠任何一个固定色
                        // 都会在渐变上多出一个色阶（5% 白 = +5 灰阶，肉眼刚好
                        // 能看出边界）。透明之后两者是同一片面，只剩这圈描边
                        // 勾出「这是一块可按的控件」。
                        // 浅色：和外壳同档的淡白，描边墨线。
                        color: !s.dark
                            ? const Color(0xDCF5FAFE)
                            : const Color(0xB811161C),
                        borderRadius: shape,
                        border: Border.all(
                            color: !s.dark
                                ? const Color(0x28102030)
                                : const Color(0x24FFFFFF))))),
            body,
          ]));
    }
    final isCard = !dock && !sheet;
    // 卡片和浮层面板共用同一套玻璃，区别只有两处：面板背后是内容而不是
    // 纯黑画布，所以必须给一个实底，否则会透出底下的卡片；光晕也要收敛，
    // 同样强度的椭圆铺在整块面板上会糊成一片色雾。
    final glass = isCard || sheet;
    // 浅色暗夜：表面一律「白 + alpha」，不出现任何黑色。
    final lightNocturne = s.nocturne && !s.dark;
    final fill = glass
        ? (s.wallpaperBacked
            // 有壁纸：深色是近黑半透底（约 72%），浅色是白玻璃——照片从白里
            // 透上来，而不是被压黑。两套都不加实时模糊：820A 上每页多 5~7ms。
            ? LinearGradient(
                begin: const Alignment(-.2, -.98),
                end: const Alignment(.2, .98),
                stops: const [0, .42, .74, 1],
                // 四档颜色统一在 Nocturne 里定义（黑阶表 / 浅色表）。
                colors: lightNocturne
                    ? Nocturne.cardGlassLight
                    : Nocturne.cardGlass)
            : LinearGradient(
                begin: const Alignment(-.2, -.98),
                end: const Alignment(.2, .98),
                stops: const [0, .42, .74, 1],
                colors: lightNocturne
                    ? const [
                        Color(0x3DFFFFFF),
                        Color(0x26FFFFFF),
                        Color(0x1AFFFFFF),
                        Color(0x2EFFFFFF)
                      ]
                    : const [
                        Color(0x16FFFFFF),
                        Color(0x08FFFFFF),
                        Color(0x04FFFFFF),
                        Color(0x0AFFFFFF)
                      ]))
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: lightNocturne
                // 底栏要和卡片同一个通透度：原来给 95%/88% 白，是整条最实的
                // 一块面，和卡面（约 40% 白）摆在一起像两种材质。
                ? (dock
                    ? Nocturne.dockGlassLight
                    : const [Color(0xF2FFFFFF), Color(0xE0FFFFFF)])
                // 深色底栏：原来是不透明 #1A1E20→#0B0D0E，比卡片深一档，
                // 看上去是一条实心黑条。换成和卡面同档的半透玻璃。
                : (dock
                    ? Nocturne.dockGlass
                    : const [Nocturne.panelDeep, Nocturne.dockPlane]));
    return DecoratedBox(
        decoration: BoxDecoration(
            borderRadius: shape,
            boxShadow: shadow
                ? [
                    // 0 26px 54px -26px rgba(0,0,0,.9) on the design board.
                    //
                    // 降级（AdaptiveQuality 判出来帧预算不够）时收一半：宽高斯是
                    // raster 里最贵的一笔（Adreno 530 上 5-7ms/页），而阴影只是
                    // 让卡片“浮起来”，砍半几乎看不出来，帧却省得出来。
                    BoxShadow(
                        // 有壁纸时：90% 黑 + 54 模糊会变成卡片底下一坨黑（近黑画布上
                        // 本来看不见）。改成更紧、更淡的一圈，只用来「托一下」。
                        color: lightNocturne
                            ? Nocturne.shadowInkLight
                            : (s.wallpaperBacked
                                ? Nocturne.shadowInkOnPhoto
                                : Nocturne.shadowInk),
                        offset: Offset(0, s.wallpaperBacked ? 18 : 26),
                        blurRadius: s.wallpaperBacked
                            ? (s.lowPower ? 20 : 34)
                            : (s.lowPower ? 26 : 54),
                        spreadRadius: s.wallpaperBacked
                            ? (s.lowPower ? -8 : -16)
                            : (s.lowPower ? -13 : -26)),
                  ]
                : null),
        child: ClipRRect(
            borderRadius: shape,
            child: Stack(fit: StackFit.passthrough, children: [
              // 底色和渐变必须分两层：BoxDecoration 里 gradient 一旦存在，
              // color 会被整段忽略，写在一起等于没给底色。
              if (sheet)
                Positioned.fill(
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            // 稿子每个 `.dlg` 的底：
                            // `linear-gradient(168deg,#2C3136,#181B1E)`。
                            // 纯色渐变，不叠模糊也不叠光晕，三个皮肤同一块底。
                            //
                            // 但这块底很实（98%），浅色暗夜如果沿用，白玻璃
                            // 叠在它上面只会调出一块中灰——所有弹层都「跟着
                            // 深色走」，和桌面脱节。所以浅色换成白底，只留
                            // 一点透明度让照片透上来；深色保持原值不变。
                            gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                transform:
                                    GradientRotation(-12 * math.pi / 180),
                                colors: lightNocturne
                                    // 和整页共用一套浓度（见 Nocturne.veilLight）。
                                    ? const [
                                        Nocturne.veilLight,
                                        Nocturne.veilDeep
                                      ]
                                    : const [
                                        Color(0xFA2C3136),
                                        Color(0xFA181B1E)
                                      ]),
                            borderRadius: shape))),
              Positioned.fill(
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          // 浅色暗夜弹层已由上层 veilLight/veilDeep 给出玻璃底，
                          // 不再叠加第二层 cardGlassLight 白渐变（否则合成 95% 泛白）。
                          gradient: sheet && lightNocturne ? null : fill,
                          borderRadius: shape,
                          // 浅色这层已经很实，白描边看不见，换深墨细线。
                          border: dock && !dockFramed
                              ? Border(
                                  top: BorderSide(
                                      color: borderColor ??
                                          (lightNocturne
                                              ? s.text.withValues(alpha: .11)
                                              : s.edge)))
                              : Border.all(
                                  color: borderColor ??
                                      (lightNocturne
                                          ? s.text.withValues(
                                              alpha: sheet ? .14 : .11)
                                          : s.edge))))),
              if (glow != null && glass)
                sheet
                    // 弹层只让光从底部三分之一升起：整块面板做椭圆会糊满。
                    ? Positioned.fill(
                        child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                                heightFactor: .34,
                                widthFactor: 1,
                                child: _glowLayer(glow!, .75, ryScale: 1.15))))
                    : Positioned.fill(child: _glowLayer(glow!, 1)),
              // 浅色暗夜 cardShade = 0，不画这层：透明底上压黑会直接变脏。
              if (card && kCardBottomShade && s.material.cardShade > 0)
                Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: Design.dz(66),
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                          const Color(0x00000000),
                          // 设计稿 .card::after：底部 66px 压到黑 34%。
                          Colors.black.withValues(alpha: s.material.cardShade)
                        ])))),
              if (glass || dock)
                Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 1.4,
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                      const Color(0x00FFFFFF),
                      Colors.white.withValues(alpha: .16),
                      const Color(0x00FFFFFF)
                    ])))),
              if (card && s.dark && s.borderBeam)
                Positioned.fill(
                    child: BorderBeam(
                        radius: shape.topLeft.x,
                        color: glow ?? s.accent,
                        lowPower: s.lowPower)),
              // 频谱、歌词的重绘停在这一层，不把整张卡片的裁剪层带着重画。
              RepaintBoundary(child: body),
            ])));
  }

  /// Bottom glow drawn as a true ellipse: same geometry as the design's
  /// `.card::before` (light centre 28 % below the card, rx 82 % / ry 94 % of
  /// the card, bright plateau to 22 %, fully faded at 76 %).
  ///
  /// [ryScale] 收窄垂直半径：弹层比卡片高得多，同一比例铺开会糊满整个面板。
  Widget _glowLayer(Color glow, double alphaScale, {double ryScale = 1}) =>
      CustomPaint(
          painter: _NocturneGlowPainter(
              alphaScale == 1
                  ? glow
                  : glow.withValues(alpha: glow.a * alphaScale),
              ryScale));
}

class _NocturneGlowPainter extends CustomPainter {
  final Color glow;
  final double ryScale;
  const _NocturneGlowPainter(this.glow, this.ryScale);
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 1.28);
    final rx = size.width * .82, ry = size.height * .94 * ryScale;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(rx, ry);
    // 设计稿 `.glow` 是
    // `radial-gradient(ellipse at center, rgba(acc,.30) 0%, rgba(acc,.11) 22%,
    //  transparent 76%)`：22% 处只剩**峰值的 37%**，不是平顶。
    // 之前这里写成 `[glow, glow, 0]`，把峰值一路铺到 22% 才开始衰减，
    // 卡片下半部就变成一片实色雾——比设计稿重得多。
    final halo = Paint()
      ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          [
            glow,
            glow.withValues(alpha: glow.a * .37),
            glow.withValues(alpha: 0)
          ],
          [0.0, 0.22, 0.76],
          ui.TileMode.clamp);
    canvas.drawCircle(Offset.zero, 1, halo);
    // 设计稿的卡片是 overflow:hidden，光晕不出边；外扩那层「溢光」
    // （1.35 倍再叠 38%）在稿子里根本不存在，只会把颜色加深，已删。
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NocturneGlowPainter oldDelegate) =>
      oldDelegate.glow != glow;
}

class IconAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap, onLongPress;
  final bool active, solid, soft, framed;
  final double size, iconSize;
  final Color? foregroundColor;
  final BorderRadius? borderRadius;
  final Widget? child;
  const IconAction(
      {super.key,
      required this.icon,
      required this.label,
      this.onTap,
      this.onLongPress,
      this.active = false,
      this.framed = true,
      this.solid = false,
      this.soft = false,
      this.size = 48,
      this.iconSize = 24,
      this.borderRadius,
      this.child,
      this.foregroundColor});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context),
        enabled = onTap != null || onLongPress != null;
    final fg = !enabled
        ? s.disabled
        : solid
            ? s.accentText
            : active
                ? (s.liquidGlass ? s.selectedText : s.accent)
                : s.text;
    final effectiveColor = enabled ? (foregroundColor ?? fg) : fg;
    final radius = borderRadius ??
        (framed
            ? BorderRadius.circular(s.controlRadius)
            : BorderRadius.circular(size / 2));
    final showSurface = framed && (solid || soft || (active && enabled));
    final Color materialColor;
    if (!showSurface) {
      materialColor = Colors.transparent;
    } else if (s.liquidGlass) {
      materialColor = solid
          ? (enabled
              ? s.accent.withValues(alpha: s.dark ? .82 : .90)
              : Colors.transparent)
          : active && enabled
              ? s.accent.withValues(alpha: s.selectionTintOpacity)
              : Colors.transparent;
    } else if (s.nocturne) {
      materialColor = solid
          ? Colors.transparent
          : active && enabled
              ? s.accent.withValues(alpha: .12)
              : (soft ? s.text.withValues(alpha: .05) : Colors.transparent);
    } else {
      materialColor = solid
          ? (enabled ? s.accent : s.soft)
          : active && enabled
              ? s.accent.withValues(alpha: .10)
              : (soft ? s.soft : Colors.transparent);
    }
    final overlayBase = solid ? s.accentText : s.accent;
    final ink = Material(
        color: materialColor,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            onLongPress: onLongPress,
            highlightColor: overlayBase.withValues(alpha: .24),
            hoverColor: overlayBase.withValues(alpha: .08),
            focusColor: overlayBase.withValues(alpha: .16),
            splashColor: overlayBase.withValues(alpha: .16),
            overlayColor: WidgetStateProperty.resolveWith<Color>((states) =>
                overlayBase.withValues(
                    alpha: states.contains(WidgetState.pressed) ? .24 : .08)),
            child: Center(
                child: child ??
                    DesignIcon(icon, size: iconSize, color: effectiveColor))));
    Widget body = ink;
    if (showSurface && s.liquidGlass) {
      final decorated = active && enabled && !solid
          ? DecoratedBox(
              decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                      color: s.accent.withValues(alpha: s.dark ? .70 : .64),
                      width: 1.15)),
              child: ink)
          : ink;
      body = LiquidMaterial(radius: radius, shadow: false, child: decorated);
    } else if (showSurface && s.nocturne) {
      body = DecoratedBox(
          decoration: BoxDecoration(
              gradient: solid && enabled ? s.accentFill : null,
              color: solid && !enabled ? s.soft : null,
              border: !solid && soft && !active
                  ? Border.all(color: s.text.withValues(alpha: .09))
                  : null,
              borderRadius: radius),
          child: ink);
    } else if (showSurface && !s.nocturne && !s.liquidGlass && !solid) {
      body = DecoratedBox(
          decoration: BoxDecoration(
              border: Border.all(
                  color: active && enabled
                      ? s.accent.withValues(alpha: .40)
                      : s.edge),
              borderRadius: radius),
          child: ink);
    }
    return Tooltip(
        message: l10n(label),
        child: LiquidPress(
            enabled: enabled,
            borderRadius: radius,
            child: Semantics(
                button: true,
                label: l10n(label),
                enabled: enabled,
                child: SizedBox(width: size, height: size, child: body))));
  }
}

class CardHeading extends StatelessWidget {
  final String title, source;
  final IconData icon;
  const CardHeading(this.title, this.source, this.icon, {super.key});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Row(children: [
      DesignIcon(icon, size: Design.px(27), color: s.accent),
      SizedBox(width: Design.px(12)),
      Expanded(
          child: Text(l10n(title),
              style: TextStyle(fontSize: Design.px(25)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis)),
      SizedBox(width: Design.px(14)),
      Flexible(
          child: Text(l10n(source),
              style: TextStyle(fontSize: Design.px(16), color: s.muted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis))
    ]);
  }
}

class DesignToggle extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const DesignToggle(
      {super.key, required this.label, required this.value, this.onChanged});
  @override
  Widget build(BuildContext context) {
    return DesignSwitch(
        semanticLabel: l10n(label), value: value, onChanged: onChanged);
  }
}

/// One switch layout across settings and themes.
class DesignSwitchTile extends StatelessWidget {
  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const DesignSwitchTile(
      {super.key,
      required this.title,
      this.subtitle,
      this.contentPadding,
      required this.value,
      this.onChanged});
  @override
  Widget build(BuildContext context) {
    // ListTile 把背景/水波纹画在最近的 Material 上；调用方常把它包在带底色的
    // DecoratedBox 里，debug 下会刷满 "ListTile background color or ink
    // splashes may be invisible"。自带一层透明 Material 即可，视觉零变化。
    Widget tiled(Widget child) =>
        Material(type: MaterialType.transparency, child: child);
    final titleWidget = title;
    final titleText = titleWidget is Text ? titleWidget.data : null;
    return tiled(ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        enabled: onChanged != null,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: DesignSwitch(
            semanticLabel: titleText == null ? null : l10n(titleText),
            value: value,
            onChanged: onChanged)));
  }
}
