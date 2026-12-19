import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../model/appearance.dart';
import 'design_tokens.dart';
import 'contrast.dart';
import 'liquid_backdrop.dart';
import 'launcher_type.dart';
import 'skin_material.dart';
import 'technical_frame.dart';
import 'wallpaper_brightness.dart';

/// Nocturne (暗夜) palette, copied 1:1 from `design/desktop-lynk05.html`.
///
/// The skin's identity is "one colour per card": every card owns a single hue
/// that lives only in its bottom glow, so six hues can coexist on one desktop
/// without fighting the selected accent colour.
abstract final class Nocturne {
  static const mint = Color(0xFF3BE2C0);
  static const blue = Color(0xFF4E8CF8);
  static const violet = Color(0xFF8E6CFF);
  static const pink = Color(0xFFFF5FA8);
  static const amber = Color(0xFFFFB057);
  static const cyan = Color(0xFF6FD3FF);

  /// Canvas behind everything: near-black, never pure #000, so the card
  /// shadows and the two ambient glows still read. (The 80 px grid that used
  /// to sit on top of it was removed — it cut the empty space into cells and
  /// made every card look pasted onto graph paper.)
  static const background = Color(0xFF050607);

  // ── 黑阶表 ───────────────────────────────────────────────────────────
  // 暗夜所有近黑色只在这里定义。这套皮肤的「黑」有三种性质，混在一起最容易
  // 调出问题，所以分组写清：
  //   · 不透明底（background / dockPlane / panelDeep / strongFlat）
  //   · 压在照片上的半透玻璃（cardGlass / *OnPhoto）——alpha 决定照片能透多少
  //   · 装饰性压暗（scrim / shadowInk）
  //
  // 想整体调亮或调暗一档：改这一组即可。散在各 widget 里的字面量会让「统一
  // 调色」变成逐个文件翻找，也正是这次收敛的原因。

  /// 底栏底板。比画布略亮，好让底栏从桌面里浮出来。
  static const dockPlane = Color(0xFF0B0D0E);

  /// 深色底栏玻璃（压在壁纸上）。
  ///
  /// 开启「底栏背景」时保留适度的烟熏墨玻璃质感（约 45%–53% 不透明），既托出
  /// 底栏层次与边界，又不封死背后的动态壁纸与图片。
  static const dockGlass = <Color>[
    Color(0xB814191F),
    Color(0xA80D1116),
  ];

  /// 卡面玻璃四档（压在壁纸上，约 72–75% 不透明）。
  /// 顶端留一点高光保住玻璃感，中段最深，底部回提一点避免整块死黑。
  static const cardGlass = <Color>[
    Color(0xB414181A),
    Color(0xBC0D1012),
    Color(0xC00A0C0E),
    Color(0xB80E1113),
  ];

  /// 实底面：弹层、抽屉这类要压住底下卡片的面板。
  static const panelDeep = Color(0xFF1A1E20);

  /// 无壁纸时的实心强底。
  static const strongFlat = Color(0xFF131619);

  /// 有壁纸时的控件底（按钮、底栏胶囊）。必须够实，否则整块浮在照片上。
  static const surfaceOnPhoto = Color(0xE60E1113);
  static const strongOnPhoto = Color(0xFA131619);
  static const softOnPhoto = Color(0xB30B0D0E);

  /// 整页底（「全部应用」这类铺满的页面）。
  ///
  /// 和设置页那两栏同一个思路（一层半透明底 + 细描边、不模糊），但要**再实
  /// 一档**：整页面积大、背后是整张桌面，按设置页那档（55% 白 / 90% 近黑）
  /// 铺上去，浅色下几乎和壁纸融成一片，字全糊了（2026-11-19 实车反馈
  /// 「太透，看不清」）。这里留 8~20% 的透视量：壁纸还认得出，字压得住。
  static const pageOnPhoto = Color(0xED0E1113);
  static const pageFlat = Color(0xF5151719);

  /// 浅色浮层（弹窗、UNI 菜单、抽屉）统一的高对比磨砂玻璃底。
  ///
  /// 暗夜主题不开启实时模糊，之前 70–75% 透明度下背后高德地图文字与歌词会直接穿透弹窗
  /// 干扰前景；现与深色弹层对齐到 94–96% 高不透冷调雾面玻璃，既保留柔和渐变层次，
  /// 又彻底隔绝底层桌面文字穿透。
  static const veilLight = Color(0xF6F4F8FB);
  static const veilDeep = Color(0xEFEAEFF4);

  /// 浅色整页（「全部应用」）：略实于小弹层，避免背后桌面字与前景混在一起。
  static const pageLight = Color(0xF2EFF4F8);

  /// 卡片投影。有壁纸时收紧收淡：90% + 54 模糊落在照片上是一坨黑。
  static const shadowInk = Color(0xE6000000);
  static const shadowInkOnPhoto = Color(0x8C000000);

  /// 整屏压暗（暗夜 + 壁纸时叠在照片上）。
  static const scrim = Color(0x66050506);

  /// 「叠加主题渐变」那条的暗端。
  static const scrimDeep = Color(0x8C050506);

  // ── 浅色形态 ─────────────────────────────────────────────────────────
  // 定位：同一套造型（圆角规则、按卡片类型分色的光晕、强调色体系），质感换成
  // 透明玻璃。和 blueGlass 的差别不在透明度，而在光晕与配色纪律。
  //
  // 这里没有一个黑色：所有表面都是「白 + alpha」，照片从底下透上来。

  /// 无壁纸时的浅色画布。有壁纸时不画它，直接让照片当底。
  static const backgroundLight = Color(0xFFE8EDEF);

