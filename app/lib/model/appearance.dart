import 'package:flutter/material.dart';
import 'page_motion.dart';
import 'screen_saver.dart';

class AccentPreset {
  final String id, name;
  final Color seed, dark, light;

  /// 设置页「主题配色」那颗色球的三段渐变（sim board 09 的
  /// `linear-gradient(180deg, top, seed 55%, bottom)`）。
  ///
  /// 三段值在设计稿里是**逐色标定**的，不是从 seed 插值出来的：
  /// 往白/黑插值会连带把饱和度稀释掉，青屿就成了一颗发灰的薄荷球。
  /// 这里直接抄 board 09 的字面值，`seed` 正好是它的中间段。
  final Color dotTop, dotBottom;
  const AccentPreset(this.id, this.name, this.seed, this.dark, this.light,
      {required this.dotTop, required this.dotBottom});
}

const accentPresets = [
  AccentPreset(
      'mint', '活力青', Color(0xFF00CFAF), Color(0xFF19F0CB), Color(0xFF00C2A2),
      dotTop: Color(0xFF5CFCE2), dotBottom: Color(0xFF009E86)),
  AccentPreset(
      'blue', '电光蓝', Color(0xFF1F80FF), Color(0xFF4DA3FF), Color(0xFF0A66FF),
      dotTop: Color(0xFF75B8FF), dotBottom: Color(0xFF005CE6)),
  AccentPreset(
      'violet', '星云紫', Color(0xFF8B4DFF), Color(0xFFA970FF), Color(0xFF843DFF),
      dotTop: Color(0xFFBE94FF), dotBottom: Color(0xFF6B21FF)),
  AccentPreset(
      'amber', '元气橙', Color(0xFFFF8826), Color(0xFFFF9E3D), Color(0xFFFF7A1A),
      dotTop: Color(0xFFFFB866), dotBottom: Color(0xFFE66300)),
  AccentPreset(
      'rose', '律动粉', Color(0xFFFF4791), Color(0xFFFF66A3), Color(0xFFFF3D87),
      dotTop: Color(0xFFFF85B8), dotBottom: Color(0xFFE01E6C)),
];

/// 「自定义」色球的顺时针彩虹，起点对齐 sim 的 `conic-gradient(from 210deg)`：
/// 粉 → 琥珀 → 当前强调色 → 青 → 紫 → 回到粉。第三段是**活的**，
/// 换什么色相都能在球上看见自己选的那一档。
List<Color> customDotColors(Color accent) => [
      const Color(0xFFFF5FA8),
      const Color(0xFFFFB057),
      accent,
      const Color(0xFF6FD3FF),
      const Color(0xFF8E6CFF),
      const Color(0xFFFF5FA8),
    ];

class WallpaperPreset {
  final String id, name;
  final String? asset;
  final bool? dark;
  final bool dynamic;
  const WallpaperPreset(this.id, this.name,
      [this.asset, this.dark, this.dynamic = false]);
}

const wallpaperPresets = <WallpaperPreset>[
  // 动态壁纸排在壁纸库最前，静态预设居中，主题渐变紧邻本地图片之前。
  WallpaperPreset('live_solaris', '领克星澜', null, true, true),
  WallpaperPreset('live_horizon', '极境流缎', null, true, true),
  WallpaperPreset('live_prism_tide', '晨汐折光', null, false, true),
  WallpaperPreset('live_aurora', '丝绸极光', null, true, true),
  WallpaperPreset('live_alpine', '叠峰晨雾', null, false, true),
  WallpaperPreset('live_prism', '流体琉璃', null, false, true),
  WallpaperPreset('live_starrails', '极夜星轨', null, true, true),
  WallpaperPreset('live_velvet', '丝绒鎏金', null, true, true),
  WallpaperPreset(
      'along_coast', '沿途海岸', 'assets/wallpapers/along-coast.webp', true),
  WallpaperPreset(
      'coastal', '海岸晨雾', 'assets/wallpapers/coastal-mist.jpg', false),
  WallpaperPreset(
      'graphite', '石墨夜色', 'assets/wallpapers/graphite-night.jpg', true),
  WallpaperPreset('dawn', '暖曦沙丘', 'assets/wallpapers/warm-dawn.jpg', false),
  WallpaperPreset('neon', '霓光地平', 'assets/wallpapers/neon-horizon.jpg', true),
  WallpaperPreset(
      'precision', '精密曲面', 'assets/wallpapers/precision-grid.jpg', false),
  WallpaperPreset(
      'terrain', '数字地形', 'assets/wallpapers/digital-terrain.jpg', true),
  WallpaperPreset(
      'aurora', '极光雪原', 'assets/wallpapers/aurora-arctic.jpg', true),
  WallpaperPreset('cyber', '赛博星港', 'assets/wallpapers/cyber-skyline.jpg', true),
  WallpaperPreset('nebula', '深空星云', 'assets/wallpapers/deep-nebula.jpg', true),
  WallpaperPreset(
      'alpine', '雪山晴岚', 'assets/wallpapers/alpine-sunlight.jpg', false),
  WallpaperPreset('gradient', '主题渐变'),
];

