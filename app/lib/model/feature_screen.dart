import 'package:flutter/material.dart';

import 'traffic_light.dart';
import 'vehicle_data.dart';

/// Display mode and customization settings for UNI特色屏.
///
/// The feature screen defaults to [modeTwinDial] (Plan A classic twin-dial
/// framing the OEM left speed/ACC zone), and can switch live between
/// [modeTwinDial] (双炮筒), [modeMegaDial] (大炮筒 concentric dual-ring),
/// and [modeScreensaver] (屏保).
class FeatureScreenConfig {
  static const modeTwinDial = 'twinDial';
  static const modeMegaDial = 'megaDial';
  static const modeMinimalGt = 'minimalGt';
  static const modeScreensaver = 'screensaver';
  static const modes = <String>[
    modeTwinDial,
    modeMegaDial,
    modeMinimalGt,
    modeScreensaver,
  ];

  static const themeGold = 'gold';
  static const themeBlue = 'blue';
  static const themeRed = 'red';
  static const themeGreen = 'green';
  static const themeDriveMode = 'driveMode';
  static const themes = <String>[
    themeGold,
    themeBlue,
    themeRed,
    themeGreen,
    themeDriveMode,
  ];

  static const wallpaperCarbon = 'carbon';
  static const wallpaperDesktop = 'desktop';
  static const wallpaperGrid = 'grid';
  static const wallpaperAurora = 'aurora';
  static const wallpaperBlack = 'black';
  static const wallpaperMetal = 'metal';
  static const wallpapers = <String>[
    wallpaperCarbon,
    wallpaperDesktop,
    wallpaperGrid,
    wallpaperAurora,
    wallpaperBlack,
    wallpaperMetal,
  ];

  static const spectrumRadial = 'radial';
  static const spectrumHorizon = 'horizon';
  static const spectrumOff = 'off';
  static const spectrumStyles = <String>[
    spectrumRadial,
    spectrumHorizon,
    spectrumOff,
  ];

  static const navHud = 'hud';
  static const navInset = 'inset';
  static const navBackdrop = 'backdrop';
  static const navOff = 'off';
  static const navFusionModes = <String>[navHud, navInset, navBackdrop, navOff];

  static const outerSpeed = 'speed';
  static const outerRange = 'range';
  static const outerModes = <String>[outerSpeed, outerRange];

  static const centerCar = 'car';
  static const centerLyrics = 'lyrics';
  static const centerNav = 'nav';
  static const centerSlots = <String>[centerCar, centerLyrics, centerNav];

  static const rightTrip = 'trip';
  static const rightMusic = 'music';
  static const rightTpms = 'tpms';
  static const rightTelemetry = 'telemetry';
  static const rightNav = 'nav';
  static const rightGmeter = 'gmeter';
  static const rightLyrics = 'lyrics';
  static const twinRightSlots = <String>[rightTrip, rightMusic, rightTpms];
  static const megaRightSlots = <String>[
    rightTelemetry,
    rightTpms,
    rightNav,
    rightLyrics,
  ];

  // Authentic extracted OEM car model assets (05+ / 05 / 01)
  static const carModelAuto = 'auto';
  static const carModel05p = '05+';
  static const carModel05 = '05';
  static const carModel01 = '01';
  static const carModels = <String>[
    carModelAuto,
    carModel05p,
    carModel05,
    carModel01,
  ];

  static const carStylePhoto = 'photo';
  static const carStyleXray = 'xray';
  static const carStyles = <String>[carStylePhoto, carStyleXray];

  static const double minAlignOffset = -0.12;
  static const double maxAlignOffset = 0.12;
  static const double minDialScale = 0.80;
  static const double maxDialScale = 1.15;

  final String mode;
  final String theme;
  final bool syncQnxTheme;
  final String outerMode;
  final String centerSlot;
  final String rightSlot;
  final double leftAlignX;
  final double leftAlignY;
  final double rightAlignX;
  final double dialScale;
  final String wallpaper;
  final String spectrumStyle;
  final bool showIntegratedLyrics;
  final bool alwaysShowTrafficLight;
  final String navFusionMode;
  final String carModel;
  final String carStyle;

  const FeatureScreenConfig({
    this.mode = modeTwinDial,
    this.theme = themeGold,
    this.syncQnxTheme = true,
    this.outerMode = outerSpeed,
    this.centerSlot = centerCar,
    this.rightSlot = rightTrip,
    this.leftAlignX = 0.0,
    this.leftAlignY = 0.0,
    this.rightAlignX = 0.0,
    this.dialScale = 1.0,
    this.wallpaper = wallpaperCarbon,
    this.spectrumStyle = spectrumRadial,
    this.showIntegratedLyrics = true,
    this.alwaysShowTrafficLight = false,
    this.navFusionMode = navHud,
    this.carModel = carModelAuto,
    this.carStyle = carStylePhoto,
  });