  /// 浅色底栏底板。
  static const dockPlaneLight = Color(0x80FFFFFF);

  /// 浅色底栏玻璃（压在照片上，两档：上沿略实、下沿更透）。
  ///
  /// 底栏原来走的是 95%/88% 白，和卡面（约 40% 白）完全是两种材质，摆在
  /// 一起就是一条实心白塑料条（用户 2026-11-19 截图：「状态栏太白太实体，
  /// 要像卡片那种通透度」）。收到 55%/47%，桌面能透上来；边界靠
  /// `s.text` 11% 的墨细线勾住，不需要靠白底分界。
  static const dockGlassLight = <Color>[
    Color(0xDCF4F8FD),
    Color(0xCEF0F5FA),
  ];

  /// 浅色卡面玻璃四档（压在照片上）。高透冰瓷白玻璃确保深色壁纸下也不泛泥灰、文字锐利。
  static const cardGlassLight = <Color>[
    Color(0xDEEFF5FB),
    Color(0xD4EDF3FA),
    Color(0xCCF2F6FC),
    Color(0xDAEAF2FA),
  ];

  /// 浅色控件底（按钮、底栏胶囊、面板）。
  static const surfaceOnGlass = Color(0xE0F4F8FD);
  static const strongOnGlass = Color(0xF2F7FAFE);
  static const softOnGlass = Color(0xB8FFFFFF);

  /// 浅色投影：近黑会显脏，用一点点冷灰压边即可。
  static const shadowInkLight = Color(0x1E0D1B2A);

  /// 切到暗夜时写进「圆角」的初始值。设计稿是 34，按实机观感收到 25：
  /// 34 在 1600 画布上是 1:1 单位，比经典主题的换算值大一圈。
  static const defaultRadius = 25.0;

  /// Alpha is tuned per card type, not shared: a 4x2 card needs more glow than
  /// an 8x6 one to read as the same intensity (measured on the design canvas).
  static const _glow = <String, Color>{
    'nav': Color(0x4D3BE2C0),
    'trafficLight': Color(0x473BE2C0),
    'music': Color(0x4DFF5FA8),
    'shortcuts': Color(0x428E6CFF),
    'weather': Color(0x526FD3FF),
    'air': Color(0x576FD3FF),
    'cleanup': Color(0x476FD3FF),
    // 垃圾清理面板沿用清理类卡片的青色，不新开色系。
    'broom': Color(0x473BE2C0),
    'battery': Color(0x573BE2C0),
    'fuel': Color(0x573BE2C0),
    'tpms': Color(0x574E8CF8),
    'body': Color(0x574E8CF8),
    'clock': Color(0x578E6CFF),
    'clockWeather': Color(0x4D8E6CFF),
    'calendar': Color(0x478E6CFF),
    'vehicle': Color(0x52FFB057),
    'ride': Color(0x4DFFB057),
    'member': Color(0x42FF5FA8),
  };

  static Color glowOf(String type) => _glow[type] ?? const Color(0x4D3BE2C0);
}

class SurfaceStyle extends ThemeExtension<SurfaceStyle> {
  final bool dark, glass, technicalFrame, nocturne, liquidGlass;

  /// 零界：0 圆角、0 间距的建筑色阶。圆角存在 Appearance 里，这里只把解析结果钉成 0。
  final bool zeroEdge;

  /// 1px 分界线。关闭后相邻色块无描边，靠色阶本身分界。
  final bool zeroEdgeHairline;

  /// 皮肤标识。从布尔位推出来，和 themeStyle 一一对应。
  /// [zeroEdge] / [zeroEdgeHairline] 会改变描边，必须进 `==` / hashCode。
  LauncherSkin get skin => zeroEdge
      ? LauncherSkin.zeroEdge
      : liquidGlass || technicalFrame
          ? LauncherSkin.blueGlass
          : (nocturne ? LauncherSkin.eclipse : LauncherSkin.classic);

  /// 这套皮肤在这个明暗态下的「新元素配色表」。布局是全局共用的，
  /// 只有颜色按皮肤分发，缺一项就会出现某皮肤下元素不可见。
  SkinMaterial get material => SkinMaterial.resolve(skin, dark);

  /// 画质降级：帧预算不够时由 [AdaptiveQuality] 打开，只关掉实时模糊，
  /// 配色、尺寸与通透填充一个都不动，所以画面看起来是同一套皮肤。
  final bool lowPower;
  final bool borderBeam;
  final bool liquidOpticsMotion;