class Appearance {
  static const themeStyles = ['classic', 'blueGlass', 'nocturne', 'zeroEdge'];
  static const spectrumStyles = [
    'bars',
    'segments',
    'mirror',
    'outline',
    'needles',
    'dots',
    'ribbon',
    'wave',
    'capsules',
  ];
  static const wallpaperTransitions = ['fade', 'zoom', 'slide', 'reveal'];
  static const wallpaperTransitionLabels = <String, String>{
    'fade': '淡入淡出',
    'zoom': '景深缩放',
    'slide': '平滑滑动',
    'reveal': '幕布展开',
  };
  static String normalizeWallpaperTransition(Object? raw) {
    final value = raw?.toString() ?? '';
    return wallpaperTransitions.contains(value) ? value : 'fade';
  }

  static const dockSizes = ['small', 'medium', 'large', 'extraLarge'];
  static const dockHeights = ['standard', 'tall', 'oem'];
  static const dockLayouts = ['full', 'floating'];

  /// 出厂轮播池。第一张跟随液态玻璃的默认壁纸（沿途海岸）；
  /// 换到暗夜 / 经典且池子仍是出厂内容时，由 [withThemeStyle] 换成对应壁纸。
  static const defaultDarkWallpapers = <String>[
    'along_coast',
    'graphite',
    'neon',
    'terrain',
    'aurora',
    'cyber',
    'nebula',
  ];

  /// 出厂壁纸：液态玻璃 / 零界 → 沿途海岸，暗夜 → 极境流缎，经典 → 丝绒鎏金。
  static const themeWallpaperDefaults = <String, String>{
    'blueGlass': 'along_coast',
    'nocturne': 'live_horizon',
    'classic': 'live_velvet',
    'zeroEdge': 'along_coast',
  };

  static const themePairedWallpaperIds = <String>{
    'along_coast',
    'live_starrails',
    'live_horizon',
    'live_velvet',
  };

  static String defaultWallpaperForTheme(String themeStyle) =>
      themeWallpaperDefaults[themeStyle] ?? 'along_coast';
  static const defaultHomePages = ['minusOne', 'main'];
  static const int bootPageDefault = -3;
  static const int bootPageMinusOne = -2;
  static const int bootPageLast = -1;
  static const defaultDesktopName = 'LYNK & CO / 05';
  static String normalizeDesktopName(Object? value) {
    final name =
        value is String ? value.replaceAll(RegExp(r'[\r\n]'), ' ').trim() : '';
    return name.isEmpty
        ? defaultDesktopName
        : String.fromCharCodes(name.runes.take(24));
  }

  final String mode,
      themeStyle,
      palette,
      custom,
      pageTransition,
      spectrumStyle,
      desktopName,
      wallpaper,
      wallpaperPath,
      nightWallpaper,
      nightWallpaperPath;
  final String dockSize;
  final String dockHeight;
  final String dockLayout;
  double get dockHeightPx => switch (dockHeight) {
        'tall' => 112.0,
        'oem' => 136.0,
        _ => 96.0,
      };
  final bool dockBackground;
  final double radius;
  final double? wallpaperLuminance;
  final double? nightWallpaperLuminance;
  final bool glass;

  /// 零界的 1px 建筑分界线。关闭后卡片改成无缝色阶拼接，圆角偏好仍原样保留。
  final bool zeroEdgeHairline;

  /// 液态玻璃主题下的「动态高光」：开启动态壁纸时随底层光感缓慢呼吸微移，
  /// 并响应桌面划屏与点击微移边缘高光；静态壁纸空闲时保持 0fps 休眠。
  final bool liquidOpticsMotion;
  final bool wallpaperOverlay;
  final bool dualWallpaper;
  final bool wallpaperCarousel;
  final int wallpaperCarouselMinutes;
  final int? wallpaperCarouselSeconds;
  final String wallpaperTransition;
  final List<String> carouselWallpapers;

