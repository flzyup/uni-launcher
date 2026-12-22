import 'dart:async';

import 'package:flutter/services.dart';
import '../l10n/uni_l10n.dart';
import '../model/cluster_layout.dart';
import '../model/feature_screen.dart';

int _asInt(Object? value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

double _asDouble(Object? value, double fallback) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

class ClusterDisplay {
  final int id;
  final String name;
  final String label;
  final bool presentation;
  final int width;
  final int height;
  final int densityDpi;

  const ClusterDisplay({
    required this.id,
    required this.name,
    required this.label,
    this.presentation = false,
    this.width = 0,
    this.height = 0,
    this.densityDpi = 0,
  });

  factory ClusterDisplay.fromJson(Map<dynamic, dynamic> json) => ClusterDisplay(
        id: _asInt(json['id']),
        name: '${json['name'] ?? ''}',
        label: '${json['label'] ?? ''}',
        presentation: json['presentation'] == true,
        width: _asInt(json['width']),
        height: _asInt(json['height']),
        densityDpi: _asInt(json['densityDpi']),
      );

  String get identity => name;
}

/// Snapshot of the native unified 2-window cluster overlay service.
class ClusterCastStatus {
  final bool enabled;
  final int displayId;
  final String displayName;
  final double fontSp;
  final bool solidBackground;
  final double xRatio;
  final double yRatio;
  final double widthRatio;
  final int rows;
  final int accent;
  final bool followTheme;
  final String style;
  final String motion;

  // Unified 2-window controls
  final bool showTrafficLight;
  final bool showLyrics;
  final double safeMargin;
  final double lyricYRatio;
  final double trafficYRatio;
  final String trafficScale;
  final bool navCompact;
  final bool nightDim;
  final bool forceDimSwitch;
  final bool preferClusterOverNav;
  final bool showDesktopBackground;
  final String dimGateReport;
  final int trafficCount;
  final bool navigating;
  final bool nightMode;
  final String desktopSkin;
  final String desktopSkinLabel;
  final double desktopRadius;

  final String report;
  final String track;
  final String artist;
  final int lyricLines;
  final String lyricLabel;
  final bool playing;

  // UNI特色屏 mode & classic round-dial customization
  final String featureMode;
  final String featureTheme;
  final bool featureSyncQnxTheme;
  final String featureOuterMode;
  final String featureCenterSlot;
  final String featureRightSlot;
  final double featureLeftAlignX;
  final double featureLeftAlignY;
  final double featureRightAlignX;
  final double featureDialScale;
  final String featureWallpaper;
  final String featureSpectrumStyle;
  final bool featureShowIntegratedLyrics;
  final bool featureAlwaysShowTrafficLight;
  final String featureNavFusionMode;
  final String featureCarModel;
  final String featureCarStyle;
  final String qnxThemeReport;

  const ClusterCastStatus({
    this.enabled = false,
    this.displayId = -1,
    this.displayName = '',
    this.fontSp = ClusterLayout.defaultFontSp,
    this.solidBackground = true,
    this.xRatio = ClusterLayout.defaultX,
    this.yRatio = ClusterLayout.defaultLyricY,
    this.widthRatio = ClusterLayout.defaultWidth,
    this.rows = ClusterLayout.defaultRowsCount,
    this.accent = 0xFF19F0CB,
    this.followTheme = true,
    this.style = ClusterLayout.styleTheme,
    this.motion = ClusterLayout.motionWords,
    this.showTrafficLight = true,
    this.showLyrics = true,
    this.safeMargin = ClusterLayout.defaultSafeMargin,
    this.lyricYRatio = ClusterLayout.defaultLyricY,
    this.trafficYRatio = ClusterLayout.defaultTrafficY,
    this.trafficScale = ClusterLayout.trafficLarge,
    this.navCompact = true,
    this.nightDim = true,
    this.forceDimSwitch = false,
    this.preferClusterOverNav = false,
    this.showDesktopBackground = true,
    this.dimGateReport = '',
    this.trafficCount = 0,
    this.navigating = false,
    this.nightMode = false,
    this.desktopSkin = 'nocturne',
    this.desktopSkinLabel = '暗夜',
    this.desktopRadius = 25,
    this.report = '',
    this.track = '',
    this.artist = '',
    this.lyricLines = 0,
    this.lyricLabel = '',
    this.playing = false,
    this.featureMode = FeatureScreenConfig.modeTwinDial,
    this.featureTheme = FeatureScreenConfig.themeGold,
    this.featureSyncQnxTheme = true,
    this.featureOuterMode = FeatureScreenConfig.outerSpeed,
    this.featureCenterSlot = FeatureScreenConfig.centerCar,
    this.featureRightSlot = FeatureScreenConfig.rightTrip,
    this.featureLeftAlignX = 0.0,
    this.featureLeftAlignY = 0.0,
    this.featureRightAlignX = 0.0,
    this.featureDialScale = 1.0,
    this.featureWallpaper = FeatureScreenConfig.wallpaperCarbon,
    this.featureSpectrumStyle = FeatureScreenConfig.spectrumRadial,
    this.featureShowIntegratedLyrics = true,
    this.featureAlwaysShowTrafficLight = false,
    this.featureNavFusionMode = FeatureScreenConfig.navHud,
    this.featureCarModel = FeatureScreenConfig.carModelAuto,
    this.featureCarStyle = FeatureScreenConfig.carStylePhoto,
    this.qnxThemeReport = '',
  });

  FeatureScreenConfig get featureScreenConfig => FeatureScreenConfig(
        mode: featureMode,
        theme: featureTheme,
        syncQnxTheme: featureSyncQnxTheme,
        outerMode: featureOuterMode,
        centerSlot: featureCenterSlot,
        rightSlot: featureRightSlot,
        leftAlignX: featureLeftAlignX,
        leftAlignY: featureLeftAlignY,
        rightAlignX: featureRightAlignX,
        dialScale: featureDialScale,
        wallpaper: featureWallpaper,
        spectrumStyle: featureSpectrumStyle,
        showIntegratedLyrics: featureShowIntegratedLyrics,
        alwaysShowTrafficLight: featureAlwaysShowTrafficLight,
        navFusionMode: featureNavFusionMode,
        carModel: featureCarModel,
        carStyle: featureCarStyle,
      );

  static const unknown = ClusterCastStatus();

  factory ClusterCastStatus.fromJson(Map<dynamic, dynamic> json) => ClusterCastStatus(
        enabled: json['enabled'] == true,
        displayId: _asInt(json['displayId'], -1),
        displayName: '${json['displayName'] ?? ''}',
        fontSp: _asDouble(json['fontSp'], ClusterLayout.defaultFontSp),
        solidBackground: json['solidBackground'] != false,
        xRatio: _asDouble(json['xRatio'], ClusterLayout.defaultX),
        yRatio: _asDouble(json['yRatio'], ClusterLayout.defaultLyricY),
        widthRatio: _asDouble(json['widthRatio'], ClusterLayout.defaultWidth),
        rows: _asInt(json['rows'], ClusterLayout.defaultRowsCount),
        accent: _asInt(json['accent'], 0xFF19F0CB),
        followTheme: json['followTheme'] != false,
        style: ClusterLayout.normalizeStyle('${json['style'] ?? ClusterLayout.styleTheme}'),
        motion: '${json['motion'] ?? ClusterLayout.motionWords}',
        showTrafficLight: json['showTrafficLight'] != false,
        showLyrics: json['showLyrics'] != false,
        safeMargin: ClusterLayout.safeMargin(
            _asDouble(json['safeMargin'], ClusterLayout.defaultSafeMargin)),
        lyricYRatio: _asDouble(json['lyricYRatio'], ClusterLayout.defaultLyricY),
        trafficYRatio: _asDouble(json['trafficYRatio'], ClusterLayout.defaultTrafficY),
        trafficScale: ClusterLayout.normalizeTrafficScale(json['trafficScale']?.toString()),
        navCompact: json['navCompact'] != false,
        nightDim: json['nightDim'] != false,
        forceDimSwitch: json['forceDimSwitch'] == true,
        preferClusterOverNav: json['preferClusterOverNav'] == true,
        showDesktopBackground: json['showDesktopBackground'] != false,
        dimGateReport: '${json['dimGateReport'] ?? ''}',
        trafficCount: _asInt(json['trafficCount'], 0),
        navigating: json['navigating'] == true,
        nightMode: json['nightMode'] == true,
        desktopSkin: '${json['desktopSkin'] ?? 'nocturne'}',
        desktopSkinLabel: '${json['desktopSkinLabel'] ?? '暗夜'}',
        desktopRadius: _asDouble(json['desktopRadius'], 25),
        report: '${json['report'] ?? ''}',
        track: '${json['track'] ?? ''}',
        artist: '${json['artist'] ?? ''}',
        lyricLines: _asInt(json['lyricLines'], 0),
        lyricLabel: '${json['lyricLabel'] ?? ''}',
        playing: json['playing'] == true,
        featureMode: FeatureScreenConfig.normalizeMode(json['featureMode']),
        featureTheme: FeatureScreenConfig.normalizeTheme(json['featureTheme']),
        featureSyncQnxTheme: json['featureSyncQnxTheme'] != false,
        featureOuterMode:
            FeatureScreenConfig.normalizeOuterMode(json['featureOuterMode']),
        featureCenterSlot:
            FeatureScreenConfig.normalizeCenterSlot(json['featureCenterSlot']),
        featureRightSlot: FeatureScreenConfig.normalizeRightSlot(
          json['featureRightSlot'],
          mode: FeatureScreenConfig.normalizeMode(json['featureMode']),
        ),
        featureLeftAlignX:
            FeatureScreenConfig.clampOffset(json['featureLeftAlignX']),
        featureLeftAlignY:
            FeatureScreenConfig.clampOffset(json['featureLeftAlignY']),
        featureRightAlignX:
            FeatureScreenConfig.clampOffset(json['featureRightAlignX']),
        featureDialScale:
            FeatureScreenConfig.clampScale(json['featureDialScale']),
        featureWallpaper:
            FeatureScreenConfig.normalizeWallpaper(json['featureWallpaper']),
        featureSpectrumStyle: FeatureScreenConfig.normalizeSpectrumStyle(
            json['featureSpectrumStyle']),
        featureShowIntegratedLyrics: json['featureShowIntegratedLyrics'] != false,
        featureAlwaysShowTrafficLight:
            json['featureAlwaysShowTrafficLight'] == true,
        featureNavFusionMode: FeatureScreenConfig.normalizeNavFusionMode(
            json['featureNavFusionMode']),
        featureCarModel:
            FeatureScreenConfig.normalizeCarModel(json['featureCarModel']),
        featureCarStyle:
            FeatureScreenConfig.normalizeCarStyle(json['featureCarStyle']),
        qnxThemeReport: '${json['qnxThemeReport'] ?? ''}',
      );

  ClusterCastStatus copyWith({
    bool? enabled,
    int? displayId,
    String? displayName,
    double? fontSp,
    bool? solidBackground,
    double? xRatio,
    double? yRatio,
    double? widthRatio,
    int? rows,
    int? accent,
    bool? followTheme,
    String? style,
    String? motion,
    bool? showTrafficLight,
    bool? showLyrics,
    double? safeMargin,
    double? lyricYRatio,
    double? trafficYRatio,
    String? trafficScale,
    bool? navCompact,
    bool? nightDim,
    bool? forceDimSwitch,
    bool? preferClusterOverNav,
    bool? showDesktopBackground,
    String? dimGateReport,
    int? trafficCount,
    bool? navigating,
    bool? nightMode,
    String? desktopSkin,
    String? desktopSkinLabel,
    double? desktopRadius,
    String? report,
    String? track,
    String? artist,
    int? lyricLines,
    String? lyricLabel,
    bool? playing,
    String? featureMode,
    String? featureTheme,
    bool? featureSyncQnxTheme,
    String? featureOuterMode,
    String? featureCenterSlot,
    String? featureRightSlot,
    double? featureLeftAlignX,
    double? featureLeftAlignY,
    double? featureRightAlignX,
    double? featureDialScale,
    String? featureWallpaper,
    String? featureSpectrumStyle,
    bool? featureShowIntegratedLyrics,
    bool? featureAlwaysShowTrafficLight,
    String? featureNavFusionMode,
    String? featureCarModel,
    String? featureCarStyle,
    String? qnxThemeReport,
  }) =>
      ClusterCastStatus(
        enabled: enabled ?? this.enabled,
        displayId: displayId ?? this.displayId,
        displayName: displayName ?? this.displayName,
        fontSp: fontSp ?? this.fontSp,
        solidBackground: solidBackground ?? this.solidBackground,
        xRatio: xRatio ?? this.xRatio,
        yRatio: yRatio ?? this.yRatio,
        widthRatio: widthRatio ?? this.widthRatio,
        rows: rows ?? this.rows,
        accent: accent ?? this.accent,
        followTheme: followTheme ?? this.followTheme,
        style: style ?? this.style,
        motion: motion ?? this.motion,
        showTrafficLight: showTrafficLight ?? this.showTrafficLight,
        showLyrics: showLyrics ?? this.showLyrics,
        safeMargin: safeMargin ?? this.safeMargin,
        lyricYRatio: lyricYRatio ?? this.lyricYRatio,
        trafficYRatio: trafficYRatio ?? this.trafficYRatio,
        trafficScale: trafficScale ?? this.trafficScale,
        navCompact: navCompact ?? this.navCompact,
        nightDim: nightDim ?? this.nightDim,
        forceDimSwitch: forceDimSwitch ?? this.forceDimSwitch,
        preferClusterOverNav:
            preferClusterOverNav ?? this.preferClusterOverNav,
        showDesktopBackground:
            showDesktopBackground ?? this.showDesktopBackground,
        dimGateReport: dimGateReport ?? this.dimGateReport,
        trafficCount: trafficCount ?? this.trafficCount,
        navigating: navigating ?? this.navigating,
        nightMode: nightMode ?? this.nightMode,
        desktopSkin: desktopSkin ?? this.desktopSkin,
        desktopSkinLabel: desktopSkinLabel ?? this.desktopSkinLabel,
        desktopRadius: desktopRadius ?? this.desktopRadius,
        report: report ?? this.report,
        track: track ?? this.track,
        artist: artist ?? this.artist,
        lyricLines: lyricLines ?? this.lyricLines,
        lyricLabel: lyricLabel ?? this.lyricLabel,
        playing: playing ?? this.playing,
        featureMode: featureMode != null
            ? FeatureScreenConfig.normalizeMode(featureMode)
            : this.featureMode,
        featureTheme: featureTheme != null
            ? FeatureScreenConfig.normalizeTheme(featureTheme)
            : this.featureTheme,
        featureSyncQnxTheme: featureSyncQnxTheme ?? this.featureSyncQnxTheme,
        featureOuterMode: featureOuterMode != null
            ? FeatureScreenConfig.normalizeOuterMode(featureOuterMode)
            : this.featureOuterMode,
        featureCenterSlot: featureCenterSlot != null
            ? FeatureScreenConfig.normalizeCenterSlot(featureCenterSlot)
            : this.featureCenterSlot,
        featureRightSlot: FeatureScreenConfig.normalizeRightSlot(
          featureRightSlot ?? this.featureRightSlot,
          mode: featureMode != null
              ? FeatureScreenConfig.normalizeMode(featureMode)
              : this.featureMode,
        ),
        featureLeftAlignX: featureLeftAlignX != null
            ? FeatureScreenConfig.clampOffset(featureLeftAlignX)
            : this.featureLeftAlignX,
        featureLeftAlignY: featureLeftAlignY != null
            ? FeatureScreenConfig.clampOffset(featureLeftAlignY)
            : this.featureLeftAlignY,
        featureRightAlignX: featureRightAlignX != null
            ? FeatureScreenConfig.clampOffset(featureRightAlignX)
            : this.featureRightAlignX,
        featureDialScale: featureDialScale != null
            ? FeatureScreenConfig.clampScale(featureDialScale)
            : this.featureDialScale,
        featureWallpaper: featureWallpaper != null
            ? FeatureScreenConfig.normalizeWallpaper(featureWallpaper)
            : this.featureWallpaper,
        featureSpectrumStyle: featureSpectrumStyle != null
            ? FeatureScreenConfig.normalizeSpectrumStyle(featureSpectrumStyle)
            : this.featureSpectrumStyle,
        featureShowIntegratedLyrics:
            featureShowIntegratedLyrics ?? this.featureShowIntegratedLyrics,
        featureAlwaysShowTrafficLight:
            featureAlwaysShowTrafficLight ?? this.featureAlwaysShowTrafficLight,
        featureNavFusionMode: featureNavFusionMode != null
            ? FeatureScreenConfig.normalizeNavFusionMode(featureNavFusionMode)
            : this.featureNavFusionMode,
        featureCarModel: featureCarModel != null
            ? FeatureScreenConfig.normalizeCarModel(featureCarModel)
            : this.featureCarModel,
        featureCarStyle: featureCarStyle != null
            ? FeatureScreenConfig.normalizeCarStyle(featureCarStyle)
            : this.featureCarStyle,
        qnxThemeReport: qnxThemeReport ?? this.qnxThemeReport,
      );

  String get lyricSummary {
    if (!enabled) return l10n('未开启');
    if (lyricLines > 0) {
      final source = lyricLabel.isEmpty ? l10n('歌词') : lyricLabel;
      return l10n('$source · $lyricLines 行 · ${track.isEmpty ? l10n('当前曲目未命名') : track}');
    }
    if (track.isEmpty) return l10n('等待播放');
    return l10n('正在匹配「$track」的歌词');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClusterCastStatus &&
          other.enabled == enabled &&
          other.displayId == displayId &&
          other.displayName == displayName &&
          other.fontSp == fontSp &&
          other.solidBackground == solidBackground &&
          other.xRatio == xRatio &&
          other.yRatio == yRatio &&
          other.widthRatio == widthRatio &&
          other.rows == rows &&
          other.accent == accent &&
          other.followTheme == followTheme &&
          other.style == style &&
          other.motion == motion &&
          other.showTrafficLight == showTrafficLight &&
          other.showLyrics == showLyrics &&
          other.safeMargin == safeMargin &&
          other.lyricYRatio == lyricYRatio &&
          other.trafficYRatio == trafficYRatio &&
          other.trafficScale == trafficScale &&
          other.navCompact == navCompact &&
          other.nightDim == nightDim &&
          other.forceDimSwitch == forceDimSwitch &&
          other.preferClusterOverNav == preferClusterOverNav &&
          other.showDesktopBackground == showDesktopBackground &&
          other.dimGateReport == dimGateReport &&
          other.trafficCount == trafficCount &&
          other.navigating == navigating &&
          other.nightMode == nightMode &&
          other.desktopSkin == desktopSkin &&
          other.desktopSkinLabel == desktopSkinLabel &&
          other.desktopRadius == desktopRadius &&
          other.report == report &&
          other.track == track &&
          other.artist == artist &&
          other.lyricLines == lyricLines &&
          other.lyricLabel == lyricLabel &&
          other.playing == playing &&
          other.featureMode == featureMode &&
          other.featureTheme == featureTheme &&
          other.featureSyncQnxTheme == featureSyncQnxTheme &&
          other.featureOuterMode == featureOuterMode &&
          other.featureCenterSlot == featureCenterSlot &&
          other.featureRightSlot == featureRightSlot &&
          other.featureLeftAlignX == featureLeftAlignX &&
          other.featureLeftAlignY == featureLeftAlignY &&
          other.featureRightAlignX == featureRightAlignX &&
          other.featureDialScale == featureDialScale &&
          other.featureWallpaper == featureWallpaper &&
          other.featureSpectrumStyle == featureSpectrumStyle &&
          other.featureShowIntegratedLyrics == featureShowIntegratedLyrics &&
          other.featureAlwaysShowTrafficLight == featureAlwaysShowTrafficLight &&
          other.featureNavFusionMode == featureNavFusionMode &&
          other.featureCarModel == featureCarModel &&
          other.featureCarStyle == featureCarStyle &&
          other.qnxThemeReport == qnxThemeReport;

  @override
  int get hashCode => Object.hashAll([
        enabled,
        displayId,
        displayName,
        fontSp,
        solidBackground,
        xRatio,
        yRatio,
        widthRatio,
        rows,
        accent,
        followTheme,
        style,
        motion,
        showTrafficLight,
        showLyrics,
        safeMargin,
        lyricYRatio,
        trafficYRatio,
        trafficScale,
        navCompact,
        nightDim,
        forceDimSwitch,
        preferClusterOverNav,
        showDesktopBackground,
        dimGateReport,
        trafficCount,
        navigating,
        nightMode,
        desktopSkin,
        desktopSkinLabel,
        desktopRadius,
        report,
        track,
        artist,
        lyricLines,
        lyricLabel,
        playing,
        featureMode,
        featureTheme,
        featureSyncQnxTheme,
        featureOuterMode,
        featureCenterSlot,
        featureRightSlot,
        featureLeftAlignX,
        featureLeftAlignY,
        featureRightAlignX,
        featureDialScale,
        featureWallpaper,
        featureSpectrumStyle,
        featureShowIntegratedLyrics,
        featureAlwaysShowTrafficLight,
        featureNavFusionMode,
        featureCarModel,
        featureCarStyle,
        qnxThemeReport,
      ]);
}

class ClusterLyrics {
  static const MethodChannel channel =
      MethodChannel('xyz.i4o.uni.launcher/platform');

  const ClusterLyrics();

  Future<List<ClusterDisplay>> displays() async {
    try {
      final raw = await channel.invokeMethod<List<dynamic>>('clusterLyricsDisplays');
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(ClusterDisplay.fromJson)
          .toList(growable: false);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<ClusterCastStatus> status() async {
    try {
      final raw = await channel.invokeMethod<Map<dynamic, dynamic>>('clusterLyricsStatus');
      if (raw == null) return ClusterCastStatus.unknown;
      return ClusterCastStatus.fromJson(raw);
    } on PlatformException {
      return ClusterCastStatus.unknown;
    } on MissingPluginException {
      return ClusterCastStatus.unknown;
    }
  }

  Future<ClusterCastStatus> apply({
    ClusterDisplay? display,
    double fontSp = ClusterLayout.defaultFontSp,
    bool solidBackground = true,
    double xRatio = ClusterLayout.defaultX,
    double yRatio = ClusterLayout.defaultLyricY,
    double widthRatio = ClusterLayout.defaultWidth,
    int rows = ClusterLayout.defaultRowsCount,
    int accent = 0xFF19F0CB,
    bool followTheme = true,
    String style = ClusterLayout.styleTheme,
    String motion = ClusterLayout.motionWords,
    bool showTrafficLight = true,
    bool showLyrics = true,
    double safeMargin = ClusterLayout.defaultSafeMargin,
    double lyricYRatio = ClusterLayout.defaultLyricY,
    double trafficYRatio = ClusterLayout.defaultTrafficY,
    String trafficScale = ClusterLayout.trafficLarge,
    bool navCompact = true,
    bool nightDim = true,
    bool forceDimSwitch = false,
    bool preferClusterOverNav = false,
    bool showDesktopBackground = true,
    String featureMode = FeatureScreenConfig.modeTwinDial,
    String featureTheme = FeatureScreenConfig.themeGold,
    bool featureSyncQnxTheme = true,
    String featureOuterMode = FeatureScreenConfig.outerSpeed,
    String featureCenterSlot = FeatureScreenConfig.centerCar,
    String featureRightSlot = FeatureScreenConfig.rightTrip,
    double featureLeftAlignX = 0.0,
    double featureLeftAlignY = 0.0,
    double featureRightAlignX = 0.0,
    double featureDialScale = 1.0,
    String featureWallpaper = FeatureScreenConfig.wallpaperCarbon,
    String featureSpectrumStyle = FeatureScreenConfig.spectrumRadial,
    bool featureShowIntegratedLyrics = true,
    bool featureAlwaysShowTrafficLight = false,
    String featureNavFusionMode = FeatureScreenConfig.navHud,
    String featureCarModel = FeatureScreenConfig.carModelAuto,
    String featureCarStyle = FeatureScreenConfig.carStylePhoto,
  }) async {
    try {
      final raw = await channel.invokeMethod<Map<dynamic, dynamic>>('clusterLyricsApply', {
        'enabled': display != null,
        'displayId': display?.id ?? -1,
        'displayName': display?.name ?? '',
        'fontSp': fontSp,
        'solidBackground': solidBackground,
        'xRatio': xRatio,
        'yRatio': yRatio,
        'widthRatio': widthRatio,
        'rows': rows,
        'accent': accent,
        'followTheme': followTheme,
        'style': ClusterLayout.normalizeStyle(style),
        'motion': motion,
        'showTrafficLight': showTrafficLight,
        'showLyrics': showLyrics,
        'safeMargin': ClusterLayout.safeMargin(safeMargin),
        'lyricYRatio': lyricYRatio,
        'trafficYRatio': trafficYRatio,
        'trafficScale': ClusterLayout.normalizeTrafficScale(trafficScale),
        'navCompact': navCompact,
        'nightDim': nightDim,
        'forceDimSwitch': forceDimSwitch,
        'preferClusterOverNav': preferClusterOverNav,
        'showDesktopBackground': showDesktopBackground,
        'featureMode': FeatureScreenConfig.normalizeMode(featureMode),
        'featureTheme': FeatureScreenConfig.normalizeTheme(featureTheme),
        'featureSyncQnxTheme': featureSyncQnxTheme,
        'featureOuterMode':
            FeatureScreenConfig.normalizeOuterMode(featureOuterMode),
        'featureCenterSlot':
            FeatureScreenConfig.normalizeCenterSlot(featureCenterSlot),
        'featureRightSlot': FeatureScreenConfig.normalizeRightSlot(
          featureRightSlot,
          mode: FeatureScreenConfig.normalizeMode(featureMode),
        ),
        'featureLeftAlignX':
            FeatureScreenConfig.clampOffset(featureLeftAlignX),
        'featureLeftAlignY':
            FeatureScreenConfig.clampOffset(featureLeftAlignY),
        'featureRightAlignX':
            FeatureScreenConfig.clampOffset(featureRightAlignX),
        'featureDialScale': FeatureScreenConfig.clampScale(featureDialScale),
        'featureWallpaper':
            FeatureScreenConfig.normalizeWallpaper(featureWallpaper),
        'featureSpectrumStyle':
            FeatureScreenConfig.normalizeSpectrumStyle(featureSpectrumStyle),
        'featureShowIntegratedLyrics': featureShowIntegratedLyrics,
        'featureAlwaysShowTrafficLight': featureAlwaysShowTrafficLight,
        'featureNavFusionMode':
            FeatureScreenConfig.normalizeNavFusionMode(featureNavFusionMode),
        'featureCarModel':
            FeatureScreenConfig.normalizeCarModel(featureCarModel),
        'featureCarStyle':
            FeatureScreenConfig.normalizeCarStyle(featureCarStyle),
      });
      if (raw == null) return ClusterCastStatus.unknown;
      return ClusterCastStatus.fromJson(raw);
    } on PlatformException catch (error) {
      return ClusterCastStatus.unknown.copyWith(report: error.message ?? l10n('投射控制失败'));
    } on MissingPluginException {
      return ClusterCastStatus.unknown.copyWith(report: bridgeUnavailable);
    }
  }

  static const String bridgeUnavailable = '原生投射服务不可用';
}