  /// 背后是**一张照片**（选了壁纸）而不是主题自己的渐变画布。
  ///
  /// 暗夜这套皮肤是围着「近黑底」设计的：卡片只有 5% 白、阴影是 90% 黑 + 54 模糊。
  /// 近黑画布上那层阴影看不见；一旦换成照片，阴影就成了卡片底下一坨黑、卡片本体
  /// 又把照片透上来（用户 2026-11-13 实车反馈「按钮全透明、卡片糊成一团黑」）。
  /// 这个标记只在暗夜 + 壁纸时为真，`glass_surface` 据此换一套实底色与收敛的阴影。
  final bool wallpaperBacked;
  final double radius;
  final String spectrumStyle;
  final Color accent,
      accentText,
      seed,
      text,
      muted,
      disabled,
      surface,
      strong,
      soft,
      edge,
      shadow;
  SurfaceStyle(
      {required this.dark,
      this.technicalFrame = false,
      this.liquidGlass = false,
      this.nocturne = false,
      this.zeroEdge = false,
      this.zeroEdgeHairline = true,
      this.lowPower = false,
      this.borderBeam = false,
      this.liquidOpticsMotion = true,
      this.wallpaperBacked = false,
      this.spectrumStyle = 'bars',
      required this.glass,
      required this.radius,
      required this.accent,
      required this.accentText,
      required this.seed,
      required this.text,
      required this.muted,
      required this.disabled,
      required this.surface,
      required this.strong,
      required this.soft,
      required this.edge,
      required this.shadow});
  factory SurfaceStyle.from(Appearance a, bool systemDark,
      {bool adaptToWallpaper = false, bool lowPower = false}) {
    // 只有暗夜需要这个标记：另两套皮肤本来就靠玻璃底色吃照片。
    final backed = a.wallpaper != 'gradient';
    if (a.themeStyle == 'zeroEdge') {
      final dark = adaptToWallpaper && a.mode == 'smart'
          ? a.backgroundIsDark(systemDark)
          : a.isDark(systemDark);
      return SurfaceStyle._zeroEdge(a, lowPower, backed, dark);
    }
    if (a.themeStyle == 'nocturne') {
      // 暗夜也分深浅：浅色是「同一套造型 + 透明玻璃」。
      final dark = adaptToWallpaper && a.mode == 'smart'
          ? a.backgroundIsDark(systemDark)
          : a.isDark(systemDark);
      return SurfaceStyle._nocturne(a, lowPower, backed, dark);
    }
    final dark = adaptToWallpaper && a.mode == 'smart'
        ? a.backgroundIsDark(systemDark)
        : a.isDark(systemDark);
    // 三套主题共用完全一致的鲜艳主题配色；可读文字走 tintedText / accentText。
    final accent = a.accent(dark);
    if (a.themeStyle == 'blueGlass') {
      return SurfaceStyle(
          lowPower: lowPower,
          dark: dark,
          glass: a.glass,
          liquidGlass: true,
          liquidOpticsMotion: a.liquidOpticsMotion,
          spectrumStyle: a.spectrumStyle,
          radius: Design.px(a.radius),
          accent: accent,
          accentText: foregroundOn(accent),
          seed: a.seed(),
          text: dark ? const Color(0xFFF2F6FC) : const Color(0xFF08131E),
          muted: dark ? const Color(0xFFC4D0DE) : const Color(0xFF0B1927),
          disabled: dark ? const Color(0xFF8394A6) : const Color(0xFF6D7D90),
          surface: dark ? const Color(0xC51A283A) : const Color(0xD9EDF4FA),
          strong: dark ? const Color(0xF0223041) : const Color(0xF5F2F7FC),
          soft: dark ? const Color(0x263E5872) : const Color(0x6BFFFFFF),
          edge: dark ? const Color(0x45D6EDFF) : const Color(0x381E3448),
          shadow: dark ? const Color(0x50000000) : const Color(0x26364D67));
    }
    // 经典主题：采用简洁现代的中性半透磨砂卡片风格（深色为通透深板岩、浅色为清透雾白），
    // 兼顾壁纸呼吸感与高对比度文本可读性。
    return SurfaceStyle(
        lowPower: lowPower,
        dark: dark,
        spectrumStyle: a.spectrumStyle,
        glass: a.glass,
        radius: Design.px(a.radius),
        accent: accent,
        accentText: foregroundOn(accent),
        seed: a.seed(),
        text: dark ? const Color(0xFFF4F7FA) : const Color(0xFF101C26),
        muted: dark ? const Color(0xFFB5C4D4) : const Color(0xFF455768),
        disabled: dark ? const Color(0xFF7D8E9E) : const Color(0xFF738291),
        surface: dark ? const Color(0xBA111A26) : const Color(0xD8F8FBFF),
        strong: dark ? const Color(0xE00C131D) : const Color(0xEEF5F9FD),
        soft: dark ? const Color(0x14FFFFFF) : const Color(0x66FFFFFF),
        edge: dark ? const Color(0x2BFFFFFF) : const Color(0x24142230),
        shadow: dark ? const Color(0x52000000) : const Color(0x1A102030));
  }
  static SurfaceStyle of(BuildContext c) =>
      Theme.of(c).extension<SurfaceStyle>()!;

  /// Nocturne shares the exact same vibrant accent palette as Classic and
  /// Liquid Glass; only surface materials and glow geometry are Nocturne-specific.
  factory SurfaceStyle._nocturne(Appearance a,
      [bool lowPower = false, bool wallpaperBacked = false, bool dark = true]) {
    final accent = a.accent(dark);
    final light = !dark;
    return SurfaceStyle(
        nocturne: true,
        borderBeam: a.borderBeam,
        lowPower: lowPower,
        wallpaperBacked: wallpaperBacked,
        dark: dark,
        glass: a.glass,
        spectrumStyle: a.spectrumStyle,
        radius: Design.dz(a.radius),
        accent: accent,
        // `--acc-d`：实心渐变上的字色，hsl(h,60%,9%) 的近黑同色系。
        accentText: foregroundOn(accent),
        seed: a.seed(),
        text: light ? const Color(0xFF0E1B28) : const Color(0xFFF3F7FB),
        muted: light ? const Color(0xFF4B5D70) : const Color(0xFFB8C7D8),
        disabled: light ? const Color(0xFF8393A3) : const Color(0xFF7D90A3),
        // 深色：有壁纸时改成「压得住照片」的近黑实底，否则按钮、底栏胶囊、
        // 面板全都半透明地浮在照片上（实车反馈）；没壁纸时保持原值。
        // 浅色：高通透冰瓷白玻璃，深壁纸下也不发灰且正文清晰锐利。
        surface: light
            ? (wallpaperBacked
                ? Nocturne.surfaceOnGlass
                : const Color(0xD9F4F8FD))
            : (wallpaperBacked
                ? Nocturne.surfaceOnPhoto
                : const Color(0x16FFFFFF)),
        strong: light
            ? (wallpaperBacked
                ? Nocturne.strongOnGlass
                : const Color(0xECF7FAFE))
            : (wallpaperBacked ? Nocturne.strongOnPhoto : Nocturne.strongFlat),
        soft: light
            ? (wallpaperBacked ? Nocturne.softOnGlass : const Color(0xA6FFFFFF))
            : (wallpaperBacked
                ? Nocturne.softOnPhoto
                : const Color(0x12FFFFFF)),
        edge: light
            ? const Color(0xCCFFFFFF)
            : (wallpaperBacked
                ? const Color(0x26FFFFFF)
                : const Color(0x1CFFFFFF)),
        shadow: light ? Nocturne.shadowInkLight : Nocturne.shadowInk);
  }

