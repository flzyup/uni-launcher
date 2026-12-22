import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/uni_l10n.dart';
import '../model/appearance.dart';
import '../model/cluster_layout.dart';
import '../model/feature_screen.dart';
import '../platform/cluster_lyrics.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../theme/launcher_type.dart';
import 'choice_button.dart';
import 'feature_cluster_stage.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'setting_block.dart';

/// Settings page for the unified 2-window instrument cluster overlay:
/// - Window #1 (top-centered): enlarged traffic-light countdown pill (auto-hides with no signal)
/// - Window #2 (bottom-centered): pure lyrics with desktop-matched translucent glass, synced
///   corner radius, 2.27x active-line scale, balanced auto-wrap and 20% vertical fade mask.
class ClusterLyricsSettingsTab extends StatefulWidget {
  const ClusterLyricsSettingsTab({
    super.key,
    this.client = const ClusterLyrics(),
  });

  final ClusterLyrics client;

  /// Preview injection point for desktop widget previews where native bridge is absent.
  static ClusterLyrics? previewClient;

  @override
  State<ClusterLyricsSettingsTab> createState() =>
      _ClusterLyricsSettingsTabState();
}

class _ClusterLyricsSettingsTabState extends State<ClusterLyricsSettingsTab> {
  List<ClusterDisplay> _displays = const [];
  ClusterCastStatus _status = ClusterCastStatus.unknown;
  bool _loading = true;
  bool _polling = false;
  Timer? _poll;

  final ValueNotifier<double?> _dragMargin = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragLyricY = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragTrafficY = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragLeftX = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragLeftY = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragRightX = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _dragDialScale = ValueNotifier<double?>(null);

  ClusterLyrics get _client =>
      ClusterLyricsSettingsTab.previewClient ?? widget.client;

