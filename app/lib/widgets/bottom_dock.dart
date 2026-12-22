import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'card_content.dart';
import 'glass_surface.dart';
import 'liquid_press.dart';
import 'launcher_dialog.dart';
import 'dock_music_visual.dart';
import 'dock_music_progress_background.dart';
import 'shortcut_grid_picker.dart';
import 'uni_app_icon.dart';
import 'file_transfer_popup.dart';
import 'uni_icon.dart';
import 'dock_climate_button.dart';
import 'dock_nav_icons.dart';
import 'dock_window_scope.dart';
import 'native_slice_builder.dart';
import 'media_artwork.dart';
import 'marquee_text.dart';
import 'minus_one_guide.dart';
import 'scene_background.dart';
import '../model/vehicle_data.dart';
import '../model/simulation_mode.dart';
import 'vehicle_readout.dart';
import 'climate_panel.dart';
import 'circulation_icon.dart';
import 'climate_airflow.dart';
import '../l10n/uni_l10n.dart';

export 'climate_panel.dart' show showClimatePanel;

/// 快捷应用少时，空调栏和音乐栏按 1:3 比例吸纳多出来的剩余宽度（确保空调图标均匀
/// 舒展、音乐歌名/歌词/频谱拥有充足呼吸感，消除音乐栏与快捷应用之间的留白）；
/// 快捷应用占满时空调保持设计宽度，音乐栏收回。折叠与否仍按音乐栏的最小可用宽度
/// 判断，避免频谱开关把快捷图标挤成折叠按钮，或反过来把两栏撑破。
class _DockBandSplit {
  final double climate;
  final double music;
  final bool foldShortcuts;
  const _DockBandSplit(this.climate, this.music, this.foldShortcuts);
}

_DockBandSplit _shareDockBands({
  required double total,
  required int shortcutCount,
  required bool musicVisual,
}) {
  final gap = Design.px(_DockMetrics.groupSpacing);
  final climateMin = Design.px(_DockMetrics.climateWidth);
  final musicBase = Design.px(_DockMetrics.musicMaxWidth);
  final musicFoldMin = Design.px(musicVisual ? 520 : 400);
  final button = Design.px(_DockMetrics.shortcutButton);
  final shortcutGap = Design.px(_DockMetrics.shortcutGap);
  final inline = shortcutCount <= 0
      ? 0.0
      : shortcutCount * button +
          (shortcutCount > 1 ? (shortcutCount - 1) * shortcutGap : 0.0);
  final hasShortcuts = shortcutCount > 0;
  final bandGaps = hasShortcuts ? gap * 2 : gap;
  final roomForShortcuts = total - bandGaps - climateMin - musicFoldMin;
  final fold = hasShortcuts && roomForShortcuts < inline;
  final shortcutWidth = !hasShortcuts ? 0.0 : (fold ? button : inline);
  final pair = math.max(0.0, total - bandGaps - shortcutWidth);
  if (pair >= climateMin + musicBase) {
    final extra = pair - climateMin - musicBase;
    final climateExtra = extra / 4;
    return _DockBandSplit(
        climateMin + climateExtra, musicBase + (extra - climateExtra), fold);
  }
  if (pair >= climateMin) {
    return _DockBandSplit(climateMin, pair - climateMin, fold);
  }
  return _DockBandSplit(pair, 0, fold);
}

double _dockContentScale(String size) => switch (size) {
      'medium' => 1.14,
      'large' => 1.3,
      'extraLarge' => 1.45,
      _ => 1.0,
    };

/// 底栏统一的触控尺寸、图标基准和相邻控件间距，均以 1920 设计尺寸表示。
abstract final class _DockMetrics {
  static const double action = 56;
  static const double icon = 31;
  static const double navIcon = 36;
  static const double spacing = 2;
  /// 导航五键之间的间距。比播放键的 `spacing` 宽：空调栏收窄腾出的宽度全给这里，
  /// 否则会被 `Expanded` 的音乐区吃掉，前面五个图标仍然挤在一起。
  static const double navSpacing = 18;
  static const double groupSpacing = 10;
  static const double climateWidth = 644;
  static const double groupPadding = 12;
  static const double climateText = 22;
  static const double musicTitle = 17;
  static const double musicMaxWidth = 540;
  static const double shortcutButton = 46;
  static const double shortcutGap = navSpacing;
}

class BottomDock extends StatelessWidget {
  final LauncherController controller;
  const BottomDock({super.key, required this.controller});