  /// 零界：直角色阶。深色画布 `#090B0E`，浅色 `#EEF1F5`。
  ///
  /// `glass` 打开时色阶改成约 68%–78% 的半透，壁纸从缝里透一点；
  /// 实时 BackdropFilter 仍关掉，和暗夜一样把 820A 的帧预算留给界面本身。
  /// 存下来的 [Appearance.radius] 不在这里改写，解析结果固定是 0。
  factory SurfaceStyle._zeroEdge(Appearance a, bool lowPower,
      bool wallpaperBacked, bool dark) {
    final accent = a.accent(dark);
    final glass = a.glass;
    Color pane(Color solid, double alpha) =>
        glass ? solid.withValues(alpha: alpha) : solid;
    final s1 = dark ? const Color(0xFF0E1116) : const Color(0xFFFFFFFF);
    final s2 = dark ? const Color(0xFF141820) : const Color(0xFFF4F6F9);
    final s3 = dark ? const Color(0xFF1B202B) : const Color(0xFFE8ECF2);
    return SurfaceStyle(
        zeroEdge: true,
        zeroEdgeHairline: a.zeroEdgeHairline,
        lowPower: lowPower,
        wallpaperBacked: wallpaperBacked,
        dark: dark,
        glass: glass,
        spectrumStyle: a.spectrumStyle,
        radius: 0,
        accent: accent,
        accentText: foregroundOn(accent),
        seed: a.seed(),
        text: dark ? const Color(0xFFF4F6FA) : const Color(0xFF0E141F),
        muted: dark ? const Color(0xFF8B95A7) : const Color(0xFF536073),
        disabled: dark ? const Color(0xFF5E6778) : const Color(0xFF7C8899),
        soft: pane(s1, dark ? .68 : .72),
        surface: pane(s2, dark ? .72 : .74),
        strong: pane(s3, dark ? .76 : .78),
        edge: dark ? const Color(0x1AFFFFFF) : const Color(0x1C0F172A),
        shadow: dark ? const Color(0x7A000000) : const Color(0x400F172A));
  }

  /// 820A 上逐帧离屏高斯会直接吃掉帧预算，暗夜按设计稿只用静态色阶，
  /// 不开实时模糊（设计稿 820A Budget 一节）。[lowPower] 是运行时降级：
  /// 帧预算真的不够时，同一套配色优先保住帧率。
  bool get liveBlur =>
      glass && !technicalFrame && !nocturne && !zeroEdge && !lowPower;

  /// 实时玻璃打开后是否真的采样背景。
  ///
  /// 默认走降级策略：填充仍按玻璃开关保持通透，背景采样挂起，可读性由
  /// 静态遮罩负责。Adreno 530 上，频谱这类 20Hz 重绘一旦叠着正在采样的
  /// BackdropFilter，整屏就会闪一下。负一屏的频谱画在壁纸上所以不闪；
  /// 音乐卡旁边任何一张还在采样的玻璃都会被带着闪。
  bool get samplesBackdrop => false;
  double get controlRadius => zeroEdge
      ? 0
      : technicalFrame
          ? (radius * .5).clamp(0, Design.px(16))
          : radius * .64;

  /// 桌面网格间距。零界贴死，其余皮肤保持原来的 20。
  double get gridGap => zeroEdge ? 0 : 20;

  /// 卡片页左右留白。零界贴边。
  double get desktopHorizontalPadding => zeroEdge ? 0 : Design.px(32);

  /// 顶栏左右留白。零界收到 16（1920 稿），避免字贴上屏幕倒角。
  double get headerHorizontalPadding =>
      zeroEdge ? Design.px(16) : Design.px(40);

  /// 负一屏底部四格的间距。
  double get compactStripGap => zeroEdge ? 0 : Design.px(18);
  Color get corner => dark ? const Color(0xFF829AB2) : const Color(0xFF738DA8);
  Color get dock => zeroEdge
      ? (dark ? const Color(0xFF0E1116) : const Color(0xFFFFFFFF))
      : nocturne
          ? (dark ? Nocturne.dockPlane : Nocturne.dockPlaneLight)
          : (dark ? const Color(0xFF0C1929) : const Color(0xFFF5F8FC));
  Color get background => zeroEdge
      ? (dark ? const Color(0xFF090B0E) : const Color(0xFFEEF1F5))
      : nocturne
          ? (dark ? Nocturne.background : Nocturne.backgroundLight)
          : technicalFrame || liquidGlass
          ? (dark ? const Color(0xFF07111F) : const Color(0xFFE8EEF5))
          : (dark ? const Color(0xFF0A1018) : const Color(0xFFEDF2F7));

  /// Bottom glow tint for a card type. Only meaningful when [nocturne] is on;
  /// other styles keep one accent for the whole desktop.
  Color? cardGlow(String type) => nocturne ? Nocturne.glowOf(type) : null;