  int get effectiveCarouselSeconds =>
      (wallpaperCarouselSeconds ?? (wallpaperCarouselMinutes * 60))
          .clamp(15, 86400);

  static String formatCarouselDuration(int seconds) {
    if (seconds < 60) return '${seconds}秒';
    return '${seconds ~/ 60}分钟';
  }

  final bool dockMusicProgressBackground;

  /// 底栏音乐进度条的显示样式。
  ///
  /// `'auto'` 表示未人工指定，按当前主题自动套用默认样式（液态玻璃 → 液态弯月，
  /// 暗夜 → 暗夜流体，经典 → 经典流光）；用户一旦显式选择任意样式，切换主题不再覆盖。
  static const List<String> dockMusicProgressStyles = [
    'auto',
    'meniscusLens',
    'causticSilk',
    'crystalBevel',
    'fluid',
    'prismWave',
    'gradient',
  ];

  static const List<(String id, String shortLabel, String fullLabel)>
      dockMusicProgressStyleOptions = [
    ('meniscusLens', '液态弯月', '液态弯月'),
    ('causticSilk', '水纹焦散', '水纹焦散'),
    ('crystalBevel', '水晶光导', '水晶光导'),
    ('fluid', '暗夜流体', '暗夜流体'),
    ('prismWave', '棱镜水波', '棱镜水波'),
    ('gradient', '经典流光', '经典流光'),
  ];

  static String defaultDockMusicProgressStyleForTheme(String themeStyle) =>
      switch (themeStyle) {
        'blueGlass' => 'meniscusLens',
        'nocturne' => 'fluid',
        'zeroEdge' => 'gradient',
        _ => 'gradient',
      };

  static String dockMusicProgressStyleLabel(String styleId,
      {bool short = false}) {
    for (final (id, shortLabel, fullLabel) in dockMusicProgressStyleOptions) {
      if (id == styleId) return short ? shortLabel : fullLabel;
    }
    return short ? '液态弯月' : '液态弯月';
  }

  /// 底栏音乐的「烟雾流体」进度（兼容旧配置的布尔值；新配置统一由 [dockMusicProgressStyle] 控制）。
  final bool dockMusicFluid;
  final String dockMusicProgressStyle;
  final bool dockMusicVisual;

  /// 底栏音乐工具条是否显示歌词行（默认关闭：关闭时歌曲信息区上行显示歌名、下行显示歌手）。
  final bool dockMusicLyrics;

  /// 底栏音乐控制条右侧独立的快捷应用列表（与桌面/负一屏快捷应用卡片数据独立，最多 6 个）。
  static const int maxDockShortcuts = 6;
  final List<String> dockShortcutApps;
  final bool borderBeam;

  /// 铺满档 / 播放器的背景用当前曲目封面模糊图，而不是玻璃底。
  ///
  /// 只影响铺满的那张音乐卡（点卡片进去的整页），桌面上的小卡不受影响：
  /// 小卡用封面当底会脏，也和其它卡的玻璃观感不统一。
  final bool artworkBackdrop;

  /// 开机落在第几页：`-1` 表示「上次停留」，`-2` 表示「负一屏」，`-3` 表示「跟随默认主屏」，
  /// 其余是 0 起的常规页索引。
  final int bootPage;

  /// 是否启用负一屏（壁纸专属屏，位于主屏左侧）。
  final bool minusOneEnabled;

  /// 默认主屏（按 HOME 键与「跟随默认主屏」开机落点）：`'main'` 或 `'minusOne'`。
  final String defaultHomePage;

  /// 是否已完成或跳过负一屏首次操作引导蒙版教程。
  final bool minusOneGuideSeen;

