/// Configuration for UNI Launcher's automatic idle screensaver.
class ScreenSaverConfig {
  static const modeMinusOne = 'minusOne';
  static const modeMusicPlayer = 'musicPlayer';
  static const modeMinimalClock = 'minimalClock';
  static const modeWallpaperClock = 'wallpaperClock';
  static const modeSpectrumText = 'spectrumText';
  static const modePureBlack = 'pureBlack';
  static const legacyModeMusicLyrics = 'musicLyrics';

  static const spectrumTextSourceLyrics = 'lyrics';
  static const spectrumTextSourceCustom = 'custom';
  static const defaultSpectrumText = 'I Love UNI';
  static const spectrumTextSources = <String>[
    spectrumTextSourceLyrics,
    spectrumTextSourceCustom,
  ];

  static const modes = <String>[
    modeMinusOne,
    modeMusicPlayer,
    modeMinimalClock,
    modeWallpaperClock,
    modeSpectrumText,
    modePureBlack,
  ];

  static const timeoutOptions = <int>[1, 3, 5, 10, 30];
  static const timeoutSecondsOptions = <int>[30, 60, 180, 300, 600, 1800];

  static String timeoutLabel(int seconds) =>
      seconds < 60 ? '${seconds}秒' : '${seconds ~/ 60}分钟';

  static const clockGyro = 'gyro';
  static const clockWave = 'wave';
  static const clockPrism = 'prism';
  static const clockTunnel = 'tunnel';
  static const clockNeonOrbit = 'neonOrbit';
  static const clockNeonHolo = 'neonHolo';
  static const clockNeonDual = 'neonDual';
  static const clockNeonPulse = 'neonPulse';

  static const clockStyles = <String>[
    clockGyro,
    clockWave,
    clockPrism,
    clockTunnel,
    clockNeonOrbit,
    clockNeonHolo,
    clockNeonDual,
    clockNeonPulse,
  ];

  static bool isNeonClockStyle(String style) =>
      style == clockNeonOrbit ||
      style == clockNeonHolo ||
      style == clockNeonDual ||
      style == clockNeonPulse;

  static String clockStyleLabel(String style) => switch (style) {
        clockGyro => '陀螺星轨',
        clockWave => '流体棱波',
        clockPrism => '折面晶格',
        clockTunnel => '纵深时隧',
        clockNeonOrbit => '霓虹星环',
        clockNeonHolo => '悬浮全息',
        clockNeonDual => '极光双环',
        clockNeonPulse => '深空流光',
        _ => '陀螺星轨',
      };

  static const clockPaletteTheme = 'theme';
  static const clockPaletteCyber = 'cyber';
  static const clockPalettes = <String>[
    clockPaletteTheme,
    clockPaletteCyber,
  ];
  static String clockPaletteLabel(String palette) => switch (palette) {
        clockPaletteCyber => '赛博青粉',
        _ => '跟随主题',
      };

  static String modeLabel(String mode) => switch (mode) {
        modeMinusOne => '负一屏纯净',
        modeMusicPlayer => '音乐播放器',
        modeMinimalClock => '极简时钟',
        modeWallpaperClock => '壁纸时钟',
        modeSpectrumText => '频谱文字',
        modePureBlack => '纯黑微光',
        _ => '负一屏纯净',
      };

  static int defaultDimForMode(String mode) => switch (mode) {
        modeMinusOne => 15,
        modeMusicPlayer => 10,
        modeWallpaperClock => 45,
        modeSpectrumText => 12,
        _ => 0,
      };

  final bool enabled;
  final String mode;
  final String clockStyle;
  final String clockPalette;
  final int timeoutMinutes;
  /// Optional sub-minute override (e.g. 30s). Zero means use [timeoutMinutes].
  final int timeoutSeconds;
  final bool countdownEnabled;
  final bool pauseDuringNavigation;
  final int dimPercent;
  final bool burnInShift;
  final bool showMediaOnClock;
  final String spectrumText;
  final String spectrumTextSource;

  const ScreenSaverConfig({
    this.enabled = true,
    this.mode = modeMinusOne,
    this.clockStyle = clockGyro,
    this.clockPalette = clockPaletteTheme,
    this.timeoutMinutes = 1,
    this.timeoutSeconds = 0,
    this.countdownEnabled = true,
    this.pauseDuringNavigation = true,
    this.dimPercent = 15,
    this.burnInShift = true,
    this.showMediaOnClock = true,
    this.spectrumText = defaultSpectrumText,
    this.spectrumTextSource = spectrumTextSourceLyrics,
  });