  /// 不透明底板，只为「把卡片快照重新合成一次」而存在（拖动浮层把卡片
  /// `RepaintBoundary.toImage()` 后画在画布之上）。
  ///
  /// 快照本身几乎是透明的：卡面就是一层 8% 白叠在画布上，离屏渲染时不带
  /// 画布。经典主题的 `surface` 本身够实，直接抬到 alpha 1 就行；暗夜的
  /// `0x14FFFFFF` 一旦抬到 alpha 1 就是**纯白**，于是整张浮起来的卡片变成
  /// 一块白门板，内容全被冲淡。暗夜必须用画布色兜底。
  Color get snapshotBase =>
      nocturne ? background : surface.withValues(alpha: 1);

  Color get controlSurface => nocturne
      ? (dark ? const Color(0x0EFFFFFF) : const Color(0x0B0F1E30))
      : (liquidGlass ? Colors.transparent : soft);
  Color get controlBorder => nocturne
      ? (dark ? const Color(0x1CFFFFFF) : const Color(0x1D0F1E30))
      : edge;
  Color get controlSelectedTint => accent.withValues(alpha: dark ? .14 : .12);
  Color get controlSelectedBorder => nocturne
      ? (dark
          ? accent.withValues(alpha: .78)
          : Color.lerp(accent, tintedText, .32)!.withValues(alpha: .84))
      : accent.withValues(alpha: dark ? .78 : .72);

  BorderSide controlSide(bool selected) => BorderSide(
      color: selected
          ? (technicalFrame
              ? Color.lerp(edge, accent, .24)!
              : controlSelectedBorder)
          : controlBorder);

  /// 选中控件上的文字色。
  ///
  /// 经典主题的选中态是**实心 accent 底**，这时候再用 `accent` 当字色就是同色
  /// 压同色——侧边栏选中的那一项只剩图标，字整个消失。所以选中态一律走
  /// 已经为实心底算好的 [accentText]；科技框和暗夜是低透明度描边，没有实底，
  /// 用 `accent` 反而更清楚。
  late final Color selectedText =
      technicalFrame || liquidGlass || nocturne ? tintedText : accentText;

  // Light glass reveals the wallpaper instead of painting a white panel.
  // Ink is calibrated against the darkest composited stop, so transparency
  // does not depend on the selected wallpaper or per-frame pixel sampling.
  static Color _liquidTint(bool dark) =>
      dark ? const Color(0xFF172332) : const Color(0xFFDDEAF4);
  static double _liquidOpacity(bool dark, bool liveGlass,
      {bool nested = false, bool sheet = false, bool content = false}) {
    // 嵌套面板仍有可辨识的玻璃层次；按钮只保留极薄填充。
    if (nested) return sheet ? .018 : .008;
    // 实时玻璃开关关闭时没有 BackdropFilter，退回 96% 实底保住可读性。
    if (!liveGlass) return .96;
    return sheet ? .055 : (content ? .012 : .020);
  }

  /// 通透填充只跟随用户的实时玻璃开关，不看运行时降级：降级会挂起背景
  /// 采样，可读性改由 [stillGlassAlpha] 的遮罩负责，填充不跟着退成
  /// 实底——退成实底后，卡片就从玻璃变成色块。
  bool get _liveLiquidGlass => glass;
  LiquidBackdrop get liquidBackdrop => LiquidBackdrop.of(dark);
  Color liquidBackground(Color background) =>
      _liveLiquidGlass ? liquidBackdrop.apply(background) : background;
  Color get liquidTint => _liquidTint(dark);
  double liquidOpacity(
          {bool nested = false, bool sheet = false, bool content = false}) =>
      _liquidOpacity(dark, _liveLiquidGlass,
          nested: nested, sheet: sheet, content: content);
  static List<Color> _liquidFill(bool dark, Color base) => [
        Color.alphaBlend(
            Colors.white.withValues(alpha: dark ? .026 : .032), base),
        Color.alphaBlend(
            Colors.white.withValues(alpha: dark ? .007 : .010), base),
        base,
      ];
  List<Color> liquidFill(
          {bool nested = false, bool sheet = false, bool content = false}) =>
      _liquidFill(
          dark,
          liquidTint.withValues(
              alpha: liquidOpacity(
                  nested: nested, sheet: sheet, content: content)));

  /// 降级（没有实时模糊）时，玻璃靠一层遮罩把背景亮度压回实时材质的
  /// 水平：[LiquidBackdrop] 的深色滤镜等价于约七成的近黑遮罩，浅色滤镜
  /// 等价于约五成的白遮罩。
  Color get stillGlassVeil => dark ? const Color(0xFF060B12) : Colors.white;

  /// [muted] 是玻璃上最弱的一档文字。这是它仍能读清（不低于 4.6:1）时的
  /// 背景灰阶：深色玻璃取上限，浅色玻璃取下限。
  late final double mutedLegibleLevel = _legibleLevel(muted, dark);

  /// 遮罩强度，[level] 是玻璃背后壁纸的亮度（sRGB 灰阶 0..1）。壁纸本身
  /// 够暗（深色）或够亮（浅色）时返回 0，玻璃保持全透；越亮压得越深。
  double stillGlassAlpha(double level) {
    final target = mutedLegibleLevel;
    if (dark) {
      if (level <= target) return 0;
      return ((level - target) / (level - srgbLuma(stillGlassVeil)))
          .clamp(0.0, 1.0);
    }
    if (level >= target) return 0;
    return ((target - level) / (1 - level)).clamp(0.0, 1.0);
  }