  static const _fontSteps = [24.0, 30.0, 34.0, 40.0, 48.0, 56.0];
  static final EdgeInsets _pad = EdgeInsets.fromLTRB(
      Design.dz(17), Design.dz(6), Design.dz(17), Design.dz(7));

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refreshStatus());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _dragMargin.dispose();
    _dragLyricY.dispose();
    _dragTrafficY.dispose();
    _dragLeftX.dispose();
    _dragLeftY.dispose();
    _dragRightX.dispose();
    _dragDialScale.dispose();
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    if (!mounted ||
        _polling ||
        _dragMargin.value != null ||
        _dragLyricY.value != null ||
        _dragTrafficY.value != null ||
        _dragLeftX.value != null ||
        _dragLeftY.value != null ||
        _dragRightX.value != null ||
        _dragDialScale.value != null) {
      return;
    }
    _polling = true;
    try {
      final status = await _client.status();
      if (!mounted || status == _status) return;
      setState(() => _status = status);
    } finally {
      _polling = false;
    }
  }

  List<ClusterDisplay> _visibleOrderedDisplays(List<ClusterDisplay> raw) {
    final visible = raw
        .where((d) => d.name.trim() != '桌面镜像屏')
        .toList(growable: false);
    final indexed = visible.indexed.toList()
      ..sort((a, b) {
        final ra = a.$2.name.trim() == 'UNI特色屏' ? 0 : 1;
        final rb = b.$2.name.trim() == 'UNI特色屏' ? 0 : 1;
        if (ra != rb) return ra.compareTo(rb);
        return a.$1.compareTo(b.$1);
      });
    return indexed.map((entry) => entry.$2).toList(growable: false);
  }

  Future<void> _load() async {
    final displays = _visibleOrderedDisplays(await _client.displays());
    final status = await _client.status();
    if (!mounted) return;
    setState(() {
      _displays = displays;
      _status = status;
      _loading = false;
    });
  }

  ClusterDisplay? get _selected {
    for (final d in _displays) {
      if (d.id == _status.displayId) return d;
    }
    for (final d in _displays) {
      if (d.name.isNotEmpty && d.name == _status.displayName) return d;
    }
    return null;
  }

  ClusterDisplay? get _firstSecondary {
    for (final d in _displays) {
      if (d.name.trim() == 'UNI特色屏') return d;
    }
    for (final d in _displays) {
      if (d.presentation) return d;
    }
    for (final d in _displays) {
      if (d.id == 0) return d;
    }
    for (final d in _displays) {
      if (d.id > 0) return d;
    }
    return null;
  }

  bool get _isFeatureScreenSelected {
    final name = (_selected?.name ??
            (_status.displayName.trim().isNotEmpty
                ? _status.displayName
                : _firstSecondary?.name ?? ''))
        .trim();
    return name == 'UNI特色屏';
  }
  int get _fontIndex {
    var best = 0;
    for (var i = 1; i < _fontSteps.length; i++) {
      if ((_fontSteps[i] - _status.fontSp).abs() <
          (_fontSteps[best] - _status.fontSp).abs()) {
        best = i;
      }
    }
    return best;
  }

  Future<void> _apply({
    ClusterDisplay? display,
    bool? enabled,
    double? fontSp,
    bool? solidBackground,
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
  }) async {
    final turnOn = enabled ?? (display != null ? true : _status.enabled);
    final target = display ?? (turnOn ? (_selected ?? _firstSecondary) : null);
    final nextFollow = followTheme ?? _status.followTheme;
    final themeColor = SurfaceStyle.of(context).tintedText.toARGB32();
    final nextAccent = accent ?? (nextFollow ? themeColor : _status.accent);
    final nextStyle = ClusterLayout.normalizeStyle(style ?? _status.style);
    final nextSolid = solidBackground ?? (nextStyle != ClusterLayout.stylePlain);
    final nextMargin = ClusterLayout.safeMargin(
        safeMargin ?? _dragMargin.value ?? _status.safeMargin);
    final nextLyricY = ClusterLayout.clampRatio(
        lyricYRatio ?? _dragLyricY.value ?? _status.lyricYRatio);
    final nextTrafficY = ClusterLayout.clampRatio(
        trafficYRatio ?? _dragTrafficY.value ?? _status.trafficYRatio);
    final nextScale =
        ClusterLayout.normalizeTrafficScale(trafficScale ?? _status.trafficScale);
    final nextFeatureMode =
        FeatureScreenConfig.normalizeMode(featureMode ?? _status.featureMode);
    final nextFeatureTheme =
        FeatureScreenConfig.normalizeTheme(featureTheme ?? _status.featureTheme);
    final nextSyncQnx = featureSyncQnxTheme ?? _status.featureSyncQnxTheme;
    final nextOuterMode = FeatureScreenConfig.normalizeOuterMode(
        featureOuterMode ?? _status.featureOuterMode);
    final nextCenterSlot = FeatureScreenConfig.normalizeCenterSlot(
        featureCenterSlot ?? _status.featureCenterSlot);
    final nextRightSlot = FeatureScreenConfig.normalizeRightSlot(
      featureRightSlot ?? _status.featureRightSlot,
      mode: nextFeatureMode,
    );
    final nextLeftX = FeatureScreenConfig.clampOffset(
        featureLeftAlignX ?? _dragLeftX.value ?? _status.featureLeftAlignX);
    final nextLeftY = FeatureScreenConfig.clampOffset(
        featureLeftAlignY ?? _dragLeftY.value ?? _status.featureLeftAlignY);
    final nextRightX = FeatureScreenConfig.clampOffset(
        featureRightAlignX ?? _dragRightX.value ?? _status.featureRightAlignX);
    final nextDialScale = FeatureScreenConfig.clampScale(
        featureDialScale ?? _dragDialScale.value ?? _status.featureDialScale);
    final nextWallpaper = FeatureScreenConfig.normalizeWallpaper(
        featureWallpaper ?? _status.featureWallpaper);
    final nextSpectrumStyle = FeatureScreenConfig.normalizeSpectrumStyle(
        featureSpectrumStyle ?? _status.featureSpectrumStyle);
    final nextIntegratedLyrics =
        featureShowIntegratedLyrics ?? _status.featureShowIntegratedLyrics;
    final nextAlwaysTl =
        featureAlwaysShowTrafficLight ?? _status.featureAlwaysShowTrafficLight;
    final nextNavFusion = FeatureScreenConfig.normalizeNavFusionMode(
        featureNavFusionMode ?? _status.featureNavFusionMode);
    final nextCarModel = FeatureScreenConfig.normalizeCarModel(
        featureCarModel ?? _status.featureCarModel);
    final nextCarStyle = FeatureScreenConfig.normalizeCarStyle(
        featureCarStyle ?? _status.featureCarStyle);

    final optimistic = _status.copyWith(
      enabled: turnOn && target != null,
      displayId: target?.id ?? _status.displayId,
      displayName: target?.name ?? _status.displayName,
      fontSp: fontSp ?? _status.fontSp,
      solidBackground: nextSolid,
      yRatio: nextLyricY,
      accent: nextAccent,
      followTheme: nextFollow,
      style: nextStyle,
      motion: motion ?? _status.motion,
      showTrafficLight: showTrafficLight ?? _status.showTrafficLight,
      showLyrics: showLyrics ?? _status.showLyrics,
      safeMargin: nextMargin,
      lyricYRatio: nextLyricY,
      trafficYRatio: nextTrafficY,
      trafficScale: nextScale,
      navCompact: navCompact ?? _status.navCompact,
      nightDim: nightDim ?? _status.nightDim,
      forceDimSwitch: forceDimSwitch ?? _status.forceDimSwitch,
      preferClusterOverNav:
          preferClusterOverNav ?? _status.preferClusterOverNav,
      showDesktopBackground:
          showDesktopBackground ?? _status.showDesktopBackground,
      featureMode: nextFeatureMode,
      featureTheme: nextFeatureTheme,
      featureSyncQnxTheme: nextSyncQnx,
      featureOuterMode: nextOuterMode,
      featureCenterSlot: nextCenterSlot,
      featureRightSlot: nextRightSlot,
      featureLeftAlignX: nextLeftX,
      featureLeftAlignY: nextLeftY,
      featureRightAlignX: nextRightX,
      featureDialScale: nextDialScale,
      featureWallpaper: nextWallpaper,
      featureSpectrumStyle: nextSpectrumStyle,
      featureShowIntegratedLyrics: nextIntegratedLyrics,
      featureAlwaysShowTrafficLight: nextAlwaysTl,
      featureNavFusionMode: nextNavFusion,
      featureCarModel: nextCarModel,
      featureCarStyle: nextCarStyle,
    );
    if (optimistic != _status) {
      _dragMargin.value = null;
      _dragLyricY.value = null;
      _dragTrafficY.value = null;
      _dragLeftX.value = null;
      _dragLeftY.value = null;
      _dragRightX.value = null;
      _dragDialScale.value = null;
      setState(() => _status = optimistic);
    }

    final next = await _client.apply(
      display: turnOn ? target : null,
      fontSp: optimistic.fontSp,
      solidBackground: optimistic.solidBackground,
      xRatio: 0.5,
      yRatio: optimistic.lyricYRatio,
      widthRatio: (1.0 - 2.0 * optimistic.safeMargin).clamp(0.2, 1.0),
      rows: optimistic.rows,
      accent: optimistic.accent,
      followTheme: optimistic.followTheme,
      style: optimistic.style,
      motion: optimistic.motion,
      showTrafficLight: optimistic.showTrafficLight,
      showLyrics: optimistic.showLyrics,
      safeMargin: optimistic.safeMargin,
      lyricYRatio: optimistic.lyricYRatio,
      trafficYRatio: optimistic.trafficYRatio,
      trafficScale: optimistic.trafficScale,
      navCompact: optimistic.navCompact,
      nightDim: optimistic.nightDim,
      forceDimSwitch: optimistic.forceDimSwitch,
      preferClusterOverNav: optimistic.preferClusterOverNav,
      showDesktopBackground: optimistic.showDesktopBackground,
      featureMode: optimistic.featureMode,
      featureTheme: optimistic.featureTheme,
      featureSyncQnxTheme: optimistic.featureSyncQnxTheme,
      featureOuterMode: optimistic.featureOuterMode,
      featureCenterSlot: optimistic.featureCenterSlot,
      featureRightSlot: optimistic.featureRightSlot,
      featureLeftAlignX: optimistic.featureLeftAlignX,
      featureLeftAlignY: optimistic.featureLeftAlignY,
      featureRightAlignX: optimistic.featureRightAlignX,
      featureDialScale: optimistic.featureDialScale,
      featureWallpaper: optimistic.featureWallpaper,
      featureSpectrumStyle: optimistic.featureSpectrumStyle,
      featureShowIntegratedLyrics: optimistic.featureShowIntegratedLyrics,
      featureAlwaysShowTrafficLight: optimistic.featureAlwaysShowTrafficLight,
      featureNavFusionMode: optimistic.featureNavFusionMode,
      featureCarModel: optimistic.featureCarModel,
      featureCarStyle: optimistic.featureCarStyle,
    );
    if (!mounted) return;
    final resolved = next.report == ClusterLyrics.bridgeUnavailable
        ? _status.copyWith(report: next.report)
        : next;
    if (resolved != _status) {
      setState(() => _status = resolved);
    }
    if (display != null && !next.enabled) _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final isFeature = _isFeatureScreenSelected;
    final showDialOptions = isFeature &&
        _status.featureMode != FeatureScreenConfig.modeScreensaver;
    final leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _castBlock(s),
        if (isFeature) ...[
          SizedBox(height: Design.dz(8)),
          _featureModeBlock(s),
        ],
        SizedBox(height: Design.dz(8)),
        _contentBlock(s),
        SizedBox(height: Design.dz(8)),
        _dimGateBlock(s),
      ],
    );
    final rightColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepaintBoundary(child: _previewBlock(s)),
        SizedBox(height: Design.dz(6)),
        if (showDialOptions)
          _featureDialCustomizeBlock(s)
        else ...[
          _layoutBlock(s),
          SizedBox(height: Design.dz(6)),
          _styleBlock(s),
        ],
      ],
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 25,
          child: SingleChildScrollView(
            key: const PageStorageKey('cluster-settings-left'),
            child: leftColumn,
          ),
        ),
        SizedBox(width: Design.dz(12)),
        Expanded(
          flex: 27,
          child: SingleChildScrollView(
            key: const PageStorageKey('cluster-settings-right'),
            child: rightColumn,
          ),
        ),
      ],
    );
  }

  Widget _label(SurfaceStyle s, String text) => Text(
        l10n(text),
        style: TextStyle(fontSize: Design.dz(13), color: s.muted),
      );

  Widget _switchRow(
    SurfaceStyle s,
    String key,
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool>? onChanged,
  ) =>
      InkWell(
        key: ValueKey(key),
        borderRadius: BorderRadius.circular(Design.dz(10)),
        onTap: onChanged == null ? null : () => onChanged(!value),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: Design.dz(5.5)),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Design.dz(13.5),
                        color: s.text.withValues(alpha: onChanged == null ? .5 : .92),
                      ),
                    ),
                    SizedBox(height: Design.dz(2)),
                    Text(
                      l10n(subtitle),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: Design.dz(11), color: s.muted),
                    ),
                  ],
                ),
              ),
              SizedBox(width: Design.dz(12)),
              DesignSwitch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      );

  Widget _castBlock(SurfaceStyle s) => SettingBlock(
        title: l10n('仪表投屏'),
        dense: true,
        padding: _pad,
        note: l10n(_status.enabled ? '已开启' : '未开启'),
        trailing: DesignSwitch(
          key: const ValueKey('cluster-lyrics-switch'),
          value: _status.enabled,
          onChanged: _loading
              ? null
              : (value) async {
                  if (value) {
                    final target = _selected ?? _firstSecondary;
                    if (target == null) return;
                    await _apply(display: target, enabled: true);
                  } else {
                    await _apply(enabled: false);
                  }
                },
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: Design.dz(6),
                  height: Design.dz(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _status.enabled ? s.accent : s.disabled,
                  ),
                ),
                SizedBox(width: Design.dz(7)),
                Expanded(
                  child: Text(
                    l10n(_status.report.isEmpty ? '尚未尝试投射' : _status.report),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Design.dz(12),
                      color: _status.enabled ? s.accent : s.muted,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _loading ? null : _load,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.symmetric(horizontal: Design.dz(6)),
                  ),
                  child: Text(l10n('重新扫描'),
                      style: TextStyle(fontSize: Design.dz(11.5))),
                ),
              ],
            ),
            SizedBox(height: Design.dz(3)),
            Text(
              l10n(_status.lyricSummary),
              key: const ValueKey('cluster-lyric-summary'),
              style: TextStyle(
                fontSize: Design.dz(11.5),
                color: _status.lyricLines > 0 ? s.accent : s.muted,
              ),
            ),
            SizedBox(height: Design.dz(8)),
            if (!_loading && _displays.isEmpty)
              Text(
                l10n('这台车机没有向应用暴露任何副屏，仪表浮层无法投出。'),
                style: TextStyle(fontSize: Design.dz(12.5), color: s.muted),
              )
            else
              Wrap(
                spacing: Design.dz(8),
                runSpacing: Design.dz(8),
                children: [
                  for (final display in _displays)
                    SizedBox(
                      width: Design.dz(170),
                      height: Design.dz(46),
                      child: ChoiceButton(
                        key: ValueKey('cluster-display-${display.id}'),
                        kind: ChoiceKind.filled,
                        height: 46,
                        radius: 11,
                        selected: (_selected ?? _firstSecondary)?.id == display.id,
                        onPressed: _loading
                            ? null
                            : () => _apply(
                                  display: _status.enabled &&
                                          _selected?.id == display.id
                                      ? null
                                      : display,
                                  enabled: !(_status.enabled &&
                                      _selected?.id == display.id),
                                ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              l10n(display.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: Design.dz(13)),
                            ),
                            Text(
                              display.width > 0
                                  ? '${display.width}×${display.height}${display.presentation ? ' · 副屏' : ''}'
                                  : l10n('分辨率未知'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: Design.dz(10.5),
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            if ((_selected ?? _firstSecondary) != null) ...[
              SizedBox(height: Design.dz(6)),
              Text(
                '${(_selected ?? _firstSecondary)!.label} · ${l10n((_selected ?? _firstSecondary)!.presentation ? '系统标记为副屏' : '系统未标记为副屏')}',
                style: TextStyle(
                  fontSize: Design.dz(11),
                  color: s.muted,
                  height: LauncherType.lineLoose,
                ),
              ),
            ],
          ],
        ),
      );

  Widget _featureModeBlock(SurfaceStyle s) => SettingBlock(
        key: const ValueKey('cluster-feature-mode-block'),
        title: l10n('UNI 特色屏模式'),
        note: l10n(FeatureScreenConfig.modeLabel(_status.featureMode)),
        dense: true,
        padding: _pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (final (index, mode) in FeatureScreenConfig.modes.indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                          right: index == FeatureScreenConfig.modes.length - 1
                              ? 0
                              : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('feature-mode-choice-$mode'),
                        kind: ChoiceKind.filled,
                        height: 40,
                        radius: 10,
                        selected: _status.featureMode == mode,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureMode: mode),
                        child: Text(
                          l10n(FeatureScreenConfig.modeLabel(mode)),
                          style: TextStyle(fontSize: Design.dz(13)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: Design.dz(6)),
            Text(
              l10n(FeatureScreenConfig.modeDescription(_status.featureMode)),
              style: TextStyle(
                fontSize: Design.dz(11.5),
                color: s.muted,
                height: LauncherType.lineLoose,
              ),
            ),
            if (_status.featureMode == FeatureScreenConfig.modeScreensaver) ...[
              SizedBox(height: Design.dz(4)),
              Text(
                l10n('屏保样式（含频谱文字的歌词 / 自定义文字）请在左侧「壁纸屏保」中设置，特色屏会实时同步。'),
                style: TextStyle(
                  fontSize: Design.dz(11),
                  color: s.accent,
                  height: LauncherType.lineLoose,
                ),
              ),
            ],
          ],
        ),
      );

  Widget _featureDialCustomizeBlock(SurfaceStyle s) {
    final isMega = _status.featureMode == FeatureScreenConfig.modeMegaDial;
    final isGt = _status.featureMode == FeatureScreenConfig.modeMinimalGt;
    final rightSlots = isMega
        ? FeatureScreenConfig.megaRightSlots
        : FeatureScreenConfig.twinRightSlots;
    return SettingBlock(
      key: const ValueKey('cluster-feature-dial-block'),
      title: l10n(isGt
          ? '极简超跑自定义'
          : (isMega ? '大炮筒自定义' : '双炮筒自定义')),
      note: l10n(FeatureScreenConfig.themeLabel(_status.featureTheme)),
      dense: true,
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '联动配色')),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(6),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final theme in FeatureScreenConfig.themes)
                      ChoiceButton(
                        key: ValueKey('feature-theme-$theme'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: _status.featureTheme == theme,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureTheme: theme),
                        child: Text(
                          l10n(FeatureScreenConfig.themeLabel(theme)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          _switchRow(
            s,
            'feature-sync-qnx-theme',
            '同步原厂仪表配色',
            '通过 DM_FUNC_DIM_THEME_SET 联动 QNX 顶底栏色系',
            _status.featureSyncQnxTheme,
            _loading ? null : (v) => _apply(featureSyncQnxTheme: v),
          ),
          if (_status.qnxThemeReport.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(bottom: Design.dz(6)),
              child: Text(
                l10n(_status.qnxThemeReport),
                key: const ValueKey('feature-qnx-theme-report'),
                style: TextStyle(fontSize: Design.dz(11), color: s.muted),
              ),
            ),
          if (isMega) ...[
            Row(
              children: [
                SizedBox(width: Design.dz(80), child: _label(s, '外环刻度')),
                for (final (idx, outer)
                    in FeatureScreenConfig.outerModes.indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: idx == 1 ? 0 : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('feature-outer-$outer'),
                        kind: ChoiceKind.filled,
                        height: 34,
                        radius: 9,
                        selected: _status.featureOuterMode == outer,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureOuterMode: outer),
                        child: Text(
                          l10n(FeatureScreenConfig.outerModeLabel(outer)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: Design.dz(6)),
          ] else if (!isGt) ...[
            Row(
              children: [
                SizedBox(width: Design.dz(80), child: _label(s, '中央舞台')),
                for (final (idx, slot)
                    in FeatureScreenConfig.centerSlots.indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                          right: idx == FeatureScreenConfig.centerSlots.length - 1
                              ? 0
                              : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('feature-center-slot-$slot'),
                        kind: ChoiceKind.filled,
                        height: 34,
                        radius: 9,
                        selected: _status.featureCenterSlot == slot,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureCenterSlot: slot),
                        child: Text(
                          l10n(FeatureScreenConfig.centerSlotLabel(slot)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: Design.dz(6)),
          ],
          if (!isGt)
            Row(
              children: [
                SizedBox(
                  width: Design.dz(80),
                  child: _label(s, isMega ? '右翼插槽' : '右圆芯'),
                ),
                Expanded(
                  child: Wrap(
                    spacing: Design.dz(6),
                    runSpacing: Design.dz(6),
                    children: [
                      for (final slot in rightSlots)
                        ChoiceButton(
                          key: ValueKey('feature-right-slot-$slot'),
                          kind: ChoiceKind.filled,
                          height: 32,
                          radius: 9,
                          shrink: true,
                          selected: _status.featureRightSlot == slot,
                          onPressed: _loading
                              ? null
                              : () => _apply(featureRightSlot: slot),
                          child: Text(
                            l10n(FeatureScreenConfig.rightSlotLabel(slot)),
                            style: TextStyle(fontSize: Design.dz(12)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          SizedBox(height: Design.dz(6)),
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '车型车模')),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(6),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final model in FeatureScreenConfig.carModels)
                      ChoiceButton(
                        key: ValueKey('feature-car-model-$model'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: _status.featureCarModel == model,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureCarModel: model),
                        child: Text(
                          l10n(FeatureScreenConfig.carModelLabel(model)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: Design.dz(6)),
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '车模风格')),
              for (final (idx, cs) in FeatureScreenConfig.carStyles.indexed)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: idx == 1 ? 0 : Design.dz(6)),
                    child: ChoiceButton(
                      key: ValueKey('feature-car-style-$cs'),
                      kind: ChoiceKind.filled,
                      height: 32,
                      radius: 9,
                      selected: _status.featureCarStyle == cs,
                      onPressed: _loading
                          ? null
                          : () => _apply(featureCarStyle: cs),
                      child: Text(
                        l10n(FeatureScreenConfig.carStyleLabel(cs)),
                        style: TextStyle(fontSize: Design.dz(12)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: Design.dz(6)),
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '仪表壁纸')),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(6),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final wp in FeatureScreenConfig.wallpapers)
                      ChoiceButton(
                        key: ValueKey('feature-wallpaper-$wp'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: _status.featureWallpaper == wp,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureWallpaper: wp),
                        child: Text(
                          l10n(FeatureScreenConfig.wallpaperLabel(wp)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (_status.featureWallpaper == FeatureScreenConfig.wallpaperDesktop)
            Padding(
              padding: EdgeInsets.only(top: Design.dz(4), left: Design.dz(80)),
              child: Text(
                l10n('与桌面同步静态、动态、视频壁纸及轮播，并自动叠加暗化遮罩保障刻度可读'),
                style: TextStyle(fontSize: Design.dz(11), color: s.muted),
              ),
            ),
          SizedBox(height: Design.dz(6)),
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '频谱融合')),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(6),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final spec in FeatureScreenConfig.spectrumStyles)
                      ChoiceButton(
                        key: ValueKey('feature-spectrum-$spec'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: _status.featureSpectrumStyle == spec,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureSpectrumStyle: spec),
                        child: Text(
                          l10n(FeatureScreenConfig.spectrumStyleLabel(spec)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          _switchRow(
            s,
            'feature-integrated-lyrics',
            '融合歌词胶囊',
            isMega ? '收在左区下方空白处，不抢主表盘' : '悬浮在红绿灯与车尾之间',
            _status.featureShowIntegratedLyrics,
            _loading
                ? null
                : (v) => _apply(featureShowIntegratedLyrics: v),
          ),
          _switchRow(
            s,
            'feature-always-traffic-light',
            '红绿灯无信号常驻',
            '无路口信号时显示暗灰待机胶囊，不自动隐藏',
            _status.featureAlwaysShowTrafficLight,
            _loading
                ? null
                : (v) => _apply(featureAlwaysShowTrafficLight: v),
          ),
          SizedBox(height: Design.dz(6)),
          Row(
            children: [
              SizedBox(width: Design.dz(80), child: _label(s, '导航融合')),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(6),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final nf in FeatureScreenConfig.navFusionModes)
                      ChoiceButton(
                        key: ValueKey('feature-nav-fusion-$nf'),
                        kind: ChoiceKind.filled,
                        height: 32,
                        radius: 9,
                        shrink: true,
                        selected: _status.featureNavFusionMode == nf,
                        onPressed: _loading
                            ? null
                            : () => _apply(featureNavFusionMode: nf),
                        child: Text(
                          l10n(FeatureScreenConfig.navFusionLabel(nf)),
                          style: TextStyle(fontSize: Design.dz(12)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.only(top: Design.dz(4), left: Design.dz(80)),
            child: Text(
              l10n(switch (_status.featureNavFusionMode) {
                FeatureScreenConfig.navInset =>
                  '复用桌面高德单个实例的共享纹理（未启动高德时自动退回矢量引导）',
                FeatureScreenConfig.navBackdrop =>
                  '将共享高德地图铺满暗化底图，表盘浮在最上层（需先关闭高德自带飞屏）',
                FeatureScreenConfig.navOff => '不在特色屏显示导航转向信息',
                _ => '监听高德标准引导广播重绘纯矢量转向 HUD，零额外 GPU 开销',
              }),
              style: TextStyle(fontSize: Design.dz(11), color: s.muted),
            ),
          ),
          if (!isMega) ...[
            SizedBox(height: Design.dz(6)),
            ValueListenableBuilder<double?>(
              valueListenable: _dragDialScale,
              builder: (context, drag, _) {
                final v = FeatureScreenConfig.clampScale(
                    drag ?? _status.featureDialScale);
                return _miniSlider(
                  s,
                  label: '圆盘缩放',
                  sliderKey: 'feature-dial-scale-slider',
                  value: v,
                  min: FeatureScreenConfig.minDialScale,
                  max: FeatureScreenConfig.maxDialScale,
                  display: '${(v * 100).round()}%',
                  onChanged:
                      _loading ? null : (n) => _dragDialScale.value = n,
                  onEnd:
                      _loading ? null : (n) => _apply(featureDialScale: n),
                );
              },
            ),
            ValueListenableBuilder<double?>(
              valueListenable: _dragLeftX,
              builder: (context, drag, _) {
                final v = FeatureScreenConfig.clampOffset(
                    drag ?? _status.featureLeftAlignX);
                return _miniSlider(
                  s,
                  label: '左侧水平平移',
                  sliderKey: 'feature-left-x-slider',
                  value: v,
                  min: FeatureScreenConfig.minAlignOffset,
                  max: FeatureScreenConfig.maxAlignOffset,
                  display: '${(v * 100).round()}%',
                  onChanged: _loading ? null : (n) => _dragLeftX.value = n,
                  onEnd: _loading ? null : (n) => _apply(featureLeftAlignX: n),
                );
              },
            ),
            ValueListenableBuilder<double?>(
              valueListenable: _dragLeftY,
              builder: (context, drag, _) {
                final v = FeatureScreenConfig.clampOffset(
                    drag ?? _status.featureLeftAlignY);
                return _miniSlider(
                  s,
                  label: '左圆垂直微调',
                  sliderKey: 'feature-left-y-slider',
                  value: v,
                  min: FeatureScreenConfig.minAlignOffset,
                  max: FeatureScreenConfig.maxAlignOffset,
                  display: '${(v * 100).round()}%',
                  onChanged: _loading ? null : (n) => _dragLeftY.value = n,
                  onEnd: _loading ? null : (n) => _apply(featureLeftAlignY: n),
                );
              },
            ),
          ],
          SizedBox(height: isMega ? Design.dz(6) : 0),
          ValueListenableBuilder<double?>(
            valueListenable: _dragRightX,
            builder: (context, drag, _) {
              final v = FeatureScreenConfig.clampOffset(
                  drag ?? _status.featureRightAlignX);
              return _miniSlider(
                s,
                label: '右侧水平平移',
                sliderKey: 'feature-right-x-slider',
                value: v,
                min: FeatureScreenConfig.minAlignOffset,
                max: FeatureScreenConfig.maxAlignOffset,
                display: '${(v * 100).round()}%',
                onChanged: _loading ? null : (n) => _dragRightX.value = n,
                onEnd: _loading ? null : (n) => _apply(featureRightAlignX: n),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _miniSlider(
    SurfaceStyle s, {
    required String label,
    required String sliderKey,
    required double value,
    required double min,
    required double max,
    required String display,
    required ValueChanged<double>? onChanged,
    required ValueChanged<double>? onEnd,
  }) =>
      Row(
        children: [
          SizedBox(width: Design.dz(86), child: _label(s, label)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 12),
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                key: ValueKey(sliderKey),
                min: min,
                max: max,
                value: value.clamp(min, max),
                onChanged: onChanged,
                onChangeEnd: onEnd,
              ),
            ),
          ),
          SizedBox(
            width: Design.dz(42),
            child: Text(
              display,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: Design.dz(12),
                color: s.text.withValues(alpha: .9),
              ),
            ),
          ),
        ],
      );

  Widget _contentBlock(SurfaceStyle s) => SettingBlock(
        title: l10n('显示内容'),
        note: l10n('2 个独立小窗'),
        dense: true,
        padding: _pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _switchRow(
              s,
              'cluster-show-traffic',
              '顶部居中红绿灯',
              '仅显示箭头与倒计时，无信号自动隐藏',
              _status.showTrafficLight,
              _loading ? null : (v) => _apply(showTrafficLight: v),
            ),
            _switchRow(
              s,
              'cluster-show-lyrics',
              '底部纯歌词',
              '2.27× 突出当前行，超长句自动换行，上下 20% 渐隐',
              _status.showLyrics,
              _loading ? null : (v) => _apply(showLyrics: v),
            ),
            _switchRow(
              s,
              'cluster-nav-compact',
              '导航时自动收薄',
              '监测高德导航状态，自动压薄歌词窗给地图让位',
              _status.navCompact,
              _loading ? null : (v) => _apply(navCompact: v),
            ),
            _switchRow(
              s,
              'cluster-night-dim',
              '夜间防眩光',
              '跟随车机昼夜状态自动柔和亮度与光晕',
              _status.nightDim,
              _loading ? null : (v) => _apply(nightDim: v),
            ),
            _switchRow(
              s,
              'cluster-show-wallpaper',
              '投射桌面背景',
              '未导航时把当前桌面壁纸铺到副屏，高德导航开始后自动让出地图',
              _status.showDesktopBackground,
              _loading ? null : (v) => _apply(showDesktopBackground: v),
            ),
          ],
        ),
      );

  Widget _dimGateBlock(SurfaceStyle s) => SettingBlock(
        title: l10n('常开副屏通道'),
        note: l10n('实验'),
        dense: true,
        padding: _pad,
        trailing: DesignSwitch(
          key: const ValueKey('cluster-force-dim-switch'),
          value: _status.forceDimSwitch,
          onChanged: _loading ? null : (v) => _apply(forceDimSwitch: v),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n('针对「没开导航仪表挡住副屏」的车型：尝试调用 setPresentationToDimSwitch。默认在高德开始导航时自动让出控制权。'),
              style: TextStyle(
                fontSize: Design.dz(11.5),
                color: s.muted,
                height: LauncherType.lineLoose,
              ),
            ),
            SizedBox(height: Design.dz(6)),
            _switchRow(
              s,
              'cluster-prefer-over-nav',
              '优先占用副屏（不让给导航）',
              '导航中仍保持请求副屏通道且不压薄面板；如 QNX 硬抢则以实车优先级为准',
              _status.preferClusterOverNav,
              _loading
                  ? null
                  : (v) => _apply(
                        forceDimSwitch: v ? true : _status.forceDimSwitch,
                        preferClusterOverNav: v,
                      ),
            ),
            SizedBox(height: Design.dz(6)),
            Text(
              l10n(_status.dimGateReport.isEmpty ? '未开启' : _status.dimGateReport),
              key: const ValueKey('cluster-dim-report'),
              style: TextStyle(
                fontSize: Design.dz(11.5),
                color: _status.forceDimSwitch ? s.accent : s.muted,
              ),
            ),
          ],
        ),
      );

  Widget _previewBlock(SurfaceStyle s) {
    final isDialFeature = _isFeatureScreenSelected &&
        _status.featureMode != FeatureScreenConfig.modeScreensaver;
    return SettingBlock(
      title: l10n('实时预览 · ${_selected?.name ?? '仪表副屏'}'),
      note: l10n(isDialFeature
          ? FeatureScreenConfig.modeLabel(_status.featureMode)
          : '虚线内为表盘安全区'),
      dense: true,
      padding: _pad,
      trailing: TextButton(
        key: const ValueKey('cluster-position-reset'),
        onPressed: _loading
            ? null
            : () => isDialFeature
                ? _apply(
                    featureLeftAlignX: 0.0,
                    featureLeftAlignY: 0.0,
                    featureRightAlignX: 0.0,
                    featureDialScale: 1.0,
                  )
                : _apply(
                    safeMargin: ClusterLayout.defaultSafeMargin,
                    lyricYRatio: ClusterLayout.defaultLyricY,
                    trafficYRatio: ClusterLayout.defaultTrafficY,
                  ),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.symmetric(horizontal: Design.dz(6)),
        ),
        child: Text(l10n('恢复默认'),
            style: TextStyle(fontSize: Design.dz(11.5))),
      ),
      child: isDialFeature
          ? ValueListenableBuilder<double?>(
              valueListenable: _dragLeftX,
              builder: (context, lx, _) => ValueListenableBuilder<double?>(
                valueListenable: _dragLeftY,
                builder: (context, ly, _) => ValueListenableBuilder<double?>(
                  valueListenable: _dragRightX,
                  builder: (context, rx, _) => ValueListenableBuilder<double?>(
                    valueListenable: _dragDialScale,
                    builder: (context, sc, _) => AspectRatio(
                      aspectRatio: 1920 / 720,
                      child: ClipRRect(
                        key: const ValueKey('feature-cluster-preview'),
                        borderRadius: BorderRadius.circular(Design.dz(10)),
                        child: FeatureClusterMiniPreview(
                          config: _status.featureScreenConfig.copyWith(
                            leftAlignX: lx,
                            leftAlignY: ly,
                            rightAlignX: rx,
                            dialScale: sc,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : ValueListenableBuilder<double?>(
              valueListenable: _dragMargin,
              builder: (context, m, _) => ValueListenableBuilder<double?>(
                valueListenable: _dragLyricY,
                builder: (context, ly, _) => ValueListenableBuilder<double?>(
                  valueListenable: _dragTrafficY,
                  builder: (context, ty, _) => _DualWindowPreview(
                    display: _selected,
                    status: _status,
                    safeMargin: m ?? _status.safeMargin,
                    lyricY: ly ?? _status.lyricYRatio,
                    trafficY: ty ?? _status.trafficYRatio,
                    onDragLyricY: _loading
                        ? null
                        : (v) =>
                            _dragLyricY.value = ClusterLayout.clampRatio(v),
                    onCommitLyricY: _loading
                        ? null
                        : () {
                            final v = _dragLyricY.value;
                            if (v != null) _apply(lyricYRatio: v);
                          },
                    onDragTrafficY: _loading
                        ? null
                        : (v) =>
                            _dragTrafficY.value = ClusterLayout.clampRatio(v),
                    onCommitTrafficY: _loading
                        ? null
                        : () {
                            final v = _dragTrafficY.value;
                            if (v != null) _apply(trafficYRatio: v);
                          },
                  ),
                ),
              ),
            ),
    );
  }

  Widget _layoutBlock(SurfaceStyle s) => SettingBlock(
        title: l10n('布局与字号'),
        note: l10n('圆角跟随桌面 (${_status.desktopRadius.round()})'),
        dense: true,
        padding: _pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<double?>(
              valueListenable: _dragMargin,
              builder: (context, drag, _) {
                final m = ClusterLayout.safeMargin(drag ?? _status.safeMargin);
                return Row(
                  children: [
                    SizedBox(
                      width: Design.dz(86),
                      child: _label(s, '表盘安全边距'),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                        ),
                        child: Slider(
                          key: const ValueKey('cluster-safe-margin-slider'),
                          min: ClusterLayout.minSafeMargin,
                          max: ClusterLayout.maxSafeMargin,
                          divisions: 20,
                          value: m,
                          onChanged: _loading
                              ? null
                              : (v) => _dragMargin.value = v,
                          onChangeEnd: _loading
                              ? null
                              : (v) => _apply(safeMargin: v),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: Design.dz(42),
                      child: Text(
                        '${(m * 100).round()}%',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: Design.dz(12.5),
                          color: s.text.withValues(alpha: .9),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            SizedBox(height: Design.dz(4)),
            Row(
              children: [
                SizedBox(
                  width: Design.dz(86),
                  child: _label(s, '红绿灯大小'),
                ),
                for (final (index, option) in const [
                  (ClusterLayout.trafficNormal, '标准'),
                  (ClusterLayout.trafficLarge, '放大'),
                  (ClusterLayout.trafficXLarge, '超大'),
                ].indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                          right: index == 2 ? 0 : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('cluster-tl-size-${option.$1}'),
                        kind: ChoiceKind.filled,
                        height: 36,
                        radius: 10,
                        selected: ClusterLayout.normalizeTrafficScale(
                                _status.trafficScale) ==
                            option.$1,
                        onPressed: _loading
                            ? null
                            : () => _apply(trafficScale: option.$1),
                        child: Text(
                          l10n(option.$2),
                          style: TextStyle(fontSize: Design.dz(12.5)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: Design.dz(6)),
            Row(
              children: [
                SizedBox(
                  width: Design.dz(86),
                  child: _label(s, '当前行字号'),
                ),
                _stepButton(
                  Icons.remove,
                  'cluster-font-down',
                  _loading || _fontIndex == 0
                      ? null
                      : () => _apply(fontSp: _fontSteps[_fontIndex - 1]),
                ),
                SizedBox(
                  width: Design.dz(64),
                  child: Center(
                    child: Text(
                      '${_status.fontSp.round()} sp',
                      style: TextStyle(
                        fontSize: Design.dz(14.5),
                        fontWeight: FontWeight.w500,
                        color: s.text.withValues(alpha: .92),
                      ),
                    ),
                  ),
                ),
                _stepButton(
                  Icons.add,
                  'cluster-font-up',
                  _loading || _fontIndex == _fontSteps.length - 1
                      ? null
                      : () => _apply(fontSp: _fontSteps[_fontIndex + 1]),
                ),
                const Spacer(),
                Text(
                  l10n('前后行自动 0.44×'),
                  style: TextStyle(fontSize: Design.dz(11), color: s.muted),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _styleBlock(SurfaceStyle s) {
    final normalizedStyle = ClusterLayout.normalizeStyle(_status.style);
    final motion = ClusterLayout.motion(_status.motion);
    return SettingBlock(
      title: l10n('材质与动效'),
      note: l10n('当前主题：${_status.desktopSkinLabel}'),
      dense: true,
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(width: Design.dz(86), child: _label(s, '底板材质')),
              for (final (index, option) in const [
                (ClusterLayout.styleTheme, '跟随桌面主题'),
                (ClusterLayout.stylePlain, '无底板透明'),
              ].indexed)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: index == 1 ? 0 : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('cluster-style-${option.$1}'),
                        kind: ChoiceKind.filled,
                        height: 36,
                        radius: 10,
                      selected: normalizedStyle == option.$1,
                      onPressed: _loading
                          ? null
                          : () => _apply(
                                style: option.$1,
                                solidBackground:
                                    option.$1 != ClusterLayout.stylePlain,
                              ),
                      child: Text(
                        l10n(option.$2),
                        style: TextStyle(fontSize: Design.dz(12.5)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
            SizedBox(height: Design.dz(6)),
            Row(
              children: [
                SizedBox(width: Design.dz(86), child: _label(s, '歌词动效')),
                for (final (index, option) in const [
                  (ClusterLayout.motionWords, '波浪逐字'),
                  (ClusterLayout.motionNone, '省电静态'),
                ].indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: index == 1 ? 0 : Design.dz(6)),
                      child: ChoiceButton(
                        key: ValueKey('cluster-motion-${option.$1}'),
                        kind: ChoiceKind.filled,
                        height: 36,
                        radius: 10,
                      selected: motion == option.$1,
                      onPressed:
                          _loading ? null : () => _apply(motion: option.$1),
                      child: Text(
                        l10n(option.$2),
                        style: TextStyle(fontSize: Design.dz(12.5)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: Design.dz(8)),
          Row(
            children: [
              SizedBox(width: Design.dz(86), child: _label(s, '高亮色')),
              ChoiceButton(
                key: const ValueKey('cluster-follow-theme'),
                kind: ChoiceKind.filled,
                height: Design.compactControlHeight,
                radius: 10,
                selected: _status.followTheme,
                onPressed: _loading
                    ? null
                    : () => _apply(
                          followTheme: !_status.followTheme,
                          accent: s.tintedText.toARGB32(),
                        ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: Design.dz(10)),
                  child: Text(
                    l10n('跟随主题'),
                    style: TextStyle(fontSize: Design.dz(12)),
                  ),
                ),
              ),
              SizedBox(width: Design.dz(10)),
              Expanded(
                child: Wrap(
                  spacing: Design.dz(8),
                  runSpacing: Design.dz(6),
                  children: [
                    for (final preset in accentPresets)
                      _swatch(
                        preset.dark,
                        selected: !_status.followTheme &&
                            (_status.accent & 0x00FFFFFF) ==
                                (preset.dark.toARGB32() & 0x00FFFFFF),
                        onTap: _loading
                            ? null
                            : () => _apply(
                                  followTheme: false,
                                  accent: preset.dark.toARGB32(),
                                ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepButton(IconData icon, String key, VoidCallback? onTap) =>
      Builder(builder: (context) {
        final s = SurfaceStyle.of(context);
        final button = OutlinedButton(
          key: ValueKey(key),
          style: s.weakSelectionStyle(false).copyWith(
                backgroundColor: s.liquidGlass
                    ? const WidgetStatePropertyAll(Colors.transparent)
                    : null,
                side: s.liquidGlass
                    ? const WidgetStatePropertyAll(BorderSide.none)
                    : null,
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                minimumSize: const WidgetStatePropertyAll(Size.zero),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
          onPressed: onTap,
          child: Icon(icon, size: Design.dz(16)),
        );
        return SizedBox(
          width: Design.dz(Design.compactControlHeight),
          height: Design.dz(Design.compactControlHeight),
          child: LiquidPress(
            enabled: onTap != null,
            child: s.liquidGlass
                ? LiquidMaterial(
                    radius: BorderRadius.circular(s.controlRadius),
                    shadow: false,
                    child: button,
                  )
                : button,
          ),
        );
      });

  Widget _swatch(Color color, {required bool selected, VoidCallback? onTap}) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: Design.dz(22),
          height: Design.dz(22),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(
              color: selected ? Colors.white : Colors.white.withValues(alpha: .25),
              width: selected ? 2.2 : 1,
            ),
            boxShadow: [
              if (selected)
                BoxShadow(
                  color: color.withValues(alpha: .55),
                  blurRadius: Design.dz(8),
                ),
            ],
          ),
        ),
      );
}

class _DualWindowPreview extends StatelessWidget {
  const _DualWindowPreview({
    required this.display,
    required this.status,
    required this.safeMargin,
    required this.lyricY,
    required this.trafficY,
    this.onDragLyricY,
    this.onCommitLyricY,
    this.onDragTrafficY,
    this.onCommitTrafficY,
  });

  final ClusterDisplay? display;
  final ClusterCastStatus status;
  final double safeMargin;
  final double lyricY;
  final double trafficY;
  final ValueChanged<double>? onDragLyricY;
  final VoidCallback? onCommitLyricY;
  final ValueChanged<double>? onDragTrafficY;
  final VoidCallback? onCommitTrafficY;

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final w = (display?.width ?? 0) > 0 ? display!.width : 1920;
    final h = (display?.height ?? 0) > 0 ? display!.height : 720;
    final aspect = w / h;
    final frameless =
        ClusterLayout.normalizeStyle(status.style) == ClusterLayout.stylePlain;
    final accent = status.followTheme ? s.tintedText : Color(status.accent);
    final radius = s.zeroEdge ? 0.0 : (s.radius * 0.42).clamp(0.0, 14.0);
    final tlFactor = ClusterLayout.trafficScaleFactor(status.trafficScale);

    return LayoutBuilder(builder: (context, constraints) {
      final boxW = constraints.maxWidth;
      final boxH = (aspect > 0 ? boxW / aspect : boxW * 0.375).clamp(98.0, 142.0);
      final marginPx = boxW * ClusterLayout.safeMargin(safeMargin);
      final lyricW = (boxW - marginPx * 2).clamp(40.0, boxW);
      final lyricH = (boxH * (status.navCompact && status.navigating ? 0.16 : 0.22))
          .clamp(34.0, boxH * 0.42);
      final lyricTop = (boxH * ClusterLayout.clampRatio(lyricY) - lyricH / 2)
          .clamp(0.0, boxH - lyricH);
      final tlH = (boxH * 0.13 * tlFactor).clamp(18.0, 34.0);
      final tlTop = (boxH * ClusterLayout.clampRatio(trafficY) - tlH / 2)
          .clamp(0.0, boxH - tlH);

      final glassBg = frameless
          ? Colors.transparent
          : (s.liquidGlass
              ? const Color(0x1EFFFFFF)
              : const Color(0x7014181A));
      final glassEdge = frameless
          ? Colors.transparent
          : (s.liquidGlass
              ? const Color(0x5CE4F2FF)
              : const Color(0x28FFFFFF));

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: boxW,
            height: boxH,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Design.dz(10)),
              gradient: const RadialGradient(
                center: Alignment(0, -0.1),
                radius: 0.9,
                colors: [Color(0xFF1A2F44), Color(0xFF070B10)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: .14)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Design.dz(10)),
              child: Stack(
                children: [
                  // OEM left & right gauges hint
                  Positioned(
                    left: boxW * 0.045,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Text(
                        '68',
                        style: TextStyle(
                          fontSize: boxH * 0.18,
                          fontWeight: FontWeight.w500,
                          color: Colors.white.withValues(alpha: .20),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: boxW * 0.045,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Text(
                        '1.8',
                        style: TextStyle(
                          fontSize: boxH * 0.18,
                          fontWeight: FontWeight.w500,
                          color: Colors.white.withValues(alpha: .20),
                        ),
                      ),
                    ),
                  ),
                  // Safe-zone vertical guide lines
                  Positioned(
                    left: marginPx,
                    top: 0,
                    bottom: 0,
                    child: Container(
                      width: 1,
                      color: const Color(0x7019F0CB),
                    ),
                  ),
                  Positioned(
                    right: marginPx,
                    top: 0,
                    bottom: 0,
                    child: Container(
                      width: 1,
                      color: const Color(0x7019F0CB),
                    ),
                  ),
                  // Window #1: Top-centered Traffic Light
                  if (status.showTrafficLight)
                    Positioned(
                      top: tlTop,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: GestureDetector(
                          key: const ValueKey('cluster-preview-traffic'),
                          onVerticalDragUpdate: onDragTrafficY == null
                              ? null
                              : (d) => onDragTrafficY!(
                                  trafficY + d.delta.dy / boxH),
                          onVerticalDragEnd: onCommitTrafficY == null
                              ? null
                              : (_) => onCommitTrafficY!(),
                          child: Container(
                            height: tlH,
                            padding: EdgeInsets.symmetric(horizontal: 10 * tlFactor),
                            decoration: BoxDecoration(
                              color: glassBg,
                              borderRadius: BorderRadius.circular(radius),
                              border: Border.all(color: glassEdge),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('← 24',
                                    style: TextStyle(
                                      fontSize: tlH * 0.48,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFFFF6B6B),
                                    )),
                                SizedBox(width: 8 * tlFactor),
                                Text('↑ 18',
                                    style: TextStyle(
                                      fontSize: tlH * 0.48,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF3BE29A),
                                    )),
                                SizedBox(width: 8 * tlFactor),
                                Text('→ 03',
                                    style: TextStyle(
                                      fontSize: tlH * 0.48,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFFFFBD59),
                                    )),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Window #2: Bottom-centered Pure Lyrics
                  if (status.showLyrics)
                    Positioned(
                      left: marginPx,
                      top: lyricTop,
                      width: lyricW,
                      height: lyricH,
                      child: GestureDetector(
                        key: const ValueKey('cluster-preview-lyrics'),
                        onVerticalDragUpdate: onDragLyricY == null
                            ? null
                            : (d) =>
                                onDragLyricY!(lyricY + d.delta.dy / boxH),
                        onVerticalDragEnd: onCommitLyricY == null
                            ? null
                            : (_) => onCommitLyricY!(),
                        child: Container(
                          decoration: BoxDecoration(
                            color: glassBg,
                            borderRadius: BorderRadius.circular(radius),
                            border: Border.all(color: glassEdge),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: ShaderMask(
                            blendMode: BlendMode.dstIn,
                            shaderCallback: (bounds) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.2, 0.8, 1.0],
                            ).createShader(bounds),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  l10n('从前从前有个人爱你很久'),
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: lyricH * 0.17,
                                    color: Colors.white.withValues(alpha: .36),
                                    height: 1.15,
                                  ),
                                ),
                                Text(
                                  l10n('但偏偏风渐渐 把距离吹得好远'),
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: lyricH * 0.34,
                                    fontWeight: FontWeight.w500,
                                    color: accent,
                                    height: 1.25,
                                  ),
                                ),
                                Text(
                                  l10n('好不容易又能再多爱一天'),
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: lyricH * 0.17,
                                    color: Colors.white.withValues(alpha: .38),
                                    height: 1.15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: Design.dz(5)),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n('拖动红绿灯或歌词条可微调纵向位置'),
                  style: TextStyle(fontSize: Design.dz(10.5), color: s.muted),
                ),
              ),
              Text(
                '${l10n('边距')} ${(ClusterLayout.safeMargin(safeMargin) * 100).round()}% · ${l10n('同步桌面圆角')}',
                style: TextStyle(fontSize: Design.dz(10.5), color: s.muted),
              ),
            ],
          ),
        ],
      );
    });
  }
}