  static String normalizeMode(Object? raw) {
    final s = raw?.toString() ?? '';
    return modes.contains(s) ? s : modeTwinDial;
  }

  static String normalizeTheme(Object? raw) {
    final s = raw?.toString() ?? '';
    return themes.contains(s) ? s : themeGold;
  }

  static String normalizeOuterMode(Object? raw) {
    final s = raw?.toString() ?? '';
    return outerModes.contains(s) ? s : outerSpeed;
  }

  static String normalizeCenterSlot(Object? raw) {
    final s = raw?.toString() ?? '';
    return centerSlots.contains(s) ? s : centerCar;
  }

  static String normalizeRightSlot(Object? raw, {String mode = modeTwinDial}) {
    final s = raw?.toString() ?? '';
    if (mode == modeMegaDial) {
      if (megaRightSlots.contains(s) || s == rightLyrics || s == rightGmeter) {
        return s;
      }
      return rightTelemetry;
    }
    return twinRightSlots.contains(s) ? s : rightTrip;
  }

  static String normalizeCarModel(Object? raw) {
    final s = raw?.toString() ?? '';
    return carModels.contains(s) ? s : carModelAuto;
  }

  static String normalizeCarStyle(Object? raw) {
    final s = raw?.toString() ?? '';
    return carStyles.contains(s) ? s : carStylePhoto;
  }

  static String carModelLabel(String model) => switch (normalizeCarModel(model)) {
        carModel05p => '05+ 探索绿',
        carModel05 => '05 银灰',
        carModel01 => '01 (CX11)',
        _ => '自动跟随',
      };

  static String carStyleLabel(String style) =>
      normalizeCarStyle(style) == carStyleXray ? '透视能流' : '实体车模';

  static String resolveCarModel(String carModel, String theme) {
    final normalized = normalizeCarModel(carModel);
    if (normalized != carModelAuto) return normalized;
    return normalizeTheme(theme) == themeGreen ? carModel05p : carModel05;
  }

  static String frontCarAsset({
    required String carModel,
    required String carStyle,
    required String theme,
    String energyFlowKind = 'idle',
    String driveMode = '',
  }) {
    final model = resolveCarModel(carModel, theme);
    final useXray = normalizeCarStyle(carStyle) == carStyleXray;
    if (model == carModel01) {
      if (useXray) {
        return energyFlowKind == 'discharge' ||
                driveMode.toUpperCase().contains('PURE')
            ? 'assets/art/cluster-01-xray-pure.webp'
            : 'assets/art/cluster-01-xray-power.webp';
      }
      return 'assets/art/cluster-01-front.webp';
    }
    if (useXray) {
      final dm = driveMode.toUpperCase();
      if (dm.contains('RACE') || dm.contains('SPORT')) {
        return 'assets/art/cluster-05-xray-race.webp';
      }
      if (energyFlowKind == 'discharge' && dm.contains('PURE')) {
        return 'assets/art/cluster-05-xray-pure.webp';
      }
      if (energyFlowKind == 'engine' || dm.contains('POWER')) {
        return 'assets/art/cluster-05-xray-power.webp';
      }
      return 'assets/art/cluster-05-xray-hybrid.webp';
    }
    return model == carModel05p
        ? 'assets/art/cluster-05p-front.webp'
        : 'assets/art/cluster-05-front.webp';
  }

  static String topCarAsset({
    required String carModel,
    required String theme,
  }) {
    final model = resolveCarModel(carModel, theme);
    return model == carModel01
        ? 'assets/art/cluster-01-top.webp'
        : 'assets/art/cluster-05p-top.webp';
  }

  static String normalizeWallpaper(Object? raw) {
    final s = raw?.toString() ?? '';
    return wallpapers.contains(s) ? s : wallpaperCarbon;
  }

  static String normalizeSpectrumStyle(Object? raw) {
    final s = raw?.toString() ?? '';
    return spectrumStyles.contains(s) ? s : spectrumRadial;
  }

  static String normalizeNavFusionMode(Object? raw) {
    final s = raw?.toString() ?? '';
    return navFusionModes.contains(s) ? s : navHud;
  }

  static String navFusionLabel(String mode) =>
      switch (normalizeNavFusionMode(mode)) {
        navInset => '共享小地图',
        navBackdrop => '地图暗化底',
        navOff => '关闭',
        _ => '矢量引导',
      };