  static List<Map<String, dynamic>> _resolveShortcuts(
    Map<String, dynamic> native,
    List<String> ids,
  ) {
    if (ids.isEmpty) return const <Map<String, dynamic>>[];
    final rawApps = native['apps'];
    final byId = <String, Map<String, dynamic>>{};
    if (rawApps is List) {
      final wanted = ids.toSet();
      for (final raw in rawApps) {
        if (raw is Map && raw['id'] is String) {
          final id = raw['id'] as String;
          if (wanted.contains(id)) {
            byId[id] = raw is Map<String, dynamic>
                ? raw
                : Map<String, dynamic>.from(raw);
          }
        }
      }
    }
    return <Map<String, dynamic>>[
      for (final id in ids)
        byId[id] ??
            <String, dynamic>{
              'id': id,
              'label': id.split('/').first.split('.').last,
            },
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller,
            s = SurfaceStyle.of(context),
            dockScale = _dockContentScale(c.appearance.dockSize),
            dockBarH = Design.px(c.appearance.dockHeightPx),
            capsuleH = Design.px(switch (c.appearance.dockHeight) {
              'tall' => 84.0,
              'oem' => 100.0,
              _ => 72.0,
            }),
            showMusicLyrics = c.appearance.dockMusicLyrics,
            showMusicVisual = c.appearance.dockMusicVisual,
            shortcutIds = c.dockShortcutApps,
            floating = c.appearance.dockLayout == 'floating',
            dockBackground = c.appearance.dockBackground;
        Widget gap() => SizedBox(width: Design.px(_DockMetrics.groupSpacing));
        final navFg = s.text.withValues(alpha: .8);
        final buttonRadius = BorderRadius.circular(s.controlRadius);
        Widget navBtn(String key, Widget icon, String label, VoidCallback? tap,
                {bool active = false, VoidCallback? longPress}) =>
            IconAction(
                key: ValueKey(key),
                icon: Icons.circle,
                label: l10n(label),
                size: Design.px(_DockMetrics.action),
                iconSize: Design.px(_DockMetrics.navIcon * dockScale),
                framed: false,
                borderRadius: buttonRadius,
                active: active,
                onTap: tap,
                onLongPress: longPress,
                child: Center(child: icon));
        Widget action(String key, IconData icon, String label, VoidCallback? tap,
                {bool active = false,
                bool framed = false,
                bool solid = false,
                bool soft = false,
                double width = _DockMetrics.action,
                double iconScale = _DockMetrics.icon}) =>
            IconAction(
                key: ValueKey(key),
                icon: icon,
                label: l10n(label),
                size: Design.px(width),
                iconSize: Design.px(iconScale * dockScale),
                borderRadius: buttonRadius,
                onTap: tap,
                active: active,
                framed: framed,
                solid: solid,
                soft: soft);
        Widget climateGroup(Widget child) => s.technicalFrame || s.liquidGlass
            ? SizedBox(
                height: capsuleH,
                child: GlassSurface(
                    key: const ValueKey('dock-climate-frame'),
                    radius: s.controlRadius,
                    shadow: false,
                    tone: SurfaceTone.soft,
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(_DockMetrics.groupPadding)),
                    child: child))
            : SizedBox(
                height: capsuleH,
                child: DecoratedBox(
                    key: const ValueKey('dock-climate-capsule'),
                    decoration: BoxDecoration(
                        color: s.material.capsule,
                        borderRadius: BorderRadius.circular(s.controlRadius),
                        border: !s.zeroEdge || s.zeroEdgeHairline
                            ? Border.all(color: s.material.capsuleEdge)
                            : null),
                    child: Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: Design.px(_DockMetrics.groupPadding)),
                        child: child)));
        Widget capsuleItem(
                String key, String label, VoidCallback? onTap, Widget child) =>
            Tooltip(
                message: l10n(label),
                child: LiquidPress(
                    enabled: onTap != null,
                    borderRadius: buttonRadius,
                    child: Semantics(
                        button: true,
                        label: l10n(label),
                        enabled: onTap != null,
                        child: SizedBox(
                            key: ValueKey(key),
                            height: capsuleH,
                            child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                    borderRadius: buttonRadius,
                                    onTap: onTap,
                                    hoverColor:
                                        s.accent.withValues(alpha: .08),
                                    focusColor:
                                        s.accent.withValues(alpha: .16),
                                    highlightColor:
                                        s.accent.withValues(alpha: .24),
                                    splashColor:
                                        s.accent.withValues(alpha: .16),
                                    overlayColor:
                                        WidgetStateProperty.resolveWith(
                                            (states) => s.accent.withValues(
                                                alpha: states.contains(
                                                        WidgetState.pressed)
                                                    ? .24
                                                    : .08)),
                                    child: Center(child: child)))))));

        // The reserved strip stays the same height in both modes.
        return SizedBox(
            key: const ValueKey('bottom-dock'),
            height: dockBarH,
            child: Padding(
                padding: floating
                    ? EdgeInsets.symmetric(
                        horizontal: Design.px(16), vertical: Design.px(5))
                    : EdgeInsets.zero,
                child: GlassSurface(
                    key: const ValueKey('dock-surface'),
                    dock: true,
                    dockFramed: floating,
                    dockBackground: dockBackground,
                    radius: floating ? s.radius : 0,
                    shadow: floating,
                    tone: SurfaceTone.strong,
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(14), vertical: Design.px(7)),
                    child: LayoutBuilder(builder: (context, dockConstraints) {
                      final navWidth = 5 * Design.px(_DockMetrics.action) +
                          4 * Design.px(_DockMetrics.navSpacing);
                      final uniWidth = Design.px(_DockMetrics.action);
                      final outerGap = Design.px(_DockMetrics.groupSpacing);
                      final split = _shareDockBands(
                        total: dockConstraints.maxWidth -
                            navWidth -
                            uniWidth -
                            outerGap * 2,
                        shortcutCount: shortcutIds.length,
                        musicVisual: showMusicVisual,
                      );
                      final shortcutGap = Design.px(_DockMetrics.groupSpacing);
                      final foldShortcuts = split.foldShortcuts;

                      // Climate band: only rebuilds when climate-specific keys change.
                      final Widget climateBand = NativeSliceBuilder(
                          valueListenable: c.native,
                          select: (n) {
                            final veh = n['vehicle'];
                            final vehMap = veh is Map ? veh : null;
                            final fields = vehMap?['fields'];
                            final fMap = fields is Map ? fields : null;
                            return [
                              n['demo'],
                              n['climate'],
                              n['connected'],
                              n['climateCapabilities'],
                              vehMap?['climate'],
                              vehMap?['writable'],
                              fMap?['ac'],
                              fMap?['left'],
                              fMap?['right'],
                              fMap?['blowing'],
                              fMap?['fan'],
                              fMap?['auto'],
                              fMap?['recirc'],
                              fMap?['power'],
                            ];
                          },
                          builder: (context, native) {
                            final demo = native['demo'] == true;
                            final climate = mapOf(native['climate']);
                            bool? climateFlag(String id) {
                              if (demo) {
                                return climate[id] is bool
                                    ? climate[id] as bool
                                    : null;
                              }
                              final field =
                                  VehicleField.fromNative(native, id);
                              return field.valid && field.value is bool
                                  ? field.value as bool
                                  : null;
                            }

                            final ac = climateFlag('ac'),
                                recirc = climateFlag('recirc'),
                                powerFlag = climateFlag('power');
                            final powerOff = powerFlag == false ||
                                (powerFlag == null &&
                                    climate['power'] == false);
                            final acWritable = climateWritable(native, 'ac');
                            final blowingWritable =
                                climateWritable(native, 'blowing');
                            final recircWritable =
                                climateWritable(native, 'recirc');
                            final powerWritable =
                                climateWritable(native, 'power');

                            Widget temperatureText(String id) {
                              final field = demo
                                  ? null
                                  : VehicleField.fromNative(native, id);
                              final valid = demo || (field?.valid ?? false);
                              final label = demo
                                  ? '${(climate[id] as num? ?? 22.5).toStringAsFixed(1)}°'
                                  : (field!.valid
                                      ? field.display()
                                      : climate[id] is num
                                          ? (climate[id] as num)
                                              .toStringAsFixed(1)
                                          : '—');
                              return ConstrainedBox(
                                  constraints:
                                      BoxConstraints(maxWidth: Design.px(84)),
                                  child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(l10n(label),
                                          maxLines: 1,
                                          softWrap: false,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontSize: Design.px(
                                                  _DockMetrics.climateText *
                                                      dockScale),
                                              fontWeight: FontWeight.w400,
                                              height: 1.05,
                                              color: powerOff
                                                  ? s.muted
                                                  : valid
                                                      ? s.text
                                                          .withValues(alpha: .8)
                                                      : s.disabled))));
                            }

                            final blowingField = demo
                                ? null
                                : VehicleField.fromNative(native, 'blowing');
                            final mode = demo
                                ? climate['blowing'] as String?
                                : (blowingField!.valid
                                    ? blowingField.value
                                    : climate['blowing']) as String?;
                            const modes = [
                              'auto',
                              'face',
                              'floor-face',
                              'floor',
                              'floor-defrost',
                              'defrost',
                              'face-defrost',
                              'all'
                            ];
                            final modeIndex = modes.indexOf(mode ?? '');

                            return climateGroup(SizedBox(
                                width: math.max(
                                    0,
                                    split.climate -
                                        2 *
                                            Design.px(
                                                _DockMetrics.groupPadding)),
                                child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      capsuleItem(
                                          'dock-ac-indicator',
                                          ac == null
                                              ? '空调制冷状态未知'
                                              : (ac ? '空调制冷开启' : '空调制冷关闭'),
                                          acWritable
                                              ? () => c.command('climate-mode',
                                                  value: 'ac')
                                              : null,
                                          ConstrainedBox(
                                              constraints: BoxConstraints(
                                                  maxWidth: Design.px(84)),
                                              child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text('A/C',
                                                      maxLines: 1,
                                                      softWrap: false,
                                                      style: TextStyle(
                                                          fontSize: Design.px(
                                                              _DockMetrics
                                                                      .climateText *
                                                                  dockScale),
                                                          fontWeight:
                                                              FontWeight.w400,
                                                          height: 1.05,
                                                          color: !acWritable
                                                              ? s.disabled
                                                              : (!powerOff &&
                                                                      ac ==
                                                                          true)
                                                                  ? s.accent
                                                                  : s.muted))))),
                                      capsuleItem(
                                          'dock-temperature-left',
                                          '主驾温度',
                                          () => showClimatePanel(context, c),
                                          temperatureText('left')),
                                      capsuleItem(
                                          'dock-airflow',
                                          '${airflowLabel(mode)}，点击切换',
                                          blowingWritable && modeIndex >= 0
                                              ? () => c.command(
                                                  'climate-blowing',
                                                  value: modes[(modeIndex + 1) %
                                                      modes.length])
                                              : null,
                                          AirflowIcon(
                                              mode: mode,
                                              size: Design.px(38 * dockScale),
                                              color: mode == null
                                                  ? s.disabled
                                                  : powerOff
                                                      ? s.muted
                                                      : s.accent)),
                                      DockFanCluster(
                                          controller: c,
                                          native: native,
                                          scale: dockScale),
                                      capsuleItem(
                                          'dock-circulation-indicator',
                                          recirc == null
                                              ? '空气循环状态未知'
                                              : (recirc ? '内循环' : '外循环'),
                                          recircWritable
                                              ? () => c.command('climate-mode',
                                                  value: 'recirc')
                                              : null,
                                          CirculationIcon(
                                              recirculating: recirc,
                                              color: !recircWritable
                                                  ? s.disabled
                                                  : (powerOff || recirc == null)
                                                      ? s.muted
                                                      : s.accent,
                                              size: Design.px(23 * dockScale))),
                                      capsuleItem(
                                          'dock-temperature-right',
                                          '副驾温度',
                                          () => showClimatePanel(context, c),
                                          temperatureText('right')),
                                      capsuleItem(
                                          'climate-power',
                                          '空调开关',
                                          powerWritable
                                              ? () => c.command('climate-power')
                                              : null,
                                          DesignIcon(Icons.power_settings_new,
                                              size: Design.px(
                                                  _DockMetrics.icon *
                                                      dockScale),
                                              color: !powerWritable
                                                  ? s.disabled
                                                  : (!powerOff &&
                                                          (powerFlag == true ||
                                                              climate['power'] ==
                                                                  true))
                                                      ? s.accent
                                                      : s.muted))
                                    ]
                                        .map((item) => Expanded(child: item))
                                        .toList())));
                          });

                      // Music band: only rebuilds when media/demo changes.
                      final Widget musicBar = NativeSliceBuilder(
                          valueListenable: c.native,
                          select: (n) => [
                                n['demo'],
                                n['mediaDemo'],
                                n['media'],
                              ],
                          builder: (context, native) {
                            final mediaDemo = mediaIsDemo(native);
                            final media = mapOf(native['media']);
                            final title = '${media['title'] ?? ''}'.trim();
                            final artist = '${media['artist'] ?? ''}'.trim();
                            final canPlay =
                                mediaDemo || media['available'] == true;
                            final canToggle =
                                mediaDemo || media['canToggle'] == true;
                            final playing = media['playing'] == true;
                            final songArtistLabel = title.isEmpty
                                ? l10n('等待媒体会话')
                                : (artist.isEmpty ? title : '$title - $artist');
                            final Widget trackMetadata = Column(
                                key: const ValueKey('dock-track-title'),
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: showMusicLyrics
                                    ? [
                                        Flexible(
                                            child: DockInlineLyric(
                                                media: media,
                                                scale: dockScale,
                                                fallbackText: title.isEmpty
                                                    ? l10n('暂无播放')
                                                    : title)),
                                        SizedBox(height: Design.px(2)),
                                        MarqueeText(
                                            key: const ValueKey(
                                                'dock-track-marquee'),
                                            data: songArtistLabel,
                                            style: TextStyle(
                                                fontSize:
                                                    Design.px(11.5 * dockScale),
                                                height: 1.12,
                                                color: s.muted
                                                    .withValues(alpha: .85))),
                                      ]
                                    : [
                                        MarqueeText(
                                            key: const ValueKey(
                                                'dock-track-marquee'),
                                            data: title.isEmpty
                                                ? l10n('暂无播放')
                                                : title,
                                            style: TextStyle(
                                                fontSize: Design.px(
                                                    _DockMetrics.musicTitle *
                                                        dockScale),
                                                fontWeight: FontWeight.w500)),
                                        SizedBox(height: Design.px(4)),
                                        MarqueeText(
                                            key: const ValueKey(
                                                'dock-artist-marquee'),
                                            data: artist.isEmpty
                                                ? l10n('等待媒体会话')
                                                : artist,
                                            style: TextStyle(
                                                fontSize:
                                                    Design.px(14 * dockScale),
                                                color: s.muted)),
                                      ]);
                            const musicBtn = 64.0;
                            const musicIcon = 36.0;
                            final coverW = capsuleH;
                            const coverInset = 2.0;
                            final controlGap =
                                Design.px(_DockMetrics.spacing);
                            final controlsW =
                                Design.px(musicBtn) * 3 + controlGap * 2;
                            final leadGap = Design.px(12);
                            final endGap = Design.px(10);
                            final visualGap = Design.px(8);

                            Widget openTarget({required double? textWidth}) {
                              final info = KeyedSubtree(
                                  key: const ValueKey('dock-music-info'),
                                  child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: trackMetadata));
                              final text = textWidth == null
                                  ? Expanded(child: info)
                                  : SizedBox(width: textWidth, child: info);
                              return LiquidPress(
                                  borderRadius: buttonRadius,
                                  child: Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                          key: const ValueKey('music-info'),
                                          borderRadius: buttonRadius,
                                          hoverColor: s.accent
                                              .withValues(alpha: .08),
                                          focusColor: s.accent
                                              .withValues(alpha: .16),
                                          highlightColor: s.accent
                                              .withValues(alpha: .24),
                                          splashColor: s.accent
                                              .withValues(alpha: .16),
                                          overlayColor: WidgetStateProperty
                                              .resolveWith((states) => s.accent
                                                  .withValues(
                                                      alpha: states.contains(
                                                              WidgetState
                                                                  .pressed)
                                                          ? .24
                                                          : .08)),
                                          onTap: () => showMusicPlayer(
                                              context, c,
                                              toggle: true),
                                          child: Row(
                                              mainAxisSize: textWidth == null
                                                  ? MainAxisSize.max
                                                  : MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Padding(
                                                    padding: EdgeInsets.fromLTRB(
                                                        coverInset,
                                                        coverInset,
                                                        0,
                                                        coverInset),
                                                    child: ClipRRect(
                                                        key: const ValueKey(
                                                            'dock-music-artwork'),
                                                        borderRadius:
                                                            BorderRadius.only(
                                                          topLeft: Radius.circular(
                                                              math.max(
                                                                  0,
                                                                  s.controlRadius -
                                                                      coverInset)),
                                                          bottomLeft: Radius.circular(
                                                              math.max(
                                                                  0,
                                                                  s.controlRadius -
                                                                      coverInset)),
                                                        ),
                                                        child: SizedBox(
                                                            width: coverW -
                                                                coverInset,
                                                            child: MediaArtwork(
                                                                media: media,
                                                                demo: mediaDemo,
                                                                cacheWidth:
                                                                    144)))),
                                                SizedBox(width: leadGap),
                                                text,
                                              ]))));
                            }

                            final Widget playbackControls = SizedBox(
                                width: controlsW,
                                child: Center(
                                    child: Row(
                                        key: const ValueKey(
                                            'dock-music-controls'),
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                      action(
                                          'previous',
                                          Icons.skip_previous_outlined,
                                          '上一首',
                                          canPlay &&
                                                  (mediaDemo ||
                                                      media['canPrevious'] ==
                                                          true)
                                              ? () => c.command('previous')
                                              : null,
                                          width: musicBtn,
                                          iconScale: musicIcon),
                                      SizedBox(width: controlGap),
                                      IconAction(
                                          key: const ValueKey('play-pause'),
                                          icon: playing
                                              ? Icons.pause
                                              : Icons.play_arrow,
                                          label: l10n(playing ? '暂停' : '播放'),
                                          size: Design.px(musicBtn),
                                          iconSize:
                                              Design.px(musicIcon * dockScale),
                                          framed: false,
                                          borderRadius: buttonRadius,
                                          foregroundColor: s.accent,
                                          onTap: media['available'] == true
                                              ? (canToggle
                                                  ? () =>
                                                      c.command('toggle-play')
                                                  : null)
                                              : () =>
                                                  c.command('toggle-play')),
                                      SizedBox(width: controlGap),
                                      action(
                                          'next',
                                          Icons.skip_next_outlined,
                                          '下一首',
                                          canPlay &&
                                                  (mediaDemo ||
                                                      media['canNext'] == true)
                                              ? () => c.command('next')
                                              : null,
                                          width: musicBtn,
                                          iconScale: musicIcon),
                                    ])));

                            return Center(
                                child: SizedBox(
                                    height: capsuleH,
                                    width: double.infinity,
                                    child: GlassSurface(
                                        key: const ValueKey('dock-music-frame'),
                                        radius: s.controlRadius,
                                        shadow: false,
                                        flat: true,
                                        tone: SurfaceTone.soft,
                                        padding: EdgeInsets.zero,
                                        child: SizedBox.expand(
                                            child: DockMusicProgressBackground(
                                                enabled: c.appearance
                                                    .dockMusicProgressBackground,
                                                fluid:
                                                    c.appearance.dockMusicFluid,
                                                progressStyle: c.appearance
                                                    .effectiveDockMusicProgressStyle,
                                                explicitStyle: !c.appearance
                                                    .dockMusicProgressStyleIsAuto,
                                                media: media,
                                                child: LayoutBuilder(
                                                    builder: (context, bar) {
                                                  final inner = math.max(
                                                      0.0,
                                                      bar.maxWidth -
                                                          coverW -
                                                          leadGap -
                                                          endGap);
                                                  final textW = showMusicVisual
                                                      ? math.max(
                                                          0.0,
                                                          (inner -
                                                                  controlsW -
                                                                  visualGap) /
                                                              2)
                                                      : null;
                                                  return Row(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .stretch,
                                                      children: [
                                                        textW == null
                                                            ? Expanded(
                                                                child: openTarget(
                                                                    textWidth:
                                                                        null))
                                                            : openTarget(
                                                                textWidth:
                                                                    textW),
                                                        playbackControls,
                                                        if (showMusicVisual) ...[
                                                          SizedBox(
                                                              width: visualGap),
                                                          SizedBox(
                                                              width: textW,
                                                              child:
                                                                  DockMusicVisual(
                                                                      media:
                                                                          media,
                                                                      demo:
                                                                          mediaDemo,
                                                                      height:
                                                                          42)),
                                                        ],
                                                        SizedBox(width: endGap),
                                                      ]);
                                                }))))));
                          });

                      final Widget rightArea;
                      if (shortcutIds.isEmpty) {
                        rightArea = musicBar;
                      } else {
                        final guideAnchors =
                            MinusOneGuideScope.maybeOf(context);
                        final Widget shortcutsWidget = KeyedSubtree(
                          key: guideAnchors?.dockShortcutsKey,
                          child: foldShortcuts
                              ? _DockShortcutsFoldButton(
                                  count: shortcutIds.length,
                                  onTap: () =>
                                      showDockShortcutsMenu(context, c),
                                  onLongPress: () =>
                                      showDockShortcutPicker(context, c))
                              : NativeSliceBuilder(
                                  valueListenable: c.native,
                                  select: (n) =>
                                      _resolveShortcuts(n, shortcutIds),
                                  builder: (context, native) =>
                                      _DockShortcutsInlineStrip(
                                    apps: _resolveShortcuts(
                                        native, shortcutIds),
                                    controller: c,
                                    onManage: () =>
                                        showDockShortcutPicker(context, c),
                                  ),
                                ),
                        );
                        rightArea = Row(children: [
                          Expanded(child: musicBar),
                          SizedBox(width: shortcutGap),
                          dockBackground
                              ? shortcutsWidget
                              : WallpaperInk(
                                  appearance: c.appearance,
                                  child: shortcutsWidget),
                        ]);
                      }

                      Widget wrapBare(Widget child) => dockBackground
                          ? child
                          : WallpaperInk(
                              appearance: c.appearance, child: child);

                      return Row(
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          wrapBare(Builder(builder: (context) {
                            final barStyle = SurfaceStyle.of(context);
                            final barFg = barStyle.text.withValues(alpha: .84);
                            return Row(mainAxisSize: MainAxisSize.min, children: [
                              navBtn(
                                  'system-back',
                                  NavChevronIcon(
                                      size: Design.px(
                                          _DockMetrics.navIcon * dockScale),
                                      color: barFg),
                                  '返回',
                                  () => c.command('system-back')),
                              SizedBox(
                                  width: Design.px(_DockMetrics.navSpacing)),
                              ListenableBuilder(
                                listenable: c.pageChanged,
                                builder: (context, _) => NativeSliceBuilder(
                                  valueListenable: c.native,
                                  select: (n) {
                                    final gd = n['globalDock'];
                                    return [
                                      n['desktopSelected'],
                                      gd is Map ? gd['expanded'] : null,
                                    ];
                                  },
                                  builder: (context, native) {
                                    final gd = native['globalDock'];
                                    final expanded =
                                        gd is Map && gd['expanded'] == true;
                                    final homeActive = c.isGlobalDock
                                        ? native['desktopSelected'] == true &&
                                            !expanded
                                        : !c.settings &&
                                            c.page == c.defaultPageIndex &&
                                            (ModalRoute.of(context)?.isCurrent ??
                                                true);
                                    return navBtn(
                                        'home',
                                        NavHomeIcon(
                                            size: Design.px(
                                                _DockMetrics.navIcon *
                                                    dockScale),
                                            color: homeActive
                                                ? barStyle.tintedText
                                                : barFg),
                                        '首页，长按进入桌面设置',
                                        c.homeFirst,
                                        active: homeActive,
                                        longPress: c.openSettings);
                                  },
                                ),
                              ),
                              SizedBox(
                                  width: Design.px(_DockMetrics.navSpacing)),
                              navBtn(
                                  'all-apps',
                                  NavAppsDotsIcon(
                                      size: Design.px(
                                          _DockMetrics.navIcon * dockScale),
                                      color: barFg),
                                  '全部应用',
                                  () => showAppsPanel(context, c)),
                              SizedBox(
                                  width: Design.px(_DockMetrics.navSpacing)),
                              navBtn(
                                  'recents',
                                  NavRecentsIcon(
                                      size: Design.px(
                                          _DockMetrics.navIcon * dockScale),
                                      color: barFg),
                                  '最近任务',
                                  () => c.command('show-recents')),
                              SizedBox(
                                  width: Design.px(_DockMetrics.navSpacing)),
                              navBtn(
                                  'camera',
                                  NavCamera360Icon(
                                      size: Design.px(
                                          _DockMetrics.navIcon * dockScale),
                                      color: barFg),
                                  '360 影像',
                                  () => c.command('open-official',
                                      value: 'camera'))
                            ]);
                          })),
                          gap(),
                          climateBand,
                          gap(),
                          Expanded(child: rightArea),
                          gap(),
                          KeyedSubtree(
                              key: MinusOneGuideScope.maybeOf(context)
                                  ?.uniMenuKey,
                              child: wrapBare(IconAction(
                                  key: const ValueKey('uni-menu'),
                                  icon: Icons.apps,
                                  label: 'UNI菜单，包含传文件和UNI桌面设置',
                                  size: Design.px(_DockMetrics.action),
                                  iconSize: Design.px(
                                      _DockMetrics.icon * dockScale),
                                  framed: false,
                                  borderRadius: buttonRadius,
                                  onTap: () => showUniDockMenu(context, c),
                                  child: UniAppIcon(
                                      size: Design.px(
                                          _DockMetrics.icon * dockScale)))))
                        ],
                      );
                    }))));
      });
}