  /// 空闲自动屏保配置（默认开启、负一屏纯净、1 分钟超时、3-2-1 动效倒计时）。
  final ScreenSaverConfig screenSaver;
  const Appearance(
      {this.desktopName = defaultDesktopName,
      this.mode = 'system',
      this.themeStyle = 'blueGlass',
      this.palette = 'mint',
      this.custom = '#38A4A0',
      this.radius = 24,
      this.glass = true,
      this.zeroEdgeHairline = true,
      this.liquidOpticsMotion = true,
      this.wallpaperOverlay = false,
      this.dockMusicProgressBackground = true,
      this.dockMusicFluid = true,
      this.dockMusicProgressStyle = 'auto',
      // 底栏音乐条的频谱与歌词默认关闭（用户 2026-12-11）：
      // 默认只留封面、歌名/歌手跑马灯与播放控制。
      this.dockMusicVisual = false,
      this.dockMusicLyrics = false,
      this.dockShortcutApps = const [],
      this.borderBeam = false,
      this.artworkBackdrop = true,
      this.bootPage = -1,
      this.minusOneEnabled = true,
      this.defaultHomePage = 'minusOne',
      this.minusOneGuideSeen = false,
      this.screenSaver = const ScreenSaverConfig(),
      this.pageTransition = 'slide',
      this.spectrumStyle = 'segments',
      this.wallpaper = 'along_coast',
      this.wallpaperPath = '',
      this.dualWallpaper = false,
      this.nightWallpaper = 'along_coast',
      this.nightWallpaperPath = '',
      this.nightWallpaperLuminance,
      this.wallpaperCarousel = true,
      this.wallpaperCarouselMinutes = 1,
      this.wallpaperCarouselSeconds = 30,
      this.wallpaperTransition = 'zoom',
      this.carouselWallpapers = defaultDarkWallpapers,
      this.dockSize = 'large',
      this.dockHeight = 'standard',
      this.dockLayout = 'floating',
      this.dockBackground = false,
      this.wallpaperLuminance});
  static List<String> normalizeDockShortcutApps(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<String>()
        .where((id) => id.isNotEmpty && id.length <= 512)
        .toSet()
        .take(maxDockShortcuts)
        .toList(growable: false);
  }

  static String normalizeDefaultHomePage(Object? raw) {
    final text = raw?.toString() ?? '';
    if (text == 'minusOne') return 'minusOne';
    if (text == 'main' || text == 'page-0') return 'main';
    if (text.startsWith('page-')) {
      final idx = int.tryParse(text.substring(5));
      if (idx != null && idx >= 1 && idx < 20) return 'page-$idx';
    }
    return 'minusOne';
  }

  static String defaultHomePageId(int logicalPage) {
    if (logicalPage < 0) return 'minusOne';
    if (logicalPage == 0) return 'main';
    return 'page-${logicalPage.clamp(1, 19)}';
  }

  int resolveDefaultPageIndex({
    required bool minusOneEnabled,
    required int pageCount,
  }) {
    if (defaultHomePage == 'minusOne') return minusOneEnabled ? -1 : 0;
    if (defaultHomePage.startsWith('page-')) {
      final idx = int.tryParse(defaultHomePage.substring(5));
      if (idx != null && idx >= 0) {
        final maxPage = pageCount > 0 ? pageCount - 1 : 0;
        return idx.clamp(0, maxPage);
      }
    }
    return 0;
  }