  static double _legibleLevel(Color ink, bool dark) {
    Color gray(double value) {
      final channel = (value * 255).round();
      return Color.fromARGB(255, channel, channel, channel);
    }
    var low = 0.0, high = 1.0;
    for (var i = 0; i < 24; i++) {
      final mid = (low + high) / 2;
      final readable = contrastRatio(ink, gray(mid)) >= 4.6;
      // 深色玻璃是浅字压在越亮越差的背景上，取仍可读的最亮一档；浅色相反。
      if (dark ? readable : !readable) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return dark ? low : high;
  }

  static Color _liquidContrastBase(bool dark, bool liveGlass) {
    final stops = [
      for (final opacity in [
        _liquidOpacity(dark, liveGlass),
        _liquidOpacity(dark, liveGlass, content: true),
        _liquidOpacity(dark, liveGlass, sheet: true),
      ])
        ..._liquidFill(dark, _liquidTint(dark).withValues(alpha: opacity))
    ];
    final bases = stops
        .map((c) => Color.alphaBlend(
            c,
            liveGlass
                ? LiquidBackdrop.of(dark)
                    .apply(dark ? Colors.white : Colors.black)
                : (dark ? Colors.white : Colors.black)))
        .toList()
      ..sort((a, b) => a.computeLuminance().compareTo(b.computeLuminance()));
    return dark ? bases.last : bases.first;
  }

  Color get contrastBase => liquidGlass
      ? _liquidContrastBase(dark, _liveLiquidGlass)
      : Color.alphaBlend(strong, background);
  double get selectionTintOpacity => liquidGlass && !dark ? .07 : .14;
  Color get selectionBase {
    var base = contrastBase;
    if (liquidGlass) {
      // Top highlight plus a nested lens, both behind the label.
      base = Color.alphaBlend(
          Colors.white.withValues(alpha: dark ? .035 : .018), base);
      base = Color.alphaBlend(liquidTint.withValues(alpha: .012), base);
      base = Color.alphaBlend(
          Colors.white.withValues(alpha: dark ? .035 : .018), base);
    }
    return Color.alphaBlend(
        accent.withValues(alpha: selectionTintOpacity), base);
  }

  late final Color tintedText = readableColor(
      accent,
      [
        contrastBase,
        selectionBase,
        Color.alphaBlend(
            accent.withValues(alpha: selectionTintOpacity), contrastBase),
        // Light glass can cover both dark and bright wallpaper. Checking only
        // the darkest stop can select white ink that vanishes on bright areas.
        if (liquidGlass) dark ? Colors.black : Colors.white,
      ],
      minimum: 4.65);
  late final Color tintedTextInk = foregroundOn(tintedText);

  /// 同一色相下的一个色调，只换饱和度和明度。
  static Color _tone(Color base, double saturation, double lightness) =>
      HSLColor.fromAHSL(1, HSLColor.fromColor(base).hue, saturation, lightness)
          .toColor();

  /// 设计稿的强调色是三元组而不是单色：`--acc`（本体）、`--acc-hi`（实心
  /// 控件的渐变亮端）、`--acc-lo`（暗端）。`.opt.on` / `.chip.on` / `.seg.on`
  /// 都是 `linear-gradient(170deg, acc-hi, acc-lo)` 的实心底，文字再压一层
  /// `--acc-d`（近黑的同色系），所以这三个值缺一不可。
  ///
  /// 稿子的算法是**同色相换明度**：
  /// ```
  /// --acc     hsl(h,62%,56%)   --acc-hi  hsl(h,72%,72%)
  /// --acc-lo  hsl(h,55%,40%)   --acc-d   hsl(h,60%,9%)
  /// ```
  /// 不能写成 `Color.lerp(accent, white, .32)`——往白里插值会连着**饱和度一起
  /// 稀释**，青屿的实心按钮就变成一层发白的灰绿，跟稿子上那种饱和的青绿差一
  /// 整档。这里照稿子的公式算，换任意自定义色都不会跑偏。
  late final Color accentHi = readableColor(
      nocturne
          ? _tone(accent, .78, .56)
          : Color.lerp(accent, Colors.white, .24)!,
      [accentText]);
  late final Color accentLo = readableColor(
      nocturne
          ? _tone(accent, .72, .42)
          : Color.lerp(accent, Colors.black, .30)!,
      [accentText]);

  /// 暗夜 `ChoiceKind.filled` 选中态（方案 A：双态同构「轻透着色玻璃/瓷釉 + 主题亮边」）：
  /// - 深色：深邃着色玻璃，搭配主题亮边与高对比亮白字；
  /// - 浅色：高通透瓷釉底叠加 8%~18% 主题微透渐变，搭配同色系主题亮边与深萃主题墨字，
  ///   与深色暗夜保持完全一致的视觉重量与几何语言。
  LinearGradient get nocturneFilledGradient {
    if (dark) {
      return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: .24), accent.withValues(alpha: .13)]);
    }
    return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.alphaBlend(
              accent.withValues(alpha: .18), const Color(0xF5FFFFFF)),
          Color.alphaBlend(
              accent.withValues(alpha: .08), const Color(0xEAF4F8FD)),
        ]);
  }

  late final Color nocturneFilledForeground = dark
      ? text
      : readableColor(
          accent,
          [
            nocturneFilledGradient.colors.first,
            nocturneFilledGradient.colors.last,
            contrastBase,
          ],
          minimum: 4.8);

  BorderSide nocturneFilledSide({Color? color}) => BorderSide(
      color: color ?? controlSelectedBorder, width: 1.25);

  List<BoxShadow> get nocturneFilledShadows => [
        BoxShadow(
            color: (dark ? accent : nocturneFilledForeground)
                .withValues(alpha: dark ? .22 : .16),
            offset: Offset(0, Design.dz(4)),
            blurRadius: Design.dz(10),
            spreadRadius: -Design.dz(5)),
      ];

  /// 实心控件底（`.opt.on` / `.chip.on` / `.seg.on` / `.diag-btn.pri`）。
  ///
  /// 角度必须用 [GradientRotation] 锁死，不能写 `Alignment(-.34,-1)→(.34,1)`：
  /// Flutter 的 Alignment 是**相对元素宽高**的，同一个对齐在一颗 380×35 的
  /// 扁按钮上会被拉成横贯左右的渐变，而 CSS 的 `170deg` 是绝对角度。
  ///
  /// 符号：CSS 的角度是「渐变方向」，170deg = 向下偏右，所以亮端在左上；
  /// Flutter 的 rotationZ 是顺时针为正，要还原「向下偏右」得给负角。
  LinearGradient get accentFill => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      transform: const GradientRotation(-10 * math.pi / 180),
      colors: [accentHi, accentLo]);

  OutlinedBorder controlShape({bool selected = false}) => technicalFrame
      ? TechnicalFrameBorder(
          radius: controlRadius,
          cornerLength: Design.px(10),
          cornerColor: selected ? accent : corner,
          side: controlSide(selected))
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius));
  ButtonStyle selectionStyle(bool selected) => controlStyle(
      foreground: selected ? selectedText : text,
      fill: selected
          ? (technicalFrame || liquidGlass || nocturne
              ? accent.withValues(alpha: selectionTintOpacity)
              : accent)
          : soft,
      side: controlSide(selected),
      selected: selected);

  ButtonStyle weakSelectionStyle(bool selected) => controlStyle(
      foreground: selected ? tintedText : text,
      fill: selected ? accent.withValues(alpha: .10) : Colors.transparent,
      side: BorderSide(color: selected ? accent : edge));

  ButtonStyle controlStyle(
          {required Color foreground,
          required Color fill,
          BorderSide? side,
          bool selected = false}) =>
      ButtonStyle(
        shape: WidgetStatePropertyAll(controlShape(selected: selected)),
        minimumSize:
            const WidgetStatePropertyAll(Size(0, Design.controlHeight)),
        padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: Design.px(24))),
        textStyle: WidgetStatePropertyAll(TextStyle(
            fontSize: Design.px(21),
            fontWeight: FontWeight.w400,
            height: LauncherType.lineTight,
            letterSpacing: 0)),
        visualDensity: VisualDensity.standard,
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.disabled) ? disabled : foreground),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.disabled)
                ? Color.alphaBlend(disabled.withValues(alpha: .08), soft)
                : fill),
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.disabled)
                ? BorderSide(color: disabled.withValues(alpha: .24))
                : side),
        overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? Colors.transparent
                : foreground.withValues(
                    alpha: states.contains(WidgetState.pressed)
                        ? .12
                        : states.contains(WidgetState.focused)
                            ? .10
                            : .06)),
      );
  @override
  SurfaceStyle copyWith() => this;
  @override
  SurfaceStyle lerp(covariant SurfaceStyle? other, double t) => other ?? this;
  // ThemeData compares extensions with mapEquals, which falls back to identity for
  // types without value equality. Without these, every rebuild produced a "new"
  // theme and Theme re-inflated the whole subtree — repainting every card on each
  // controller notification.
  @override
  bool operator ==(Object other) =>
      other is SurfaceStyle &&
      other.dark == dark &&
      other.glass == glass &&
      other.technicalFrame == technicalFrame &&
      other.liquidGlass == liquidGlass &&
      other.nocturne == nocturne &&
      other.zeroEdge == zeroEdge &&
      other.zeroEdgeHairline == zeroEdgeHairline &&
      other.lowPower == lowPower &&
      other.borderBeam == borderBeam &&
      other.liquidOpticsMotion == liquidOpticsMotion &&
      other.wallpaperBacked == wallpaperBacked &&
      other.radius == radius &&
      other.spectrumStyle == spectrumStyle &&
      other.accent == accent &&
      other.accentText == accentText &&
      other.seed == seed &&
      other.text == text &&
      other.muted == muted &&
      other.disabled == disabled &&
      other.surface == surface &&
      other.strong == strong &&
      other.soft == soft &&
      other.edge == edge &&
      other.shadow == shadow;
  @override
  int get hashCode => Object.hashAll([
        dark,
        glass,
        technicalFrame,
        liquidGlass,
        nocturne,
        zeroEdge,
        zeroEdgeHairline,
        lowPower,
        borderBeam,
        liquidOpticsMotion,
        wallpaperBacked,
        radius,
        spectrumStyle,
        accent,
        accentText,
        seed,
        text,
        muted,
        disabled,
        surface,
        strong,
        soft,
        edge,
        shadow
      ]);
}

