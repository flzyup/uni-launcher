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
import 'dock_background_contrast.dart';
import 'native_slice_builder.dart';
import 'media_artwork.dart';
import 'marquee_text.dart';
import 'minus_one_guide.dart';
import '../model/vehicle_data.dart';
import '../model/simulation_mode.dart';
import 'vehicle_readout.dart';
import 'climate_panel.dart';
import 'circulation_icon.dart';
import 'climate_airflow.dart';
export 'climate_panel.dart' show showClimatePanel;

double _dockContentScale(String size) => switch (size) {
      'medium' => 1.14,
      'large' => 1.3,
      'extraLarge' => 1.45,
      _ => 1.0,
    };

/// 底栏统一的触控尺寸、图标基准和相邻控件间距，均以 1920 设计尺寸表示。
abstract final class _DockMetrics {
  static const double action = 56;
  static const double mediaAction = 44;
  static const double icon = 31;
  static const double mediaIcon = 26;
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final a = controller.appearance;
        final sample = DockBackgroundContrast.maybeOf(context);
        if (!a.dockTransparent || controller.isGlobalDock || sample == null) {
          return _DockContents(controller: controller);
        }
        return ValueListenableBuilder<bool?>(
            valueListenable: sample,
            builder: (context, darkSample, _) {
              final original = SurfaceStyle.of(context);
              final dark = darkSample ?? a.backgroundIsDark(original.dark);
              final style = SurfaceStyle.from(a.copyWith(mode: dark ? 'dark' : 'light'),
                  dark, lowPower: original.lowPower);
              final shadow = Shadow(
                  color: dark ? Colors.black : Colors.white,
                  blurRadius: 3);
              final theme = Theme.of(context);
              return Theme(
                  data: theme.copyWith(
                      extensions: [style],
                      iconTheme: theme.iconTheme.copyWith(shadows: [shadow])),
                  child: DefaultTextStyle.merge(
                      style: TextStyle(shadows: [shadow]),
                      child: _DockContents(controller: controller)));
            });
      });
}