  static double clampOffset(Object? raw) {
    final n = raw is num
        ? raw.toDouble()
        : double.tryParse(raw?.toString() ?? '') ?? 0.0;
    if (!n.isFinite) return 0.0;
    return n.clamp(minAlignOffset, maxAlignOffset).toDouble();
  }

  static double clampScale(Object? raw) {
    final n = raw is num
        ? raw.toDouble()
        : double.tryParse(raw?.toString() ?? '') ?? 1.0;
    if (!n.isFinite) return 1.0;
    return n.clamp(minDialScale, maxDialScale).toDouble();
  }

  static String modeLabel(String mode) => switch (normalizeMode(mode)) {
        modeMegaDial => '大炮筒',
        modeMinimalGt => '极简超跑',
        modeScreensaver => '屏保',
        _ => '双炮筒',
      };

  static String modeDescription(String mode) => switch (normalizeMode(mode)) {
        modeMegaDial => '外环码表里程 · 内环电/油双弧 · 右侧大红绿灯 + 4 态右翼',
        modeMinimalGt => '左车模光弧 · 中声波歌词 · 右极简细条遥测',
        modeScreensaver => '跟随壁纸屏保样式实时同步',
        _ => '左圆借壳原厂车速 · 右圆综合续航与双能耗（零假转速）',
      };

  static String themeLabel(String theme) => switch (normalizeTheme(theme)) {
        themeBlue => '赛博蓝',
        themeRed => '赛道红',
        themeGreen => '05+ 性能绿',
        themeDriveMode => '随驾驶模式',
        _ => '香槟金',
      };

  static String wallpaperLabel(String wp) => switch (normalizeWallpaper(wp)) {
        wallpaperDesktop => '跟随桌面',
        wallpaperGrid => '赛道网格',
        wallpaperAurora => '极光渐变',
        wallpaperBlack => '纯黑深邃',
        wallpaperMetal => '拉丝暗钛',
        _ => '碳纤暗纹',
      };

  static String spectrumStyleLabel(String s) =>
      switch (normalizeSpectrumStyle(s)) {
        spectrumHorizon => '地平线',
        spectrumOff => '关闭',
        _ => '环绕外环',
      };

  static String outerModeLabel(String outer) =>
      normalizeOuterMode(outer) == outerRange ? '续航里程' : '0–260 码表';

  static String centerSlotLabel(String slot) => switch (normalizeCenterSlot(slot)) {
        centerLyrics => '歌词红绿灯',
        centerNav => '导航状态',
        _ => '车模光轨',
      };

  static String rightSlotLabel(String slot) => switch (slot) {
        rightMusic => '黑胶音乐',
        rightTpms => '安全态(胎压)',
        rightNav => '导航引导',
        rightTelemetry => '能耗舱',
        rightGmeter => 'G 值/工况',
        rightLyrics => '歌词',
        _ => 'Trip 续航',
      };

  factory FeatureScreenConfig.fromJson(Object? raw) {
    if (raw is! Map) return const FeatureScreenConfig();
    final mode = normalizeMode(raw['mode']);
    return FeatureScreenConfig(
      mode: mode,
      theme: normalizeTheme(raw['theme']),
      syncQnxTheme: raw['syncQnxTheme'] != false,
      outerMode: normalizeOuterMode(raw['outerMode']),
      centerSlot: normalizeCenterSlot(raw['centerSlot']),
      rightSlot: normalizeRightSlot(raw['rightSlot'], mode: mode),
      leftAlignX: clampOffset(raw['leftAlignX']),
      leftAlignY: clampOffset(raw['leftAlignY']),
      rightAlignX: clampOffset(raw['rightAlignX']),
      dialScale: clampScale(raw['dialScale']),
      wallpaper: normalizeWallpaper(raw['wallpaper']),
      spectrumStyle: normalizeSpectrumStyle(raw['spectrumStyle']),
      showIntegratedLyrics: raw['showIntegratedLyrics'] != false,
      alwaysShowTrafficLight: raw['alwaysShowTrafficLight'] == true,
      navFusionMode: normalizeNavFusionMode(raw['navFusionMode']),
      carModel: normalizeCarModel(raw['carModel']),
      carStyle: normalizeCarStyle(raw['carStyle']),
    );
  }

  /// Reads the active configuration injected by [FeatureScreenPresentation]
  /// into `native['featureScreen']`, falling back to [modeTwinDial].
  factory FeatureScreenConfig.fromNative(Map<String, dynamic> native) {
    final raw = native['featureScreen'];
    return FeatureScreenConfig.fromJson(raw);
  }