  factory Appearance.fromJson(Map<String, dynamic> json) => Appearance(
        desktopName: normalizeDesktopName(json['desktopName']),
        themeStyle: themeStyles.contains(json['themeStyle'])
            ? json['themeStyle']
            : 'blueGlass',
        mode: ['smart', 'system', 'light', 'dark'].contains(json['mode'])
            ? json['mode']
            : 'system',
        palette: [...accentPresets.map((p) => p.id), 'custom']
                .contains(json['palette'])
            ? json['palette']
            : 'mint',
        custom: RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch('${json['custom']}')
            ? json['custom']
            : '#38A4A0',
        radius: json['radius'] is num
            ? (json['radius'] as num).toDouble().clamp(0, 48)
            : 28,
        glass: json['glass'] == true,
        zeroEdgeHairline: json['zeroEdgeHairline'] is bool
            ? json['zeroEdgeHairline'] as bool
            : true,
        liquidOpticsMotion: json['liquidOpticsMotion'] is bool
            ? json['liquidOpticsMotion'] as bool
            : true,
        wallpaperOverlay: json['wallpaperOverlay'] == true,
        dockMusicProgressBackground: json['dockMusicProgressBackground'] is bool
            ? json['dockMusicProgressBackground'] as bool
            : true,
        dockMusicFluid: json['dockMusicFluid'] is bool
            ? json['dockMusicFluid'] as bool
            : true,
        dockMusicProgressStyle:
            dockMusicProgressStyles.contains(json['dockMusicProgressStyle'])
                ? json['dockMusicProgressStyle'] as String
                : 'auto',
        dockMusicVisual: json['dockMusicVisual'] is bool
            ? json['dockMusicVisual'] as bool
            : false,
        dockMusicLyrics: json['dockMusicLyrics'] is bool
            ? json['dockMusicLyrics'] as bool
            : false,
        dockShortcutApps: normalizeDockShortcutApps(json['dockShortcutApps']),
        borderBeam: json['borderBeam'] == true,
        artworkBackdrop: json['artworkBackdrop'] is bool
            ? json['artworkBackdrop'] as bool
            : true,
        // 非法值一律回落到「上次停留」，而不是第 1 页：宁可保持默认语义，
        // 也不要把一个读不懂的数字当成用户的明确选择。
        bootPage: json['bootPage'] is num
            ? (json['bootPage'] as num).toInt().clamp(bootPageDefault, 19)
            : bootPageLast,
        minusOneEnabled: json['minusOneEnabled'] is bool
            ? json['minusOneEnabled'] as bool
            : true,
        defaultHomePage: normalizeDefaultHomePage(json['defaultHomePage']),
        minusOneGuideSeen: json['minusOneGuideSeen'] == true,
        pageTransition: normalizePageEffect(json['pageTransition']),
        spectrumStyle: spectrumStyles.contains(json['spectrumStyle'])
            ? json['spectrumStyle']
            : 'bars',
        wallpaper: [...wallpaperPresets.map((item) => item.id), 'custom']
                .contains(json['wallpaper'])
            ? json['wallpaper']
            : 'gradient',
        wallpaperPath: json['wallpaperPath'] is String &&
                (json['wallpaperPath'] as String).length <= 1024
            ? json['wallpaperPath']
            : '',
        dualWallpaper: json['dualWallpaper'] == true,
        nightWallpaper: [...wallpaperPresets.map((item) => item.id), 'custom']
                .contains(json['nightWallpaper'])
            ? json['nightWallpaper']
            : 'graphite',
        nightWallpaperPath: json['nightWallpaperPath'] is String &&
                (json['nightWallpaperPath'] as String).length <= 1024
            ? json['nightWallpaperPath']
            : '',
        nightWallpaperLuminance: json['nightWallpaperLuminance'] is num
            ? (json['nightWallpaperLuminance'] as num).toDouble().clamp(0, 1)
            : null,
        wallpaperCarousel: json['wallpaperCarousel'] == true,
        wallpaperCarouselMinutes: json['wallpaperCarouselMinutes'] is num
            ? (json['wallpaperCarouselMinutes'] as num).toInt().clamp(1, 1440)
            : 30,
        wallpaperCarouselSeconds: json['wallpaperCarouselSeconds'] is num
            ? (json['wallpaperCarouselSeconds'] as num).toInt().clamp(15, 86400)
            : null,
        wallpaperTransition:
            normalizeWallpaperTransition(json['wallpaperTransition']),
        carouselWallpapers: json['carouselWallpapers'] is List
            ? (json['carouselWallpapers'] as List)
                .whereType<String>()
                .where((item) =>
                    item.isNotEmpty &&
                    item != 'live_contour' &&
                    item.length <= 1024)
                .take(24)
                .toList(growable: false)
            : const [],
        dockSize:
            dockSizes.contains(json['dockSize']) ? json['dockSize'] : 'large',
        dockHeight: dockHeights.contains(json['dockHeight'])
            ? json['dockHeight']
            : 'standard',
        dockLayout: dockLayouts.contains(json['dockLayout'])
            ? json['dockLayout'] as String
            : 'floating',
        dockBackground: json['dockBackground'] == true,
        wallpaperLuminance: json['wallpaperLuminance'] is num
            ? (json['wallpaperLuminance'] as num).toDouble().clamp(0, 1)
            : null,
        screenSaver: ScreenSaverConfig.fromJson(json['screenSaver']),
      );
  Appearance copyWith(
          {String? desktopName,
          String? themeStyle,
          String? mode,
          String? palette,
          String? custom,
          double? radius,
          bool? glass,
          bool? zeroEdgeHairline,
          bool? liquidOpticsMotion,
          bool? wallpaperOverlay,
          bool? dockMusicProgressBackground,
          bool? dockMusicFluid,
          String? dockMusicProgressStyle,
          bool? dockMusicVisual,
          bool? dockMusicLyrics,
          List<String>? dockShortcutApps,
          bool? borderBeam,
          bool? artworkBackdrop,
          String? pageTransition,
          String? spectrumStyle,
          String? wallpaper,
          String? wallpaperPath,
          bool? dualWallpaper,
          String? nightWallpaper,
          String? nightWallpaperPath,
          double? nightWallpaperLuminance,
          bool? wallpaperCarousel,
          int? wallpaperCarouselMinutes,
          int? wallpaperCarouselSeconds,
          String? wallpaperTransition,
          List<String>? carouselWallpapers,
          String? dockSize,
          String? dockHeight,
          String? dockLayout,
          bool? dockBackground,
          int? bootPage,
          bool? minusOneEnabled,
          String? defaultHomePage,
          bool? minusOneGuideSeen,
          ScreenSaverConfig? screenSaver,
          double? wallpaperLuminance}) =>
      Appearance(
          desktopName: normalizeDesktopName(desktopName ?? this.desktopName),
          themeStyle: themeStyle ?? this.themeStyle,
          mode: mode ?? this.mode,
          palette: palette ?? this.palette,
          custom: custom ?? this.custom,
          radius: (radius ?? this.radius).clamp(0, 48),
          glass: glass ?? this.glass,
          zeroEdgeHairline: zeroEdgeHairline ?? this.zeroEdgeHairline,
          liquidOpticsMotion: liquidOpticsMotion ?? this.liquidOpticsMotion,
          wallpaperOverlay: wallpaperOverlay ?? this.wallpaperOverlay,
          dockMusicProgressBackground:
              dockMusicProgressBackground ?? this.dockMusicProgressBackground,
          dockMusicFluid: dockMusicFluid ?? this.dockMusicFluid,
          dockMusicProgressStyle:
              dockMusicProgressStyles.contains(dockMusicProgressStyle)
                  ? dockMusicProgressStyle!
                  : this.dockMusicProgressStyle,
          dockMusicVisual: dockMusicVisual ?? this.dockMusicVisual,
          dockMusicLyrics: dockMusicLyrics ?? this.dockMusicLyrics,
          dockShortcutApps: dockShortcutApps != null
              ? normalizeDockShortcutApps(dockShortcutApps)
              : this.dockShortcutApps,
          borderBeam: borderBeam ?? this.borderBeam,
          artworkBackdrop: artworkBackdrop ?? this.artworkBackdrop,
          bootPage: (bootPage ?? this.bootPage).clamp(bootPageDefault, 19),
          minusOneEnabled: minusOneEnabled ?? this.minusOneEnabled,
          defaultHomePage: defaultHomePage != null
              ? normalizeDefaultHomePage(defaultHomePage)
              : this.defaultHomePage,
          minusOneGuideSeen: minusOneGuideSeen ?? this.minusOneGuideSeen,
          screenSaver: screenSaver ?? this.screenSaver,
          pageTransition: pageTransition ?? this.pageTransition,
          spectrumStyle: spectrumStyles.contains(spectrumStyle)
              ? spectrumStyle!
              : this.spectrumStyle,
          wallpaper: wallpaper ?? this.wallpaper,
          wallpaperPath: wallpaperPath ?? this.wallpaperPath,
          dualWallpaper: dualWallpaper ?? this.dualWallpaper,
          nightWallpaper: nightWallpaper ?? this.nightWallpaper,
          nightWallpaperPath: nightWallpaperPath ?? this.nightWallpaperPath,
          nightWallpaperLuminance:
              nightWallpaperLuminance ?? this.nightWallpaperLuminance,
          wallpaperCarousel: wallpaperCarousel ?? this.wallpaperCarousel,
          wallpaperCarouselMinutes:
              (wallpaperCarouselMinutes ?? this.wallpaperCarouselMinutes)
                  .clamp(1, 1440),
          wallpaperCarouselSeconds: wallpaperCarouselSeconds != null
              ? wallpaperCarouselSeconds.clamp(15, 86400)
              : (wallpaperCarouselMinutes != null
                  ? (wallpaperCarouselMinutes.clamp(1, 1440) * 60)
                  : this.wallpaperCarouselSeconds),
          wallpaperTransition: wallpaperTransition != null
              ? normalizeWallpaperTransition(wallpaperTransition)
              : this.wallpaperTransition,
          carouselWallpapers: carouselWallpapers ?? this.carouselWallpapers,
          dockSize: dockSizes.contains(dockSize) ? dockSize! : this.dockSize,
          dockHeight: dockHeights.contains(dockHeight)
              ? dockHeight!
              : this.dockHeight,
          dockLayout:
              dockLayouts.contains(dockLayout) ? dockLayout! : this.dockLayout,
          dockBackground: dockBackground ?? this.dockBackground,
          wallpaperLuminance: wallpaperLuminance ?? this.wallpaperLuminance);
  Map<String, dynamic> toJson() => {
        'desktopName': desktopName,
        'themeStyle': themeStyle,
        'mode': mode,
        'palette': palette,
        'custom': custom,
        'radius': radius.round(),
        'glass': glass,
        'zeroEdgeHairline': zeroEdgeHairline,
        if (!liquidOpticsMotion) 'liquidOpticsMotion': false,
        'wallpaperOverlay': wallpaperOverlay,
        'dockMusicProgressBackground': dockMusicProgressBackground,
        'dockMusicFluid': dockMusicFluid,
        if (dockMusicProgressStyle != 'auto')
          'dockMusicProgressStyle': dockMusicProgressStyle,
        'dockMusicVisual': dockMusicVisual,
        'dockMusicLyrics': dockMusicLyrics,
        if (dockShortcutApps.isNotEmpty) 'dockShortcutApps': dockShortcutApps,
        'borderBeam': borderBeam,
        'artworkBackdrop': artworkBackdrop,
        'bootPage': bootPage,
        if (!minusOneEnabled) 'minusOneEnabled': false,
        'defaultHomePage': defaultHomePage,
        if (minusOneGuideSeen) 'minusOneGuideSeen': true,
        'pageTransition': pageTransition,
        'spectrumStyle': spectrumStyle,
        'wallpaper': wallpaper,
        'dockSize': dockSize,
        'dockHeight': dockHeight,
        'dockLayout': dockLayout,
        if (dockBackground) 'dockBackground': true,
        if (wallpaperPath.isNotEmpty) 'wallpaperPath': wallpaperPath,
        if (wallpaperLuminance != null)
          'wallpaperLuminance': wallpaperLuminance,
        if (dualWallpaper) 'dualWallpaper': true,
        if (dualWallpaper) 'nightWallpaper': nightWallpaper,
        if (dualWallpaper && nightWallpaperPath.isNotEmpty)
          'nightWallpaperPath': nightWallpaperPath,
        if (dualWallpaper && nightWallpaperLuminance != null)
          'nightWallpaperLuminance': nightWallpaperLuminance,
        'wallpaperCarousel': wallpaperCarousel,
        if (wallpaperCarousel)
          'wallpaperCarouselMinutes': wallpaperCarouselMinutes,
        if (wallpaperCarousel && wallpaperCarouselSeconds != null)
          'wallpaperCarouselSeconds': wallpaperCarouselSeconds,
        if (wallpaperTransition != 'fade')
          'wallpaperTransition': wallpaperTransition,
        if (carouselWallpapers.isNotEmpty)
          'carouselWallpapers': carouselWallpapers,
        if (screenSaver != const ScreenSaverConfig())
          'screenSaver': screenSaver.toJson(),
      };