  int get effectiveTimeoutSeconds =>
      timeoutSeconds > 0 ? timeoutSeconds : timeoutMinutes * 60;

  bool get spectrumUsesCustomText =>
      spectrumTextSource == spectrumTextSourceCustom;

  factory ScreenSaverConfig.fromJson(Object? raw) {
    if (raw is! Map) return const ScreenSaverConfig();
    final modeRaw = raw['mode']?.toString() ?? modeMinusOne;
    final migrated =
        modeRaw == legacyModeMusicLyrics ? modeSpectrumText : modeRaw;
    final mode = modes.contains(migrated) ? migrated : modeMinusOne;
    final clockRaw = raw['clockStyle']?.toString() ?? clockGyro;
    final clockStyle = clockStyles.contains(clockRaw) ? clockRaw : clockGyro;
    final palRaw = raw['clockPalette']?.toString() ?? clockPaletteTheme;
    final clockPalette =
        clockPalettes.contains(palRaw) ? palRaw : clockPaletteTheme;
    final timeoutRaw = raw['timeoutMinutes'];
    final parsedTimeout = timeoutRaw is num ? timeoutRaw.toInt() : 1;
    var timeout = timeoutOptions.contains(parsedTimeout) ? parsedTimeout : 1;
    final secRaw = raw['timeoutSeconds'];
    final parsedSec = secRaw is num ? secRaw.toInt() : 0;
    var timeoutSec = 0;
    if (parsedSec > 0 && timeoutSecondsOptions.contains(parsedSec)) {
      if (parsedSec >= 60) {
        timeout = parsedSec ~/ 60;
      } else {
        timeoutSec = parsedSec;
      }
    }
    final dimRaw = raw['dimPercent'];
    final dim =
        dimRaw is num ? dimRaw.toInt().clamp(0, 80) : defaultDimForMode(mode);
    final hasExplicitText = raw.containsKey('spectrumText');
    final spectrumText = hasExplicitText
        ? _clampSpectrumText(raw['spectrumText'])
        : defaultSpectrumText;
    return ScreenSaverConfig(
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
      mode: mode,
      clockStyle: clockStyle,
      clockPalette: clockPalette,
      timeoutMinutes: timeout,
      timeoutSeconds: timeoutSec,
      countdownEnabled: raw['countdownEnabled'] is bool
          ? raw['countdownEnabled'] as bool
          : true,
      pauseDuringNavigation: raw['pauseDuringNavigation'] is bool
          ? raw['pauseDuringNavigation'] as bool
          : true,
      dimPercent: dim,
      burnInShift:
          raw['burnInShift'] is bool ? raw['burnInShift'] as bool : true,
      showMediaOnClock: raw['showMediaOnClock'] is bool
          ? raw['showMediaOnClock'] as bool
          : true,
      spectrumText: spectrumText,
      spectrumTextSource: _normalizeSpectrumTextSource(
        raw['spectrumTextSource'],
        spectrumText,
        hasExplicitText: hasExplicitText,
      ),
    );
  }