  FeatureScreenConfig copyWith({
    String? mode,
    String? theme,
    bool? syncQnxTheme,
    String? outerMode,
    String? centerSlot,
    String? rightSlot,
    double? leftAlignX,
    double? leftAlignY,
    double? rightAlignX,
    double? dialScale,
    String? wallpaper,
    String? spectrumStyle,
    bool? showIntegratedLyrics,
    bool? alwaysShowTrafficLight,
    String? navFusionMode,
    String? carModel,
    String? carStyle,
  }) {
    final nextMode = mode != null ? normalizeMode(mode) : this.mode;
    return FeatureScreenConfig(
      mode: nextMode,
      theme: theme != null ? normalizeTheme(theme) : this.theme,
      syncQnxTheme: syncQnxTheme ?? this.syncQnxTheme,
      outerMode:
          outerMode != null ? normalizeOuterMode(outerMode) : this.outerMode,
      centerSlot: centerSlot != null
          ? normalizeCenterSlot(centerSlot)
          : this.centerSlot,
      rightSlot: normalizeRightSlot(rightSlot ?? this.rightSlot, mode: nextMode),
      leftAlignX:
          leftAlignX != null ? clampOffset(leftAlignX) : this.leftAlignX,
      leftAlignY:
          leftAlignY != null ? clampOffset(leftAlignY) : this.leftAlignY,
      rightAlignX:
          rightAlignX != null ? clampOffset(rightAlignX) : this.rightAlignX,
      dialScale: dialScale != null ? clampScale(dialScale) : this.dialScale,
      wallpaper:
          wallpaper != null ? normalizeWallpaper(wallpaper) : this.wallpaper,
      spectrumStyle: spectrumStyle != null
          ? normalizeSpectrumStyle(spectrumStyle)
          : this.spectrumStyle,
      showIntegratedLyrics: showIntegratedLyrics ?? this.showIntegratedLyrics,
      alwaysShowTrafficLight:
          alwaysShowTrafficLight ?? this.alwaysShowTrafficLight,
      navFusionMode: navFusionMode != null
          ? normalizeNavFusionMode(navFusionMode)
          : this.navFusionMode,
      carModel: carModel != null ? normalizeCarModel(carModel) : this.carModel,
      carStyle: carStyle != null ? normalizeCarStyle(carStyle) : this.carStyle,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'theme': theme,
        'syncQnxTheme': syncQnxTheme,
        'outerMode': outerMode,
        'centerSlot': centerSlot,
        'rightSlot': rightSlot,
        'leftAlignX': leftAlignX,
        'leftAlignY': leftAlignY,
        'rightAlignX': rightAlignX,
        'dialScale': dialScale,
        'wallpaper': wallpaper,
        'spectrumStyle': spectrumStyle,
        'showIntegratedLyrics': showIntegratedLyrics,
        'alwaysShowTrafficLight': alwaysShowTrafficLight,
        'navFusionMode': navFusionMode,
        'carModel': carModel,
        'carStyle': carStyle,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FeatureScreenConfig &&
          other.mode == mode &&
          other.theme == theme &&
          other.syncQnxTheme == syncQnxTheme &&
          other.outerMode == outerMode &&
          other.centerSlot == centerSlot &&
          other.rightSlot == rightSlot &&
          other.leftAlignX == leftAlignX &&
          other.leftAlignY == leftAlignY &&
          other.rightAlignX == rightAlignX &&
          other.dialScale == dialScale &&
          other.wallpaper == wallpaper &&
          other.spectrumStyle == spectrumStyle &&
          other.showIntegratedLyrics == showIntegratedLyrics &&
          other.alwaysShowTrafficLight == alwaysShowTrafficLight &&
          other.navFusionMode == navFusionMode &&
          other.carModel == carModel &&
          other.carStyle == carStyle;

  @override
  int get hashCode => Object.hash(
        mode,
        theme,
        syncQnxTheme,
        outerMode,
        centerSlot,
        rightSlot,
        leftAlignX,
        leftAlignY,
        rightAlignX,
        dialScale,
        wallpaper,
        spectrumStyle,
        showIntegratedLyrics,
        alwaysShowTrafficLight,
        navFusionMode,
        carModel,
        carStyle,
      );
}

/// Visual palette synced with QNX `DM_FUNC_DIM_THEME_SET`.
@immutable
class FeatureDialPalette {
  final Color ringLight;
  final Color ringDark;
  final Color glow;
  final Color needle;
  final Color trail;
  final Color energy;
  final Color throttle;
  final Color throttleHot;
  final Color bgCenter;
  final Color bgEdge;
  final Color accent;
  final String label;

  const FeatureDialPalette({
    required this.ringLight,
    required this.ringDark,
    required this.glow,
    required this.needle,
    required this.trail,
    required this.energy,
    required this.throttle,
    required this.throttleHot,
    required this.bgCenter,
    required this.bgEdge,
    required this.accent,
    required this.label,
  });

  static const gold = FeatureDialPalette(
    ringLight: Color(0xFFEBD0A8),
    ringDark: Color(0xFF8A663E),
    glow: Color(0xFFF3CFA0),
    needle: Color(0xFFF59E0B),
    trail: Color(0x55EBD0A8),
    energy: Color(0xFF34D399),
    throttle: Color(0xFFF59E0B),
    throttleHot: Color(0xFFEF4444),
    bgCenter: Color(0xFF19140E),
    bgEdge: Color(0xFF06070B),
    accent: Color(0xFFE5BE8A),
    label: '香槟金',
  );

  static const blue = FeatureDialPalette(
    ringLight: Color(0xFF7DD3FC),
    ringDark: Color(0xFF1D4ED8),
    glow: Color(0xFF38BDF8),
    needle: Color(0xFF38BDF8),
    trail: Color(0x5538BDF8),
    energy: Color(0xFF2DD4BF),
    throttle: Color(0xFF38BDF8),
    throttleHot: Color(0xFFF97316),
    bgCenter: Color(0xFF091728),
    bgEdge: Color(0xFF05080F),
    accent: Color(0xFF38BDF8),
    label: '赛博蓝',
  );

  static const red = FeatureDialPalette(
    ringLight: Color(0xFFF87171),
    ringDark: Color(0xFF7F1D1D),
    glow: Color(0xFFEF4444),
    needle: Color(0xFFEF4444),
    trail: Color(0x5CEF4444),
    energy: Color(0xFF4ADE80),
    throttle: Color(0xFFFB923C),
    throttleHot: Color(0xFFEF4444),
    bgCenter: Color(0xFF1C090C),
    bgEdge: Color(0xFF070609),
    accent: Color(0xFFF87171),
    label: '赛道红',
  );

  static const green = FeatureDialPalette(
    ringLight: Color(0xFFB8FF3B),
    ringDark: Color(0xFF2D4B14),
    glow: Color(0xFF9CF230),
    needle: Color(0xFFB8FF3B),
    trail: Color(0x4DA3FF2E),
    energy: Color(0xFF39FF7F),
    throttle: Color(0xFF7CFF6B),
    throttleHot: Color(0xFFFF3B30),
    bgCenter: Color(0xFF142112),
    bgEdge: Color(0xFF050705),
    accent: Color(0xFFB8FF3B),
    label: '05+ 性能绿',
  );

  static FeatureDialPalette resolve(String theme, String? driveMode) {
    final normalized = FeatureScreenConfig.normalizeTheme(theme);
    if (normalized == FeatureScreenConfig.themeBlue) return blue;
    if (normalized == FeatureScreenConfig.themeRed) return red;
    if (normalized == FeatureScreenConfig.themeGreen) return green;
    if (normalized == FeatureScreenConfig.themeDriveMode) {
      final dm = (driveMode ?? '').toUpperCase();
      if (dm.contains('SPORT') ||
          dm.contains('RACE') ||
          dm.contains('DYNAMIC') ||
          dm == 'POWER') {
        return red;
      }
      if (dm.contains('ECO') || dm.contains('PURE') || dm.contains('COMFORT')) {
        return blue;
      }
      return gold;
    }
    return gold;
  }
}

/// Live turn-by-turn navigation guidance parsed from AMap Auto broadcasts.
@immutable
class NavGuidance {
  final int icon;
  final int? segRemainDis;
  final int? routeRemainDis;
  final int? routeRemainTime;
  final int? limitedSpeed;
  final String nextRoadName;
  final String curRoadName;

  const NavGuidance({
    this.icon = 0,
    this.segRemainDis,
    this.routeRemainDis,
    this.routeRemainTime,
    this.limitedSpeed,
    this.nextRoadName = '',
    this.curRoadName = '',
  });

  bool get hasAny {
    final activeDist = (segRemainDis ?? 0) > 0 || (routeRemainDis ?? 0) > 0;
    return activeDist || nextRoadName.isNotEmpty || icon > 1;
  }

  String get formattedSegDistance {
    final d = segRemainDis;
    if (d == null || d < 0) return '';
    return d >= 1000 ? '${(d / 1000.0).toStringAsFixed(1)} km' : '$d m';
  }

  String get formattedRouteSummary {
    final parts = <String>[];
    final rd = routeRemainDis;
    if (rd != null && rd >= 0) {
      parts.add(rd >= 1000 ? '${(rd / 1000.0).toStringAsFixed(1)} km' : '$rd m');
    }
    final rt = routeRemainTime;
    if (rt != null && rt >= 0) {
      final mins = (rt / 60).ceil();
      parts.add(mins >= 60 ? '${mins ~/ 60}小时${mins % 60}分' : '$mins分钟');
    }
    final lim = limitedSpeed;
    if (lim != null && lim > 0) parts.add('限速 $lim');
    return parts.join(' · ');
  }

  String get turnActionLabel => switch (icon) {
        2 => '左转',
        3 => '右转',
        4 => '左前方',
        5 => '右前方',
        6 => '左后方',
        7 => '右后方',
        8 => '掉头',
        9 => '直行',
        11 || 12 => '环岛',
        15 => '到达',
        _ => '沿路行驶',
      };

  static NavGuidance? fromNative(Map<String, dynamic> native) {
    final tl = native['trafficLights'];
    if (tl is! Map) return null;
    final nav = native['navigation'] is Map ? native['navigation'] as Map : null;
    final isNav = tl['navigating'] == true || nav?['navigating'] == true;
    final raw = tl['guidance'];
    if (raw is! Map) return null;
    int? asInt(Object? v) => v is num ? v.toInt() : null;
    final g = NavGuidance(
      icon: asInt(raw['icon']) ?? 0,
      segRemainDis: asInt(raw['segRemainDis']),
      routeRemainDis: asInt(raw['routeRemainDis']),
      routeRemainTime: asInt(raw['routeRemainTime']),
      limitedSpeed: asInt(raw['limitedSpeed']),
      nextRoadName: '${raw['nextRoadName'] ?? ''}'.trim(),
      curRoadName: '${raw['curRoadName'] ?? ''}'.trim(),
    );
    if (!g.hasAny) return null;
    // Filter AMap's idle 0m/0min heartbeat broadcasts when not actively routing.
    if (!isNav && g.nextRoadName.isEmpty) return null;
    return g;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NavGuidance &&
          other.icon == icon &&
          other.segRemainDis == segRemainDis &&
          other.routeRemainDis == routeRemainDis &&
          other.routeRemainTime == routeRemainTime &&
          other.limitedSpeed == limitedSpeed &&
          other.nextRoadName == nextRoadName &&
          other.curRoadName == curRoadName;

  @override
  int get hashCode => Object.hash(
        icon,
        segRemainDis,
        routeRemainDis,
        routeRemainTime,
        limitedSpeed,
        nextRoadName,
        curRoadName,
      );
}

/// Extracted live cluster telemetry snapshot.
/// Missing values stay null on real cars (never fabricated); explicit demo mode
/// provides gentle showcase values so previews remain clear.
@immutable
class FeatureClusterData {
  final bool demo;
  final bool connected;
  final double? speedKmh;
  final double? rpm;
  final double? batteryPercent;
  final double? fuelPercent;
  final double? throttlePercent;
  final double? odometerKm;
  final double? rangeKm;
  final double? tripKm;
  final double? avgFuel;
  final double? avgEle;
  final double? oilTempC;
  final double? coolantTempC;
  final String coolantIndicator;
  final String oilLevelStatus;
  final int? engineHoursToService;
  final int? dteFuelPa;
  final int? dteEvPa;
  final String gear;
  final String driveMode;
  final String energyFlow;
  final double? flPressure;
  final double? frPressure;
  final double? rlPressure;
  final double? rrPressure;
  final List<TrafficSignal> trafficLights;
  final bool navigating;
  final NavGuidance? guidance;
  final String trackTitle;
  final String trackArtist;
  final String lyricLine;
  final bool playing;

  const FeatureClusterData({
    required this.demo,
    required this.connected,
    this.speedKmh,
    this.rpm,
    this.batteryPercent,
    this.fuelPercent,
    this.throttlePercent,
    this.odometerKm,
    this.rangeKm,
    this.tripKm,
    this.avgFuel,
    this.avgEle,
    this.oilTempC,
    this.coolantTempC,
    this.coolantIndicator = '',
    this.oilLevelStatus = '',
    this.engineHoursToService,
    this.dteFuelPa,
    this.dteEvPa,
    this.gear = '',
    this.driveMode = '',
    this.energyFlow = '',
    this.flPressure,
    this.frPressure,
    this.rlPressure,
    this.rrPressure,
    this.trafficLights = const [],
    this.navigating = false,
    this.guidance,
    this.trackTitle = '',
    this.trackArtist = '',
    this.lyricLine = '',
    this.playing = false,
  });

  /// Primary inner-left energy percent: prefers HV battery SOC, falls back to
  /// fuel tank % for pure-ICE cars.
  double? get primaryEnergyPercent => batteryPercent ?? fuelPercent;
  bool get primaryEnergyIsBattery => batteryPercent != null;

  /// Combined PHEV driving range (km).
  ///
  /// Verified live on IP753 (build 2148): `TS_DTEIndicated (0x21701068)`
  /// (`dteFuelPa=420`) already equals the combined total range shown on the
  /// status bar (`fuel 344 + EV 76 = 420`), so NEVER add `dteEvPa` to it.
  double? get totalDteKm {
    final total = dteFuelPa;
    if (total != null && total >= 0) return total.toDouble();
    return rangeKm ?? dteEvPa?.toDouble();
  }

  /// Fuel-only estimated range (km) derived by subtracting EV range from
  /// IP753's combined `TS_DTEIndicated`.
  int? get fuelOnlyDteKm {
    final total = dteFuelPa;
    final ev = dteEvPa;
    if (total != null && ev != null && total >= ev) return total - ev;
    return null;
  }

  static String coolantIndicatorLabel(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s == 'MsgNoWarn') return '正常';
    if (s.startsWith('EngTHi')) return '高温';
    if (s.startsWith('CooltLvlLo')) return '液位低';
    if (s == 'MsgSrvRqrd') return '待检';
    if (s.startsWith('UNKNOWN:')) return '';
    return s;
  }

  static String oilLevelLabel(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s == 'Resd') return '';
    if (s == 'OilLvlOk') return '正常';
    if (s.startsWith('OilLvlLo')) return '偏低';
    if (s == 'OilLvlHi') return '偏高';
    if (s == 'OilLvlSrvRqrd') return '待检';
    if (s.startsWith('UNKNOWN:')) return '';
    return s;
  }

  /// Human-readable discharge / regen / charging status derived strictly from
  /// the live IP753 `PFI_PowerFlowIndic` (`energyFlow`) enum.
  String get energyFlowLabel => switch (energyFlow) {
        'ELECTRIC_DRIVE' => '纯电放电',
        'BOOST' => '混动放电',
        'EAWD' => '四驱放电',
        'ENGINE_OFF_REGEN_BRAKE' => '能量回收',
        'ENGINE_ON_REGEN_BRAKE' => '油电回收',
        'ENGINE_ON_REGEN_BRAKE_CHARGE' => '回收充电',
        'ENGINE_ONLY_AND_CHARGE' => '发电充电',
        'STANDSTILL_ENGINE_ON_CHARGE' => '驻车充电',
        'MAIN_CHARGING' => '外接充电',
        'ENGINE_ONLY' => '燃油直驱',
        'STANDSTILL_ENGINE_ON' => '发动机怠速',
        'STANDSTILL_ENGINE_OFF' => '待机',
        _ => '',
      };

  /// Returns `regen`, `discharge`, `engine`, or `idle` for styling real energy flow.
  String get energyFlowKind => switch (energyFlow) {
        'ENGINE_OFF_REGEN_BRAKE' ||
        'ENGINE_ON_REGEN_BRAKE' ||
        'ENGINE_ON_REGEN_BRAKE_CHARGE' ||
        'ENGINE_ONLY_AND_CHARGE' ||
        'STANDSTILL_ENGINE_ON_CHARGE' ||
        'MAIN_CHARGING' =>
          'regen',
        'ELECTRIC_DRIVE' || 'BOOST' || 'EAWD' => 'discharge',
        'ENGINE_ONLY' || 'STANDSTILL_ENGINE_ON' => 'engine',
        _ => 'idle',
      };

  factory FeatureClusterData.fromNative(
    Map<String, dynamic> native, {
    required String lyricLine,
    int? nowMs,
  }) {
    final demo = native['demo'] == true;
    final vehicle =
        native['vehicle'] is Map ? native['vehicle'] as Map : const {};
    final fields =
        vehicle['fields'] is Map ? vehicle['fields'] as Map : const {};
    final connected = vehicle['connected'] == true;

    double? readNum(List<String> keys) {
      for (final k in keys) {
        final f = VehicleField.fromNative(native, k, nowMs: nowMs);
        if (f.valid && f.value is num && (f.value as num).isFinite) {
          return (f.value as num).toDouble();
        }
        // Fallback for fields whose firmware publishes valid=true without unit tag
        final raw = fields[k];
        if (connected &&
            raw is Map &&
            raw['valid'] == true &&
            raw['value'] is num &&
            (raw['value'] as num).isFinite) {
          return (raw['value'] as num).toDouble();
        }
      }
      return null;
    }

    String readStr(String key) {
      final raw = fields[key];
      if (!connected || raw is! Map || raw['valid'] != true) return '';
      final v = raw['value'];
      return v == null ? '' : '$v'.trim();
    }

    final media = native['media'] is Map ? native['media'] as Map : const {};
    final tl = TrafficLightSnapshot.fromNative(native);
    final nav =
        native['navigation'] is Map ? native['navigation'] as Map : const {};
    final navigating = nav['navigating'] == true ||
        (native['trafficLights'] is Map &&
            (native['trafficLights'] as Map)['navigating'] == true);
    final guidance = NavGuidance.fromNative(native);

    if (demo) {
      return FeatureClusterData(
        demo: true,
        connected: true,
        speedKmh: readNum(['speed']) ?? 82,
        rpm: readNum(['rpm', 'engineRpm']) ?? 2450,
        batteryPercent: readNum(['batteryPercent']) ?? 76,
        fuelPercent: readNum(['fuelPercent']) ?? 72,
        throttlePercent: readNum(['throttlePosition', 'acceleratorDepth']) ?? 38,
        odometerKm: readNum(['odometer']) ?? 38512,
        rangeKm: readNum(['range', 'rangeTotal']) ?? 468,
        tripKm: readNum(['tripDistance']) ?? 42.6,
        avgFuel: readNum(['avgFuelConsumption', 'avgConsumption']) ?? 6.4,
        avgEle: readNum(['avgEleConsumption']) ?? 3.1,
        oilTempC: readNum(['engineOilTemp', 'engineOilTemperature']) ?? 91,
        coolantTempC:
            readNum(['engineCoolantTemperature', 'coolantTemp']) ?? 89,
        gear: readStr('gear').isNotEmpty ? readStr('gear') : 'D4',
        driveMode: readStr('driveMode').isNotEmpty
            ? readStr('driveMode')
            : 'COMFORT',
        energyFlow: readStr('energyFlow').isNotEmpty
            ? readStr('energyFlow')
            : 'HYBRID',
        flPressure: readNum(['pressureFrontLeft', 'tirePressureFrontLeft']) ?? 2.4,
        frPressure: readNum(['pressureFrontRight', 'tirePressureFrontRight']) ?? 2.4,
        rlPressure: readNum(['pressureRearLeft', 'tirePressureRearLeft']) ?? 2.3,
        rrPressure: readNum(['pressureRearRight', 'tirePressureRearRight']) ?? 2.3,
        trafficLights: tl.available ? tl.lights : const [],
        navigating: navigating,
        guidance: guidance,
        trackTitle: '${media['title'] ?? ''}'.trim(),
        trackArtist: '${media['artist'] ?? ''}'.trim(),
        lyricLine: lyricLine,
        playing: media['playing'] == true,
      );
    }

    return FeatureClusterData(
      demo: false,
      connected: connected,
      speedKmh: readNum(['speed']),
      rpm: readNum(['rpm', 'engineRpm']),
      batteryPercent: readNum(['batteryPercent']),
      fuelPercent: readNum(['fuelPercent']),
      throttlePercent: readNum(['throttlePosition', 'acceleratorDepth']),
      odometerKm: readNum(['odometer']),
      rangeKm: readNum(['range', 'rangeTotal']),
      tripKm: readNum(['tripDistance']),
      avgFuel: readNum(['avgFuelConsumption', 'avgConsumption']),
      avgEle: readNum(['avgEleConsumption']),
      oilTempC: readNum(['engineOilTemp', 'engineOilTemperature']),
      coolantTempC: readNum(['engineCoolantTemperature', 'coolantTemp']),
      coolantIndicator: readStr('engineCoolantIndicator'),
      oilLevelStatus: readStr('engineOilLevelStatus'),
      engineHoursToService: readNum(['engineHoursToService'])?.round(),
      dteFuelPa: readNum(['dteFuelPa'])?.round(),
      dteEvPa: readNum(['dteEvPa'])?.round(),
      gear: readStr('gear'),
      driveMode: readStr('driveMode'),
      energyFlow: readStr('energyFlow'),
      flPressure: readNum(['pressureFrontLeft', 'tirePressureFrontLeft']),
      frPressure: readNum(['pressureFrontRight', 'tirePressureFrontRight']),
      rlPressure: readNum(['pressureRearLeft', 'tirePressureRearLeft']),
      rrPressure: readNum(['pressureRearRight', 'tirePressureRearRight']),
      trafficLights: tl.available ? tl.lights : const [],
      navigating: navigating,
      guidance: guidance,
      trackTitle: '${media['title'] ?? ''}'.trim(),
      trackArtist: '${media['artist'] ?? ''}'.trim(),
      lyricLine: lyricLine,
      playing: media['playing'] == true,
    );
  }
}