  /// 切换主题样式。当前壁纸（以及夜间槽、出厂轮播池的首张）若仍是某一套
  /// 主题的出厂壁纸，就换成新主题的搭配；用户另选过的壁纸保持不动。
  Appearance withThemeStyle(String themeStyle) {
    final style =
        themeStyles.contains(themeStyle) ? themeStyle : this.themeStyle;
    final paired = defaultWallpaperForTheme(style);
    final pool = _isFactoryCarouselPool(carouselWallpapers)
        ? <String>[paired, ...defaultDarkWallpapers.skip(1)]
        : carouselWallpapers;
    return copyWith(
      themeStyle: style,
      wallpaper:
          themePairedWallpaperIds.contains(wallpaper) ? paired : wallpaper,
      nightWallpaper: themePairedWallpaperIds.contains(nightWallpaper)
          ? paired
          : nightWallpaper,
      carouselWallpapers: pool,
      // 零界从设置里切进来时铺满底栏。fromJson / copyWith 不改用户存过的 dockLayout，
      // 圆角偏好也留在 Appearance.radius 里，只在 SurfaceStyle 里解析成 0。
      dockLayout: style == 'zeroEdge' ? 'full' : dockLayout,
    );
  }

  static bool _isFactoryCarouselPool(List<String> pool) {
    if (pool.length != defaultDarkWallpapers.length) return false;
    if (!themePairedWallpaperIds.contains(pool.first)) return false;
    for (var i = 1; i < pool.length; i++) {
      if (pool[i] != defaultDarkWallpapers[i]) return false;
    }
    return true;
  }