  ScreenSaverConfig copyWith({
    bool? enabled,
    String? mode,
    String? clockStyle,
    String? clockPalette,
    int? timeoutMinutes,
    int? timeoutSeconds,
    bool? countdownEnabled,
    bool? pauseDuringNavigation,
    int? dimPercent,
    bool? burnInShift,
    bool? showMediaOnClock,
    String? spectrumText,
    String? spectrumTextSource,
  }) {
    final nextMode = mode != null && modes.contains(mode) ? mode : this.mode;
    final nextClock = clockStyle != null && clockStyles.contains(clockStyle)
        ? clockStyle
        : this.clockStyle;
    final nextPalette =
        clockPalette != null && clockPalettes.contains(clockPalette)
            ? clockPalette
            : this.clockPalette;
    int nextTimeout = this.timeoutMinutes;
    int nextTimeoutSec = this.timeoutSeconds;
    if (timeoutSeconds != null &&
        timeoutSecondsOptions.contains(timeoutSeconds)) {
      if (timeoutSeconds >= 60) {
        nextTimeout = timeoutSeconds ~/ 60;
        nextTimeoutSec = 0;
      } else {
        nextTimeoutSec = timeoutSeconds;
      }
    } else if (timeoutMinutes != null &&
        timeoutOptions.contains(timeoutMinutes)) {
      nextTimeout = timeoutMinutes;
      nextTimeoutSec = 0;
    }
    return ScreenSaverConfig(
      enabled: enabled ?? this.enabled,
      mode: nextMode,
      clockStyle: nextClock,
      clockPalette: nextPalette,
      timeoutMinutes: nextTimeout,
      timeoutSeconds: nextTimeoutSec,
      countdownEnabled: countdownEnabled ?? this.countdownEnabled,
      pauseDuringNavigation:
          pauseDuringNavigation ?? this.pauseDuringNavigation,
      dimPercent: (dimPercent ?? this.dimPercent).clamp(0, 80),
      burnInShift: burnInShift ?? this.burnInShift,
      showMediaOnClock: showMediaOnClock ?? this.showMediaOnClock,
      spectrumText: spectrumText == null
          ? this.spectrumText
          : _clampSpectrumText(spectrumText),
      spectrumTextSource: spectrumTextSource != null &&
              spectrumTextSources.contains(spectrumTextSource)
          ? spectrumTextSource
          : this.spectrumTextSource,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'mode': mode,
        'clockStyle': clockStyle,
        'clockPalette': clockPalette,
        'timeoutMinutes': timeoutMinutes,
        if (timeoutSeconds > 0) 'timeoutSeconds': timeoutSeconds,
        'countdownEnabled': countdownEnabled,
        'pauseDuringNavigation': pauseDuringNavigation,
        'dimPercent': dimPercent,
        'burnInShift': burnInShift,
        'showMediaOnClock': showMediaOnClock,
        if (spectrumText != defaultSpectrumText) 'spectrumText': spectrumText,
        // Always persist source so switching back to lyrics with non-empty
        // custom text never gets migrated back to custom on reload/sync.
        'spectrumTextSource': spectrumTextSource,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScreenSaverConfig &&
          enabled == other.enabled &&
          mode == other.mode &&
          clockStyle == other.clockStyle &&
          clockPalette == other.clockPalette &&
          timeoutMinutes == other.timeoutMinutes &&
          timeoutSeconds == other.timeoutSeconds &&
          countdownEnabled == other.countdownEnabled &&
          pauseDuringNavigation == other.pauseDuringNavigation &&
          dimPercent == other.dimPercent &&
          burnInShift == other.burnInShift &&
          showMediaOnClock == other.showMediaOnClock &&
          spectrumText == other.spectrumText &&
          spectrumTextSource == other.spectrumTextSource;

  @override
  int get hashCode => Object.hash(
        enabled,
        mode,
        clockStyle,
        clockPalette,
        timeoutMinutes,
        timeoutSeconds,
        countdownEnabled,
        pauseDuringNavigation,
        dimPercent,
        burnInShift,
        showMediaOnClock,
        spectrumText,
        spectrumTextSource,
      );

  static String _clampSpectrumText(Object? raw) {
    // Keep interior and edge spaces so phrases like "I love you" can be typed.
    final text = raw?.toString() ?? '';
    if (text.length <= 48) return text;
    return text.substring(0, 48);
  }

  static String _normalizeSpectrumTextSource(
    Object? raw,
    String text, {
    bool hasExplicitText = false,
  }) {
    final source = raw?.toString() ?? '';
    if (spectrumTextSources.contains(source)) return source;
    // Older saves used explicit non-empty text without source as custom mode.
    return hasExplicitText && text.trim().isNotEmpty
        ? spectrumTextSourceCustom
        : spectrumTextSourceLyrics;
  }
}

/// Returns true only when active turn-by-turn navigation guidance is reported.
/// Merely opening a map app without an active route returns false.
bool isActiveNavigationGuidance(Map<String, dynamic> native) {
  final traffic = native['trafficLight'];
  if (traffic is Map && traffic['navigating'] == true) {
    return true;
  }
  final nav = native['navigation'];
  if (nav is Map && nav['navigating'] == true) {
    return true;
  }
  return false;
}