class _DockShortcutsInlineStrip extends StatelessWidget {
  final List<Map<String, dynamic>> apps;
  final LauncherController controller;
  final VoidCallback onManage;
  const _DockShortcutsInlineStrip({
    required this.apps,
    required this.controller,
    required this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final btnSize = Design.px(_DockMetrics.shortcutButton);
    return Row(
      key: const ValueKey('dock-shortcuts-inline'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, app) in apps.indexed) ...[
          if (index > 0) SizedBox(width: Design.px(_DockMetrics.shortcutGap)),
          Builder(builder: (context) {
            final id = app['id'] as String;
            final name = controller.appName(app);
            final bytes = app['iconBytes'];
            final shortcutRadius = BorderRadius.circular(s.controlRadius);
            return Tooltip(
              message: l10n('$name（长按管理）'),
              child: LiquidPress(
                borderRadius: shortcutRadius,
                child: Semantics(
                  button: true,
                  label: l10n(name),
                  child: SizedBox(
                    width: btnSize,
                    height: btnSize,
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: shortcutRadius,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('dock-shortcut-$id'),
                        borderRadius: shortcutRadius,
                        hoverColor: s.accent.withValues(alpha: .08),
                        focusColor: s.accent.withValues(alpha: .16),
                        highlightColor: s.accent.withValues(alpha: .24),
                        splashColor: s.accent.withValues(alpha: .16),
                        overlayColor: WidgetStateProperty.resolveWith(
                            (states) => s.accent.withValues(
                                alpha: states.contains(WidgetState.pressed)
                                    ? .24
                                    : .08)),
                        onTap: () => controller.command('launch-app', value: id),
                        onLongPress: onManage,
                        child: Center(
                          child: ClipRRect(
                            borderRadius:
                                BorderRadius.circular(Design.px(10)),
                            child: SizedBox.square(
                              dimension: Design.px(36),
                              child: bytes is Uint8List
                                  ? Image.memory(
                                      bytes,
                                      cacheWidth: 72,
                                      gaplessPlayback: true,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => Icon(
                                        Icons.apps_rounded,
                                        size: Design.px(24),
                                        color: s.text.withValues(alpha: .8),
                                      ),
                                    )
                                  : DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: s.text.withValues(alpha: .1),
                                      ),
                                      child: Icon(
                                        Icons.apps_rounded,
                                        size: Design.px(22),
                                        color: s.text.withValues(alpha: .82),
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}

class _DockShortcutsFoldButton extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _DockShortcutsFoldButton({
    required this.count,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final size = Design.px(_DockMetrics.shortcutButton);
    final foldRadius = BorderRadius.circular(s.controlRadius);
    return Tooltip(
      message: l10n('快捷应用（$count）'),
      child: LiquidPress(
        borderRadius: foldRadius,
        child: Semantics(
          button: true,
          label: l10n('快捷应用菜单'),
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Material(
                    color: s.text.withValues(alpha: s.dark ? .08 : .06),
                    shape: RoundedRectangleBorder(
                      borderRadius: foldRadius,
                      side: BorderSide(color: s.edge.withValues(alpha: .72)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('dock-shortcuts-fold'),
                      borderRadius: foldRadius,
                      hoverColor: s.accent.withValues(alpha: .08),
                      focusColor: s.accent.withValues(alpha: .16),
                      highlightColor: s.accent.withValues(alpha: .24),
                      splashColor: s.accent.withValues(alpha: .16),
                      overlayColor: WidgetStateProperty.resolveWith(
                          (states) => s.accent.withValues(
                              alpha: states.contains(WidgetState.pressed)
                                  ? .24
                                  : .08)),
                      onTap: onTap,
                      onLongPress: onLongPress,
                      child: Center(
                        child: Icon(
                          Icons.grid_view_rounded,
                          size: Design.px(24),
                          color: s.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: -Design.px(2),
                  top: -Design.px(2),
                  child: IgnorePointer(
                    child: Container(
                      constraints: BoxConstraints(
                        minWidth: Design.px(18),
                        minHeight: Design.px(18),
                      ),
                      padding: EdgeInsets.symmetric(horizontal: Design.px(4)),
                      decoration: BoxDecoration(
                        color: s.accent,
                        borderRadius: BorderRadius.circular(Design.px(99)),
                      ),
                      child: Center(
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: Design.px(11),
                            fontWeight: FontWeight.w700,
                            color: s.accentText,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showDockShortcutsMenu(
    BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('dock-shortcuts') || !context.mounted) return;
  final dock = DockWindowScope.of(context);
  final route = Navigator.of(context).push(_DockShortcutsPopupRoute(
      launcher: c,
      panelWindow: c.native.value['hostMode'] == 'global-panel'));
  if (dock?.onPresented != null) {
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) await dock!.onPresented!();
  }
  final selection = await route;
  if (!context.mounted || selection == null) return;
  if (selection == '__manage__') {
    await showDockShortcutPicker(context, c);
  } else {
    await c.command('launch-app', value: selection);
  }
}

class _DockShortcutsPopupRoute extends PopupRoute<String> {
  final LauncherController launcher;
  final bool panelWindow;
  _DockShortcutsPopupRoute(
      {required this.launcher, required this.panelWindow});
  @override
  Color? get barrierColor => panelWindow ? null : const Color(0x6B020304);
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => l10n('关闭快捷应用菜单');
  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 120);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final s = SurfaceStyle.of(context);
    final rawApps = launcher.native.value['apps'];
    final installed = <String, Map<String, dynamic>>{
      for (final item in (rawApps is List ? rawApps : const []))
        if (item is Map && item['id'] is String)
          item['id'] as String: Map<String, dynamic>.from(item),
    };
    final apps = <Map<String, dynamic>>[
      for (final id in launcher.dockShortcutApps)
        installed[id] ??
            <String, dynamic>{
              'id': id,
              'label': id.split('/').first.split('.').last,
            },
    ];
    return Stack(children: [
      Positioned(
        right: Design.dz(72),
        bottom: panelWindow ? Design.px(14) : Design.dz(91.67),
        child: SizedBox(
          width: Design.dz(283.33),
          child: GlassSurface(
            key: const ValueKey('dock-shortcuts-popup'),
            sheet: true,
            radius: s.radius,
            shadow: true,
            padding: const EdgeInsets.all(8.33),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, app) in apps.indexed) ...[
                  if (index > 0) const SizedBox(height: 5.2),
                  Builder(builder: (context) {
                    final id = app['id'] as String;
                    final bytes = app['iconBytes'];
                    return _UniPopupItem(
                      key: ValueKey('dock-shortcut-menu-$id'),
                      icon: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox.square(
                          dimension: 30,
                          child: bytes is Uint8List
                              ? Image.memory(
                                  bytes,
                                  cacheWidth: 72,
                                  gaplessPlayback: true,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Icon(
                                    Icons.apps_rounded,
                                    size: 24,
                                    color: s.accent.withValues(alpha: .9),
                                  ),
                                )
                              : Icon(
                                  Icons.apps_rounded,
                                  size: 24,
                                  color: s.accent.withValues(alpha: .9),
                                ),
                        ),
                      ),
                      title: l10n(launcher.appName(app)),
                      onTap: () => Navigator.pop(context, id),
                    );
                  }),
                ],
                if (apps.isNotEmpty) const SizedBox(height: 5.2),
                _UniPopupItem(
                  key: const ValueKey('dock-shortcuts-manage'),
                  icon: Icon(
                    Icons.add_circle_outline_rounded,
                    size: 26,
                    color: s.accent.withValues(alpha: .9),
                  ),
                  title: l10n('管理快捷应用'),
                  onTap: () => Navigator.pop(context, '__manage__'),
                ),
              ],
            ),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (SurfaceStyle.of(context).liquidGlass) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
              alignment: Alignment.bottomRight,
              scale: animation.drive(Tween(begin: .82, end: 1.0)
                  .chain(CurveTween(curve: Curves.easeOutBack))),
              child: child));
    }
    final t = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic);
    return AnimatedBuilder(
        animation: t,
        builder: (context, inner) => FadeTransition(
            opacity: t,
            child: Transform.translate(
                offset: Offset(0, Design.dz(6) * (1 - t.value)),
                child: inner)),
        child: RepaintBoundary(child: child));
  }
}

Future<void> showUniDockMenu(BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('uni-menu') || !context.mounted) return;
  final selection = await _showUniDockPopup(context, c);
  if (!context.mounted) return;
  if (selection == 'transfer') {
    await showFileTransferPopup(context, c);
  } else if (selection == 'cleaner') {
    // 直接落到设置里的「垃圾清理」一栏，不再弹独立窗口：
    // 那个窗口和设置页里的是同一份逻辑，两个入口两套壳，用起来像两个功能。
    await c.openSettings(tab: 'cleaner');
  } else if (selection == 'dock-shortcuts') {
    await showDockShortcutPicker(context, c);
  } else if (selection == 'settings') {
    dismissAppsPanel(Navigator.of(context));
    Navigator.of(context).popUntil((route) => route.isFirst);
    await c.openSettings();
  }
}

/// Anchored popup that expands above the UNI dock button.
Future<String?> _showUniDockPopup(
    BuildContext context, LauncherController c) async {
  final dock = DockWindowScope.of(context);
  final route = Navigator.of(context).push(_UniDockPopupRoute(
      panelWindow: c.native.value['hostMode'] == 'global-panel'));
  if (dock?.onPresented != null) {
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) await dock!.onPresented!();
  }
  return await route;
}

/// sim `.uni-m`：283.33 宽、25 圆角、8.33 内边距，四项行高 58.5。
///
/// **尺寸不跟 dock 档位缩放**。以前这里乘了 `_dockContentScale`，把「超大」
/// 档的 dock 图标比例带进菜单，结果同一份设计稿在 four 档里排出四种字号——
/// 稿子给的是绝对尺寸（17.6 / 10.1 / 58.5），与底栏大小无关。
class _UniDockPopupRoute extends PopupRoute<String> {
  final bool panelWindow;
  _UniDockPopupRoute({required this.panelWindow});
  @override
  Color? get barrierColor =>
      // sim 的遮罩是 rgba(2,3,4,.42)。独立面板窗口（global-panel）里再压一层
      // 黑会把后面那块桌面也一起压掉，所以只在桌面内弹时加。
      panelWindow ? null : const Color(0x6B020304);
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => l10n('关闭UNI菜单');
  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 120);
  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final s = SurfaceStyle.of(context);
    return Stack(children: [
      Positioned(
        right: Design.dz(11.67),
        bottom: panelWindow ? Design.px(14) : Design.dz(91.67),
        child: SizedBox(
            width: Design.dz(283.33),
            child: GlassSurface(
                key: const ValueKey('uni-popup-panel'),
                sheet: true,
                // 稿子给 25。用 `s.radius` 而不是写死：暗夜默认半径正是 25，
                // 同时保留「统一圆角」设置生效（设为 0 时菜单要跟着变直角）。
                radius: s.radius,
                shadow: true,
                padding: const EdgeInsets.all(8.33),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-transfer'),
                      icon: UniIcon('uni-transfer',
                          size: 28, color: s.tintedText),
                      title: l10n('传文件 / 通网盘'),
                      onTap: () => Navigator.pop(context, 'transfer')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-cleaner'),
                      icon: UniIcon('uni-trash',
                          size: 28, color: s.tintedText),
                      title: l10n('垃圾清理'),
                      onTap: () => Navigator.pop(context, 'cleaner')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-dock-shortcuts'),
                      icon: Icon(Icons.grid_view_rounded,
                          size: 26, color: s.tintedText),
                      title: l10n('底栏快捷应用'),
                      onTap: () => Navigator.pop(context, 'dock-shortcuts')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-settings'),
                      icon: UniIcon('uni-slider',
                          size: 28, color: s.tintedText),
                      title: l10n('UNI 桌面设置'),
                      onTap: () => Navigator.pop(context, 'settings')),
                ]))),
      ),
    ]);
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (SurfaceStyle.of(context).liquidGlass) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
              alignment: Alignment.bottomRight,
              scale: animation.drive(Tween(begin: .82, end: 1.0)
                  .chain(CurveTween(curve: Curves.easeOutBack))),
              child: child));
    }
    // sim 的 `uniIn`：opacity 0→1 同时 translateY 6px→0。
    final t = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic);
    return AnimatedBuilder(
        animation: t,
        builder: (context, inner) => FadeTransition(
            opacity: t,
            child: Transform.translate(
                offset: Offset(0, Design.dz(6) * (1 - t.value)),
                child: inner)),
        child: RepaintBoundary(child: child));
  }
}

/// UNI 菜单用的字族。
///
/// 必须显式指定，不能靠系统默认回退：同一段 `TextStyle(fontWeight: w500)`
/// 下，`车辆信息 / 传文件` 与 `垃圾清理 / UNI 桌面设置` 会被 Skia 分派到不同
/// 的中文字体（前者细骨架、后者明显更粗），四行看起来像两种字重——这不是
/// 字重写错，是回退链按字符选 face 的结果（2026-11-09 实测确认：把第 3 行
/// 文字换成「车辆信息」后笔画立刻与第 1 行完全一致）。
///
/// 钉死一族之后，Windows 用雅黑、车机落到 Noto CJK，四行始终同一款字。
const _uniMenuFont = 'Microsoft YaHei';
const _uniMenuFontFallback = ['Noto Sans CJK SC', 'Noto Sans SC', 'sans-serif'];

class _UniPopupItem extends StatelessWidget {
  final Widget icon;
  final String title;
  final VoidCallback onTap;
  const _UniPopupItem(
      {super.key,
      required this.icon,
      required this.title,
      required this.onTap});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final item = Material(
        color: Colors.transparent,
        child: InkWell(
            // 行比面板小一档：稿子 17 / 25 ≈ .68；上限 17，避免把圆角调到
            // 40 时行被磨成胶囊。
            borderRadius:
                BorderRadius.circular((s.radius * .68).clamp(0, Design.dz(17))),
            onTap: onTap,
            child: SizedBox(
                height: Design.dz(58.5),
                // 稿子 `.uni-mi{padding:0 10.4px 0 11.2px}`——左右不等，
                // 因为右侧要留出 chevron 的视觉边距。
                child: Padding(
                    padding: const EdgeInsets.only(left: 11.2, right: 10.4),
                    child: Row(children: [
                      SizedBox(
                          width: Design.dz(37),
                          height: Design.dz(37),
                          child: Center(child: icon)),
                      const SizedBox(width: 9.6),
                      Expanded(
                          // 设计稿每行是「标题 + 10.1 的说明」两行；实车菜单只有
                          // 四项、不需要说明，说明整行去掉，标题因此从 17.6 抬到
                          // 20。行高仍是稿子的 58.5（触控区不变），单行垂直居中。
                          child: Text(l10n(title),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.dz(20),
                                  fontWeight: FontWeight.w500,
                                  height: 1.06,
                                  fontFamily: _uniMenuFont,
                                  fontFamilyFallback: _uniMenuFontFallback,
                                  letterSpacing: Design.dz(.21),
                                  color: s.text.withValues(alpha: .9)))),
                      const SizedBox(width: 9),
                      DesignIcon(Icons.chevron_right,
                          size: Design.dz(15),
                          color: s.text.withValues(alpha: .3)),
                    ])))));
    return LiquidPress(child: item);
  }
}

Future<void> showVehiclePanel(
    BuildContext context, LauncherController c) async {
  if (await c.presentGlobalPanel('vehicle') || !context.mounted) return;
  await showLauncherSheet<void>(context,
      title: l10n('车辆信息'),
      closeLabel: l10n('关闭车辆信息'),
      width: Design.dz(1466),
      // 稿子是 760：那在 900 高的画布上居中后底边正好贴着常驻底栏，
      // 实机看着像被压住。收到 700，居中的上下留白各 100，离底栏还有 30 空隙。
      height: Design.dz(700),
      showHeader: false,
      padding: EdgeInsets.zero,
      builder: (context) => NativeSliceBuilder(
          valueListenable: c.native,
          select: (n) => [n['demo'], n['vehicle'], n['climate']],
          builder: (context, n) => VehicleReadout(controller: c, native: n)));
}