  bool get dockMusicProgressStyleIsAuto => dockMusicProgressStyle == 'auto';

  String get effectiveDockMusicProgressStyle {
    if (dockMusicProgressStyle != 'auto' &&
        dockMusicProgressStyles.contains(dockMusicProgressStyle)) {
      return dockMusicProgressStyle;
    }
    if (!dockMusicFluid && themeStyle == 'nocturne') {
      return 'gradient';
    }
    return defaultDockMusicProgressStyleForTheme(themeStyle);
  }

  WallpaperPreset? get wallpaperPreset => presetById(wallpaper);

  static WallpaperPreset? presetById(String id) {
    for (final preset in wallpaperPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  /// 当前生效的壁纸 ID（开启日夜双槽时，夜间态自动切到夜间槽位）。
  String effectiveWallpaper(bool dark) =>
      dualWallpaper && dark ? nightWallpaper : wallpaper;

  /// 当前生效的自定义壁纸本地路径。
  String effectiveWallpaperPath(bool dark) =>
      dualWallpaper && dark ? nightWallpaperPath : wallpaperPath;

  /// 当前生效的自定义壁纸亮度。
  double? effectiveWallpaperLuminance(bool dark) =>
      dualWallpaper && dark ? nightWallpaperLuminance : wallpaperLuminance;

  WallpaperPreset? effectiveWallpaperPreset(bool dark) =>
      presetById(effectiveWallpaper(dark));

  bool get usesBackdropBlur => glass;

  /// 暗夜原本是纯深色体系，不跟随明暗；现在它有浅色形态（同一套造型 +
  /// 透明玻璃，见 [Nocturne.cardGlassLight]），所以 mode 重新生效：
  /// dark / light 强制，smart / system 跟随壁纸与系统。
  bool isDark(bool systemDark) =>
      mode == 'dark' || ({'smart', 'system'}.contains(mode) && systemDark);
  bool backgroundIsDark(bool systemDark) {
    final dark = isDark(systemDark);
    final activeId = effectiveWallpaper(dark);
    if (activeId == 'gradient') return dark;
    // 深色主题下开启「叠加主题渐变」会把照片压暗成深蓝底，文字须保持浅色。
    if (dark && wallpaperOverlay) return true;
    if (activeId == 'custom') {
      final lum = effectiveWallpaperLuminance(dark);
      return lum == null ? dark : lum < .48;
    }
    return effectiveWallpaperPreset(dark)?.dark ?? dark;
  }

  Color seed() => palette == 'custom'
      ? Color(0xFF000000 | int.parse(custom.substring(1), radix: 16))
      : accentPresets.firstWhere((p) => p.id == palette).seed;

  /// 墨色强调色的本体。
  ///
  /// 预设直接读表（board 09 逐色标定）。**自定义必须按 HSL 算**，不能再用
  /// `Color.lerp(seed, white, .42)`：以正红 `#D42A2A` 为例，往白里插 42% 会
  /// 得到 `#E68383`——明度从 .50 顶到 .71、HSV 彩度从 .80 掉到 .43，屏幕上
  /// 就是一块浅粉，跟稿子里那一档饱和的红完全不是一回事（HSL 的 s 看着只差
  /// .01，所以不能拿它当判据）。
  ///
  /// sim 的自定义色相是 `hslTriple(h,62,56)` 一套四件套（见 simulator.html
  /// `:7156`），这里取同一套色相与饱和度，只按明暗态调明度——暗底对齐预设
  /// `dark`（#71E4CE 量级，l≈.66），浅底对齐 `light`（l≈.26）。
  Color accent(bool dark) {
    if (palette == 'custom') {
      final h = HSLColor.fromColor(seed()).hue;
      return HSLColor.fromAHSL(1, h, dark ? .82 : .86, dark ? .64 : .48)
          .toColor();
    }
    final p = accentPresets.firstWhere((p) => p.id == palette);
    return dark ? p.dark : p.light;
  }
}