class _DockContents extends StatelessWidget {
  final LauncherController controller;
  const _DockContents({required this.controller});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([controller, controller.pageChanged]),
      builder: (context, _) => NativeSliceBuilder(
          valueListenable: controller.native,
          select: (n) => [
                n['demo'],
                n['mediaDemo'],
                n['climate'],
                mapOf(n['vehicle'])['climate'],
                mapOf(n['vehicle'])['fields'],
                mapOf(n['vehicle'])['writable'],
                n['media'],
                n['apps'],
                n['desktopSelected'],
                mapOf(n['globalDock'])['expanded'],
              ],
          builder: (context, native) {
            final c = controller,
                s = SurfaceStyle.of(context),
                demo = native['demo'] == true,
                mediaDemo = mediaIsDemo(native),
                climate = mapOf(native['climate']),
                media = mapOf(native['media']),
                title = '${media['title'] ?? ''}'.trim(),
                artist = '${media['artist'] ?? ''}'.trim(),
                canPlay = mediaDemo || media['available'] == true,
                canToggle = mediaDemo || media['canToggle'] == true,
                playing = media['playing'] == true,
                dockScale = _dockContentScale(c.appearance.dockSize),
                showMusicLyrics = c.appearance.dockMusicLyrics,
                showMusicVisual = c.appearance.dockMusicVisual;
            final installedApps = <String, Map<String, dynamic>>{
              for (final raw
                  in (native['apps'] is List ? native['apps'] as List : const []))
                if (raw is Map && raw['id'] is String)
                  raw['id'] as String: Map<String, dynamic>.from(raw),
            };
            final dockShortcuts = <Map<String, dynamic>>[
              for (final id in c.dockShortcutApps)
                installedApps[id] ??
                    <String, dynamic>{
                      'id': id,
                      'label': id.split('/').first.split('.').last,
                    },
            ];
            Widget gap() =>
                SizedBox(width: Design.px(_DockMetrics.groupSpacing));
            // 导航键不带外框（用户口径：悬停/常态都不要框），选中态仅靠
            // IconAction 的 active 高亮（accent 图标色 + 悬停浅底）。
            final transparentDock = c.appearance.dockTransparent && !c.isGlobalDock;
            final navFg = s.text.withValues(alpha: transparentDock ? 1 : .8);
            Widget navBtn(
                    String key, Widget icon, String label, VoidCallback? tap,
                    {bool active = false, VoidCallback? longPress}) =>
                IconAction(
                    key: ValueKey(key),
                    icon: Icons.circle,
                    label: label,
                    size: Design.px(_DockMetrics.action),
                    iconSize: Design.px(_DockMetrics.navIcon * dockScale),
                    framed: false,
                    active: active,
                    onTap: tap,
                    onLongPress: longPress,
                    child: Center(child: icon));
            Widget action(
                    String key, IconData icon, String label, VoidCallback? tap,
                    {bool active = false,
                    bool framed = false,
                    bool solid = false,
                    bool soft = false,
                    double width = _DockMetrics.action,
                    double iconScale = _DockMetrics.icon}) =>
                IconAction(
                    key: ValueKey(key),
                    icon: icon,
                    label: label,
                    size: Design.px(width),
                    iconSize: Design.px(iconScale * dockScale),
                    onTap: tap,
                    active: active,
                    framed: framed,
                    solid: solid,
                    soft: soft);
            // 空调胶囊：三套皮肤同结构，只有面与描边按材质表取色。
            // blueGlass 原来的技术框保留（那是它自己的装饰，不改）。
            // 七个空调操作位等宽；操作区宽度独立于导航和音乐按钮。
            Widget climateGroup(Widget child) => transparentDock
                ? SizedBox(
                    height: Design.px(72),
                    child: Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: Design.px(_DockMetrics.groupPadding)),
                        child: child))
                : (s.technicalFrame || s.liquidGlass)
                ? SizedBox(
                    height: Design.px(72),
                    child: GlassSurface(
                        key: const ValueKey('dock-climate-frame'),
                        radius: s.controlRadius,
                        shadow: false,
                        tone: SurfaceTone.soft,
                        padding: EdgeInsets.symmetric(
                            horizontal: Design.px(_DockMetrics.groupPadding)),
                        child: child))
                : SizedBox(
                    height: Design.px(72),
                    child: DecoratedBox(
                        key: const ValueKey('dock-climate-capsule'),
                        decoration: BoxDecoration(
                            color: s.material.capsule,
                            borderRadius:
                                BorderRadius.circular(s.controlRadius),
                            border: Border.all(color: s.material.capsuleEdge)),
                        child: Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal:
                                    Design.px(_DockMetrics.groupPadding)),
                            child: child)));
            bool? climateFlag(String id) {
              if (demo) return climate[id] is bool ? climate[id] as bool : null;
              final field = VehicleField.fromNative(native, id);
              return field.valid && field.value is bool
                  ? field.value as bool
                  : null;
            }

            // 温度块：设计稿是「主驾 / 22.5°」两行，实车上去掉了「主驾 / 副驾」
            // 两个中文字——两边都只剩温度，靠左右位置区分。宽度由字号撑开
            // （不再塞进 72 方格），所以 `22.5°` 的度数不会再被格子裁掉。
            // 外套一层 scaleDown 上限：字体异常宽（或换成更宽的字形）时缩字，
            // 绝不把胶囊撑破——胶囊是定宽的。
            // 触摸提示里仍带「主驾温度 / 副驾温度」，无障碍读屏不受影响。
            final ac = climateFlag('ac'),
                recirc = climateFlag('recirc'),
                powerFlag = climateFlag('power');
            final powerOff = powerFlag == false ||
                (powerFlag == null && climate['power'] == false);
            Widget temperatureText(String id) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: Design.px(84)),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                        demo
                            ? '${(climate[id] as num? ?? 22.5).toStringAsFixed(1)}°'
                            : (VehicleField.fromNative(native, id).valid
                                ? VehicleField.fromNative(native, id).display()
                                : climate[id] is num
                                    ? (climate[id] as num).toStringAsFixed(1)
                                    : '—'),
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize:
                                Design.px(_DockMetrics.climateText * dockScale),
                            fontWeight: FontWeight.w400,
                            height: 1.05,
                            color: powerOff
                                ? s.muted
                                : demo ||
                                        VehicleField.fromNative(native, id)
                                            .valid
                                    ? s.text.withValues(alpha: .8)
                                    : s.disabled))));
            // 胶囊里的一格：**宽度由内容撑开**，高度撑满胶囊。
            // 七个操作位等宽，所有内容在各自格子中居中；
            // 命中区取整格高度（72 = 画布 60），宽度跟内容走。
            Widget capsuleItem(String key, String label, VoidCallback? onTap, Widget child) => Tooltip(
                message: label,
                child: LiquidPress(
                    enabled: onTap != null,
                    child: Semantics(
                        button: true,
                        label: label,
                        enabled: onTap != null,
                        child: SizedBox(
                            key: ValueKey(key),
                            height: Design.px(72),
                            child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                    borderRadius:
                                        BorderRadius.circular(s.controlRadius),
                                    onTap: onTap,
                                    hoverColor: s.accent.withValues(alpha: .08),
                                    focusColor: s.accent.withValues(alpha: .16),
                                    highlightColor:
                                        s.accent.withValues(alpha: .24),
                                    splashColor:
                                        s.accent.withValues(alpha: .16),
                                    overlayColor: WidgetStateProperty.resolveWith(
                                        (states) => s.accent.withValues(
                                            alpha: states
                                                    .contains(WidgetState.pressed)
                                                ? .24
                                                : .08)),
                                    child: Center(child: child)))))));
            // 风扇格：**永远是「四瓣花 + 七根柱」**。
            // 原来自动空调时这里会换成一颗 AUTO 胶囊，等于七项挤在六格的位置上，
            // A/C 被顶到贴边框、电源右边空一大截（2026-11-15 用户口径：AUTO 多余）。
            // AUTO 开关挪回空调面板里，底栏这一格只负责「看风量 / 进面板」。
            final Widget fanSlot =
                DockFanCluster(controller: c, native: native, scale: dockScale);
            final songArtistLabel = title.isEmpty
                ? '等待媒体会话'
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
                                fallbackText:
                                    title.isEmpty ? '暂无播放' : title)),
                        SizedBox(height: Design.px(4)),
                        MarqueeText(
                            key: const ValueKey('dock-track-marquee'),
                            data: songArtistLabel,
                            style: TextStyle(
                                fontSize: Design.px(13 * dockScale),
                                height: 1.15,
                                color: s.muted)),
                      ]
                    : [
                        MarqueeText(
                            key: const ValueKey('dock-track-marquee'),
                            data: title.isEmpty ? '暂无播放' : title,
                            style: TextStyle(
                                fontSize: Design.px(
                                    _DockMetrics.musicTitle * dockScale),
                                fontWeight: FontWeight.w500)),
                        SizedBox(height: Design.px(4)),
                        MarqueeText(
                            key: const ValueKey('dock-artist-marquee'),
                            data: artist.isEmpty ? '等待媒体会话' : artist,
                            style: TextStyle(
                                fontSize: Design.px(14 * dockScale),
                                color: s.muted)),
                      ]);
            final Widget musicInfo = InkWell(
                key: const ValueKey('music-info'),
                onTap: () => showMusicPlayer(context, c),
                child: Row(children: [
                  ClipRRect(
                      key: const ValueKey('dock-music-artwork'),
                      borderRadius: BorderRadius.circular(Design.px(12)),
                      child: SizedBox(
                          width: Design.px(52),
                          height: Design.px(52),
                          child: MediaArtwork(media: media, demo: mediaDemo))),
                  SizedBox(width: Design.px(12)),
                  Expanded(child: trackMetadata),
                ]));
            final Widget playbackControls = Row(
                key: const ValueKey('dock-music-controls'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  action(
                      'previous',
                      Icons.skip_previous_outlined,
                      '上一首',
                      canPlay && (mediaDemo || media['canPrevious'] == true)
                          ? () => c.command('previous')
                          : null,
                      width: _DockMetrics.mediaAction,
                      iconScale: _DockMetrics.mediaIcon),
                  SizedBox(width: Design.px(_DockMetrics.spacing)),
                  IconAction(
                      key: const ValueKey('play-pause'),
                      icon: playing ? Icons.pause : Icons.play_arrow,
                      label: playing ? '暂停' : '播放',
                      size: Design.px(_DockMetrics.mediaAction),
                      iconSize: Design.px(_DockMetrics.mediaIcon * dockScale),
                      framed: false,
                      foregroundColor: s.accent,
                      onTap: media['available'] == true
                          ? (canToggle
                              ? () => c.command('toggle-play')
                              : null)
                          : () => c.command('toggle-play')),
                  SizedBox(width: Design.px(_DockMetrics.spacing)),
                  action(
                      'next',
                      Icons.skip_next_outlined,
                      '下一首',
                      canPlay && (mediaDemo || media['canNext'] == true)
                          ? () => c.command('next')
                          : null,
                      width: _DockMetrics.mediaAction,
                      iconScale: _DockMetrics.mediaIcon),
                ]);
            final transparent = transparentDock;
            final floating = c.appearance.dockLayout == 'floating' && !transparent;
            // The reserved strip stays the same height in both modes.
            return SizedBox(
                key: const ValueKey('bottom-dock'),
                height: Design.px(96),
                child: Padding(
                    padding: floating
                        ? EdgeInsets.symmetric(
                            horizontal: Design.px(16), vertical: Design.px(5))
                        : EdgeInsets.zero,
                    child: GlassSurface(
                        key: const ValueKey('dock-surface'),
                        dock: true,
                        transparent: transparent,
                        dockFramed: floating,
                        radius: floating ? s.radius : 0,
                        shadow: floating,
                        tone: SurfaceTone.strong,
                        padding: EdgeInsets.symmetric(
                            horizontal: Design.px(14), vertical: Design.px(7)),
                        child: Row(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                          // 导航和音乐使用相同 56 触控格、4 间距，节约出的宽度给空调。
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            navBtn(
                                'system-back',
                                NavChevronIcon(
                                    size: Design.px(
                                        _DockMetrics.navIcon * dockScale),
                                    color: navFg),
                                '返回',
                                () => c.command('system-back')),
                            SizedBox(width: Design.px(_DockMetrics.navSpacing)),
                            Builder(builder: (context) {
                              final homeActive = c.isGlobalDock
                                  ? native['desktopSelected'] == true &&
                                      mapOf(native['globalDock'])['expanded'] !=
                                          true
                                  : !c.settings &&
                                      c.page == c.defaultPageIndex &&
                                      (ModalRoute.of(context)?.isCurrent ??
                                          true);
                              return navBtn(
                                  'home',
                                  NavHomeIcon(
                                      size: Design.px(
                                          _DockMetrics.navIcon * dockScale),
                                      color: homeActive ? s.accent : navFg),
                                  '首页，长按进入桌面设置',
                                  c.homeFirst,
                                  active: homeActive,
                                  longPress: c.openSettings);
                            }),
                            SizedBox(width: Design.px(_DockMetrics.navSpacing)),
                            navBtn(
                                'all-apps',
                                NavAppsDotsIcon(
                                    size: Design.px(
                                        _DockMetrics.navIcon * dockScale),
                                    color: navFg),
                                '全部应用',
                                () => showAppsPanel(context, c)),
                            SizedBox(width: Design.px(_DockMetrics.navSpacing)),
                            navBtn(
                                'recents',
                                NavRecentsIcon(
                                    size: Design.px(
                                        _DockMetrics.navIcon * dockScale),
                                    color: navFg),
                                '最近任务',
                                () => c.command('show-recents')),
                            SizedBox(width: Design.px(_DockMetrics.navSpacing)),
                            navBtn(
                                'camera',
                                NavCamera360Icon(
                                    size: Design.px(
                                        _DockMetrics.navIcon * dockScale),
                                    color: navFg),
                                '360 影像',
                                () =>
                                    c.command('open-official', value: 'camera'))
                          ]),
                          gap(),
                          climateGroup(SizedBox(
                              width: Design.px(_DockMetrics.climateWidth -
                                  2 * _DockMetrics.groupPadding),
                              child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    capsuleItem(
                                        'dock-ac-indicator',
                                        ac == null
                                            ? '空调制冷状态未知'
                                            : (ac ? '空调制冷开启' : '空调制冷关闭'),
                                        climateWritable(native, 'ac')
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
                                                        color: !climateWritable(
                                                                native, 'ac')
                                                            ? s.disabled
                                                            : (!powerOff &&
                                                                    ac == true)
                                                                ? s.accent
                                                                : s.muted))))),
                                    capsuleItem(
                                        'dock-temperature-left',
                                        '主驾温度',
                                        () => showClimatePanel(context, c),
                                        temperatureText('left')),
                                    Builder(builder: (context) {
                                      final field = VehicleField.fromNative(
                                          native, 'blowing');
                                      final mode = demo
                                          ? climate['blowing'] as String?
                                          : (field.valid
                                              ? field.value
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
                                      final index = modes.indexOf(mode ?? '');
                                      return capsuleItem(
                                          'dock-airflow',
                                          '${airflowLabel(mode)}，点击切换',
                                          climateWritable(native, 'blowing') &&
                                                  index >= 0
                                              ? () => c.command(
                                                  'climate-blowing',
                                                  value: modes[(index + 1) %
                                                      modes.length])
                                              : null,
                                          AirflowIcon(
                                              mode: mode,
                                              size: Design.px(38 * dockScale),
                                              color: mode == null
                                                  ? s.disabled
                                                  : powerOff
                                                      ? s.muted
                                                      : s.accent));
                                    }),
                                    fanSlot,
                                    capsuleItem(
                                        'dock-circulation-indicator',
                                        recirc == null
                                            ? '空气循环状态未知'
                                            : (recirc ? '内循环' : '外循环'),
                                        climateWritable(native, 'recirc')
                                            ? () => c.command('climate-mode',
                                                value: 'recirc')
                                            : null,
                                        CirculationIcon(
                                            recirculating: recirc,
                                            color: !climateWritable(
                                                    native, 'recirc')
                                                ? s.disabled
                                                : (powerOff || recirc == null)
                                                    ? s.muted
                                                    : s.accent,
                                            // 稿面 37.3×23.3（1.6 : 1），
                                            // 所以 size 给高度 23.3 画布口径。
                                            size: Design.px(23 * dockScale))),
                                    capsuleItem(
                                        'dock-temperature-right',
                                        '副驾温度',
                                        () => showClimatePanel(context, c),
                                        temperatureText('right')),
                                    capsuleItem(
                                        'climate-power',
                                        '空调开关',
                                        climateWritable(native, 'power')
                                            ? () => c.command('climate-power')
                                            : null,
                                        DesignIcon(Icons.power_settings_new,
                                            size: Design.px(
                                                _DockMetrics.icon * dockScale),
                                            color: !climateWritable(
                                                    native, 'power')
                                                ? s.disabled
                                                : (!powerOff &&
                                                        (powerFlag == true ||
                                                            climate['power'] ==
                                                                true))
                                                    ? s.accent
                                                    : s.muted))
                                  ]
                                      .map((item) => Expanded(child: item))
                                      .toList()))),
                          gap(),
                          Expanded(
                              child: LayoutBuilder(
                                  builder: (context, constraints) {
                            final totalWidth = constraints.maxWidth;
                            final shortcutGap =
                                Design.px(_DockMetrics.groupSpacing);
                            final minMusicWidth =
                                Design.px(showMusicVisual ? 520 : 400);
                            final inlineWidth = dockShortcuts.length *
                                    Design.px(_DockMetrics.shortcutButton) +
                                (dockShortcuts.length > 1
                                    ? (dockShortcuts.length - 1) *
                                        Design.px(_DockMetrics.shortcutGap)
                                    : 0);
                            final availableForShortcuts =
                                totalWidth - minMusicWidth - shortcutGap;
                            final foldShortcuts = dockShortcuts.isNotEmpty &&
                                availableForShortcuts < inlineWidth;

                            final Widget musicBar = TickerMode(
                                enabled: true,
                                child: Center(
                                    child: SizedBox(
                                        height: Design.px(72),
                                        width: double.infinity,
                                        child: GlassSurface(
                                            key: const ValueKey(
                                                'dock-music-frame'),
                                            transparent: transparentDock,
                                            radius: s.controlRadius,
                                            shadow: false,
                                            flat: true,
                                            tone: SurfaceTone.soft,
                                            padding: EdgeInsets.zero,
                                            child: DockMusicProgressBackground(
                                                enabled: !transparentDock && c.appearance
                                                    .dockMusicProgressBackground,
                                                fluid:
                                                    c.appearance.dockMusicFluid,
                                                media: media,
                                                child: Padding(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                            horizontal:
                                                                Design.px(10)),
                                                    child: Row(children: [
                                                      Expanded(
                                                          child: KeyedSubtree(
                                                              key: const ValueKey(
                                                                  'dock-music-info'),
                                                              child:
                                                                  musicInfo)),
                                                      SizedBox(
                                                          width: Design.px(8)),
                                                      playbackControls,
                                                      if (showMusicVisual) ...[
                                                        SizedBox(
                                                            width:
                                                                Design.px(8)),
                                                        Expanded(
                                                            child:
                                                                DockMusicVisual(
                                                                    media:
                                                                        media,
                                                                    demo:
                                                                        mediaDemo,
                                                                    height:
                                                                        42)),
                                                      ],
                                                    ])))))));

                            final Widget boundedMusicBar = showMusicVisual
                                ? musicBar
                                : Align(
                                    alignment: Alignment.centerLeft,
                                    child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxWidth: Design.px(
                                                _DockMetrics.musicMaxWidth)),
                                        child: musicBar));

                            if (dockShortcuts.isEmpty) {
                              return boundedMusicBar;
                            }

                            final guideAnchors =
                                MinusOneGuideScope.maybeOf(context);
                            final Widget shortcutsWidget = KeyedSubtree(
                              key: guideAnchors?.dockShortcutsKey,
                              child: foldShortcuts
                                  ? _DockShortcutsFoldButton(
                                      count: dockShortcuts.length,
                                      onTap: () =>
                                          showDockShortcutsMenu(context, c),
                                      onLongPress: () =>
                                          showDockShortcutPicker(context, c))
                                  : _DockShortcutsInlineStrip(
                                      apps: dockShortcuts,
                                      controller: c,
                                      onManage: () =>
                                          showDockShortcutPicker(context, c)),
                            );

                            return Row(children: [
                              Expanded(child: boundedMusicBar),
                              SizedBox(width: shortcutGap),
                              shortcutsWidget,
                            ]);
                          })),
                          gap(),
                          KeyedSubtree(
                              key: MinusOneGuideScope.maybeOf(context)
                                  ?.uniMenuKey,
                              child: IconAction(
                                  key: const ValueKey('uni-menu'),
                                  icon: Icons.apps,
                                  label: 'UNI菜单，包含UNI桌面设置',
                                  size: Design.px(_DockMetrics.action),
                                  framed: false,
                                  onTap: () => showUniDockMenu(context, c),
                                  child: UniAppIcon(
                                      size: Design.px(
                                          _DockMetrics.icon * dockScale))))
                        ]))));
          }));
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
            final shortcutRadius = BorderRadius.circular(s.controlRadius * .72);
            return Tooltip(
              message: '$name（长按管理）',
              child: LiquidPress(
                borderRadius: shortcutRadius,
                child: Semantics(
                  button: true,
                  label: name,
                  child: SizedBox(
                    width: btnSize,
                    height: btnSize,
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: shortcutRadius,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('dock-shortcut-$id'),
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
    final foldRadius = BorderRadius.circular(s.controlRadius * .72);
    return Tooltip(
      message: '快捷应用（$count）',
      child: LiquidPress(
        borderRadius: foldRadius,
        child: Semantics(
          button: true,
          label: '快捷应用菜单',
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
  String? get barrierLabel => '关闭快捷应用菜单';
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
                      title: launcher.appName(app),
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
                  title: '管理快捷应用',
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
                child: RepaintBoundary(child: inner))),
        child: child);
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
  String? get barrierLabel => '关闭UNI菜单';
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
                          size: 28, color: s.accent.withValues(alpha: .9)),
                      title: '传文件 / 通网盘',
                      onTap: () => Navigator.pop(context, 'transfer')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-cleaner'),
                      icon: UniIcon('uni-trash',
                          size: 28, color: s.accent.withValues(alpha: .9)),
                      title: '垃圾清理',
                      onTap: () => Navigator.pop(context, 'cleaner')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-dock-shortcuts'),
                      icon: Icon(Icons.grid_view_rounded,
                          size: 26, color: s.accent.withValues(alpha: .9)),
                      title: '底栏快捷应用',
                      onTap: () => Navigator.pop(context, 'dock-shortcuts')),
                  const SizedBox(height: 5.2),
                  _UniPopupItem(
                      key: const ValueKey('uni-menu-settings'),
                      icon: UniIcon('uni-slider',
                          size: 28, color: s.accent.withValues(alpha: .9)),
                      title: 'UNI 桌面设置',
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
                child: RepaintBoundary(child: inner))),
        child: child);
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
                          child: Text(title,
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
      title: '车辆信息',
      closeLabel: '关闭车辆信息',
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