final LinkedHashMap<SurfaceStyle, ThemeData> _themeCache = LinkedHashMap();
final LinkedHashMap<int, ColorScheme> _seedSchemeCache = LinkedHashMap();

ThemeData launcherTheme(SurfaceStyle s) {
  final cached = _themeCache.remove(s);
  if (cached != null) {
    _themeCache[s] = cached;
    return cached;
  }
  final data = _buildTheme(s);
  _themeCache[s] = data;
  if (_themeCache.length > 8) {
    _themeCache.remove(_themeCache.keys.first);
  }
  return data;
}

ColorScheme _seedColorScheme(Color seed, bool dark) {
  final key = Object.hash(seed.toARGB32(), dark);
  final cached = _seedSchemeCache.remove(key);
  if (cached != null) {
    _seedSchemeCache[key] = cached;
    return cached;
  }
  final scheme = ColorScheme.fromSeed(
      seedColor: seed, brightness: dark ? Brightness.dark : Brightness.light);
  _seedSchemeCache[key] = scheme;
  if (_seedSchemeCache.length > 16) {
    _seedSchemeCache.remove(_seedSchemeCache.keys.first);
  }
  return scheme;
}

/// ColorScheme.fromSeed runs a full HCT derivation; the result depends only on the
/// seed and brightness, so radius/theme variations reuse it instead of recomputing.
ThemeData _buildTheme(SurfaceStyle s) {
  final colors = _seedColorScheme(s.seed, s.dark).copyWith(
          primary: s.accent,
          onPrimary: s.accentText,
          primaryContainer: s.soft,
          onPrimaryContainer: s.tintedText,
          secondary: s.accent,
          onSecondary: s.accentText,
          secondaryContainer: s.soft,
          onSecondaryContainer: s.tintedText,
          onSurfaceVariant: s.muted,
          surfaceContainerHighest: s.strong,
          surface: s.strong,
          onSurface: s.text,
          outline: s.edge);
  return ThemeData(
      useMaterial3: true,
      splashFactory:
          s.liquidGlass ? NoSplash.splashFactory : InkRipple.splashFactory,
      brightness: colors.brightness,
      colorScheme: colors,
      scaffoldBackgroundColor: s.background,
      // 字族留空 = 跟随车机系统字体（见 launcher_type.dart 的实测依据）。
      // 默认行高留 1.2：绝大多数 Text 是单行标签，行高只影响行盒高度；
      // 段落级的多行说明显式用 LauncherType.lineBody / lineLoose。
      textTheme: Typography.material2021()
          .black
          .apply(
              fontFamily: LauncherType.family,
              bodyColor: s.text,
              displayColor: s.text)
          .copyWith(
              bodyMedium: TextStyle(
                  fontSize: Design.px(20),
                  height: LauncherType.lineTight,
                  color: s.text,
                  letterSpacing: 0)),
      // 设计稿里 `.tbtn`（「打开导航应用」「立即应用驾驶模式」「立即开启无线
      // adb」都是这一类）是 `color: rgb(var(--acc))` 的纯文字链接，不是灰字。
      // 挂在 `s.muted`（白 40%）上的话，暗夜底下这些操作几乎看不见。
      disabledColor: s.disabled,
      iconTheme: IconThemeData(color: s.text),
      textButtonTheme: TextButtonThemeData(
          style: s.controlStyle(
              foreground: s.tintedText, fill: Colors.transparent)),
      outlinedButtonTheme:
          OutlinedButtonThemeData(style: s.selectionStyle(false)),
      filledButtonTheme: FilledButtonThemeData(
          style: s.controlStyle(foreground: s.accentText, fill: s.accent)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: s
              .controlStyle(foreground: s.accentText, fill: s.accent)
              .copyWith(elevation: const WidgetStatePropertyAll(0))),
      iconButtonTheme: IconButtonThemeData(
          style: s
              .controlStyle(foreground: s.text, fill: Colors.transparent)
              .copyWith(
                  padding: const WidgetStatePropertyAll(EdgeInsets.zero))),
      switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled)
                  ? s.disabled
                  : Colors.white),
          trackColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? s.soft
                  : states.contains(WidgetState.selected)
                      ? s.accent
                      : (s.nocturne ? s.text.withValues(alpha: .12) : s.soft)),
          trackOutlineColor: WidgetStatePropertyAll(
              s.nocturne ? s.text.withValues(alpha: .10) : s.edge)),
      listTileTheme: ListTileThemeData(
          textColor: s.text,
          iconColor: s.muted,
          selectedColor: s.tintedText,
          selectedTileColor: s.accent.withValues(alpha: .10)),
      popupMenuTheme: PopupMenuThemeData(
          color: s.strong.withValues(alpha: .98),
          textStyle: TextStyle(color: s.text, fontSize: Design.px(21)),
          shape: s.controlShape()),
      dialogTheme: DialogThemeData(
          backgroundColor: s.strong.withValues(alpha: .98),
          shape: s.controlShape()),
      snackBarTheme: SnackBarThemeData(
          backgroundColor: s.strong.withValues(alpha: 1),
          contentTextStyle: TextStyle(color: s.text)),
      inputDecorationTheme: InputDecorationTheme(
          labelStyle: TextStyle(color: s.muted),
          hintStyle: TextStyle(color: s.muted),
          filled: true,
          fillColor: s.nocturne
              ? s.text.withValues(alpha: .03)
              : s.liquidGlass
                  ? s.text.withValues(alpha: s.dark ? .07 : .05)
                  : s.soft,
          contentPadding: EdgeInsets.symmetric(
              horizontal: Design.px(15), vertical: Design.px(14)),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(s.radius * .5),
              borderSide: BorderSide(
                  color: s.nocturne ? s.text.withValues(alpha: .12) : s.edge)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(s.radius * .5),
              borderSide: BorderSide(color: s.nocturne ? s.text.withValues(alpha: .12) : s.edge)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(s.radius * .5), borderSide: BorderSide(color: s.accent))),
      sliderTheme: SliderThemeData(trackHeight: Design.px(6), showValueIndicator: ShowValueIndicator.never, thumbShape: RoundSliderThumbShape(enabledThumbRadius: Design.px(7)), overlayShape: RoundSliderOverlayShape(overlayRadius: Design.px(18)), tickMarkShape: SliderTickMarkShape.noTickMark),
      tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 800)),
      extensions: [s]);
}
