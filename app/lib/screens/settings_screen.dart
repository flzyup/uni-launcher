import 'dart:math' as math;

import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../model/appearance.dart';
import '../model/page_motion.dart';
import '../model/vehicle_data.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../widgets/glass_surface.dart';
import '../widgets/liquid_press.dart';
import '../widgets/liquid_material.dart';
import '../widgets/scene_background.dart';
import '../widgets/uni_icon.dart';
import '../widgets/launcher_dialog.dart';
import '../widgets/system_settings.dart';
import '../widgets/system_optimizer_panel.dart';
import '../widgets/setting_block.dart';
import '../widgets/integration_settings.dart';
import '../widgets/vehicle_memory_settings.dart';
import '../widgets/spectrum_painter.dart';
import '../widgets/settings_cards.dart';
import '../widgets/choice_button.dart';
import '../ota/update_controller.dart';
import '../ota/update_ui.dart';
import '../widgets/ambient_light_settings.dart';
import '../widgets/cluster_lyrics_settings.dart';
import '../widgets/day_night_sheet.dart';
import '../widgets/home_double_tap_sheet.dart';
import '../widgets/storage_cleaner_panel.dart';
import '../widgets/color_picker.dart';
import '../widgets/native_slice_builder.dart';
import '../widgets/wallpaper_library_sheet.dart';
import '../widgets/screen_saver_settings.dart';
import '../widgets/plugin_settings.dart';
import '../widgets/scroll_edge_fade.dart';
import '../widgets/shortcut_grid_picker.dart';
import '../platform/ambient_light.dart';
import '../l10n/uni_l10n.dart';

class SettingsScreen extends StatelessWidget {
  final LauncherController controller;
  final UpdateController? update;
  const SettingsScreen({super.key, required this.controller, this.update});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final reveal = LiquidReveal.of(context);
    return SettingsControllerScope(
        controller: c,
        child: Padding(
            // sim `.ss-page`：左右 26.67、上 10、下 14（底栏由外壳单独占位）。
            padding: EdgeInsets.fromLTRB(Design.dz(26.67), Design.dz(10),
                Design.dz(26.67), Design.dz(14)),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // sim `.ss-head`：58 高，返回键 53.33 圆形 + 标题 30 / 副标题 16.67。
                  SizedBox(
                      height: 58,
                      child: reveal != null
                          ? FadeTransition(
                              opacity: reveal, child: const _SettingsHeader())
                          : const _SettingsHeader()),
                  SizedBox(height: Design.dz(14)),
                  Expanded(
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                        const SizedBox(width: 271.67, child: _SettingsNav()),
                        SizedBox(width: Design.dz(18.33)),
                        Expanded(child: _SettingsMain(child: _page(c, update)))
                      ])),
                ])));
  }

  static Widget _page(LauncherController c, UpdateController? update) =>
      switch (c.settingsTab) {
        'appearance' => AppearanceSettings(controller: c),
        'wallpaper' => WallpaperScreensaverSettings(controller: c),
        'dock' || 'connections' => DockSettings(controller: c),
        'motion' => PageMotionSettings(controller: c),
        'ambient' => AmbientLightSettingsTab(controller: c),
        'cluster' => const ClusterLyricsSettingsTab(),
        'memory' => VehicleMemorySettings(controller: c),
        'cleaner' => CleanerPanel(controller: c),
        'optimize' => const SystemOptimizerPanel(),
        'system' => SystemSettingsPanel(controller: c),
        'plugins' => PluginSettings(controller: c),
        'about' => update == null
            ? Center(child: Text(l10n('更新服务暂不可用')))
            : AboutPanel(
                update: update,
                vehicleLabel: vehicleHeaderTitle(c.native.value)),
        _ => SystemSettingsPanel(controller: c)
      };
}

/// 返回桌面：圆形描边按钮，只放一支箭头、垂直居中。
///
/// 图标用 `arrow_back_ios_new`，跟「全部应用」面板 `_header` 的返回是同一个
/// 字形；那边是 px(28.8)（1920 口径），换成稿子口径正好 dz(24)，比原来
/// dz(20) 的 `arrow_back` 看着大一圈也细一点，不会把 53.33 的圆塞满。
/// sim `.ss-back` 原本箭头下面还有一行 9.5 号「返回桌面」小字，实车上去掉了
/// ——53.33 的圆圈里塞两行字，箭头被顶到偏上，看着像没对齐。
class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader();
  @override
  Widget build(BuildContext context) {
    final c = SettingsControllerScope.of(context);
    // 标题行浮在壁纸上，不在浅色面板里。整行放进 WallpaperInk，
    // 返回键和标题一起按照片明暗换字色，浅色模式配深色壁纸才看得清。
    // 同 `_SettingsNav`：SettingsScreen 里是 `const _SettingsHeader()` 且
    // `SettingsControllerScope` 只比对 controller 引用，必须显式依赖外层
    // `SurfaceStyle` 并订阅 `c`，切壁纸/日夜/皮肤时标题栏才会实时刷新。
    SurfaceStyle.of(context);
    return ListenableBuilder(
        listenable: c,
        builder: (context, _) => WallpaperInk(
            appearance: c.appearance,
            child: Builder(builder: (context) {
              final s = SurfaceStyle.of(context);
              return Row(children: [
                DesignCircleButton(
                    key: const ValueKey('settings-back'),
                    icon: Icons.arrow_back_ios_new,
                    label: l10n('返回桌面'),
                    onTap: c.home,
                    size: Design.dz(53.33),
                    iconSize: Design.dz(24),
                    borderRadius: BorderRadius.circular(s.controlRadius),
                    iconColor:
                        s.nocturne ? s.text.withValues(alpha: .92) : s.text),
                SizedBox(width: Design.dz(20)),
                Flexible(
                  child: Text(l10n('桌面设置'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: s.text,
                          fontSize: Design.dz(30),
                          height: 1.15,
                          fontWeight: FontWeight.w500,
                          letterSpacing: Design.dz(-.3))),
                ),
                const Spacer()
              ]);
            })));
  }
}

/// 左导航：sim `.ss-nav`（271.67 宽、25 圆角、11.67 内边距、8.33 行距）。
class _SettingsNav extends StatelessWidget {
  const _SettingsNav();
  @override
  Widget build(BuildContext context) {
    final c = SettingsControllerScope.of(context), s = SurfaceStyle.of(context);
    final tabs = [
      ('appearance', Icons.palette_outlined, l10n('主题外观')),
      ('wallpaper', Icons.wallpaper_outlined, l10n('壁纸屏保')),
      ('motion', Icons.animation_outlined, l10n('动画频谱')),
      ('ambient', Icons.light_outlined, l10n('氛围灯')),
      ('cluster', Icons.connected_tv_outlined, l10n('仪表投屏')),
      ('memory', Icons.tune_outlined, l10n('记忆配置')),
      ('cleaner', Icons.cleaning_services_outlined, l10n('垃圾清理')),
      ('optimize', Icons.bolt_outlined, l10n('系统优化')),
      ('dock', Icons.dashboard_outlined, l10n('应用设置')),
      ('system', Icons.settings_suggest_outlined, l10n('系统调试')),
      ('plugins', Icons.extension_outlined, l10n('桌面插件')),
      ('about', Icons.info_outline, l10n('关于UNI桌面')),
    ];
    final list = ScrollEdgeFade(
        child: SingleChildScrollView(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
          // 左导航在 `SettingsScreen` 里是 `const SizedBox(child: _SettingsNav())`：
          // 那块 SizedBox 是编译期常量，父级重建时 element 直接命中「同一个
          // widget」的短路，整棵子树根本不进 build。而 Scope 的
          // updateShouldNotify 只比 controller 引用，永远不会变——结果就是
          // 点别的分类时正文换了、左边高亮一直钉在第一项上。
          // 这里自己订阅一次 controller，重建与父级是否短路无关。
          ListenableBuilder(
              listenable: c,
              builder: (context, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, tab) in tabs.indexed) ...[
                          if (index != 0) SizedBox(height: Design.dz(8.33)),
                          ChoiceButton(
                              key: ValueKey('tab-${tab.$1}'),
                              kind: ChoiceKind.nav,
                              height: 49,
                              radius: 14,
                              selected: c.settingsTab == tab.$1,
                              padding: EdgeInsets.symmetric(
                                  horizontal: Design.dz(14)),
                              alignment: Alignment.centerLeft,
                              onPressed: () => c.tab(tab.$1),
                              child: Row(children: [
                                DesignIcon(tab.$2, size: Design.dz(23)),
                                SizedBox(width: Design.dz(13)),
                                Expanded(
                                    child: Text(l10n(tab.$3),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        // 颜色取自 ChoiceButton 的同一套规则，不再各写一份。
                                        style: TextStyle(
                                            fontSize: Design.dz(18),
                                            color: ChoiceButton.foregroundOf(
                                                s,
                                                ChoiceKind.nav,
                                                c.settingsTab == tab.$1))))
                              ]))
                        ]
                      ]))
        ])));
    final pad = EdgeInsets.all(Design.dz(11.67));
    if (!s.nocturne) {
      return GlassSurface(padding: pad, child: list);
    }
    return DecoratedBox(
        decoration: BoxDecoration(
            color:
                s.wallpaperBacked ? s.surface : s.text.withValues(alpha: .035),
            borderRadius: BorderRadius.circular(s.radius),
            border: Border.all(
                color: s.dark
                    ? s.text.withValues(alpha: .11)
                    : Colors.white.withValues(alpha: .86))),
        child: Padding(padding: pad, child: list));
  }
}

/// 右侧主面板：sim `.ss-main`（25 圆角、白 2.8% 底、白 8% 描边、25/28.33 内边距）。
///
/// 切换皮肤时外层会在 `GlassSurface`（液态玻璃/经典）与 `DecoratedBox`（暗夜）
/// 之间切换；通过稳定的 GlobalKey 保住内层各页签的状态，避免 `_AppearanceSettingsState`
/// 被卸载重建导致 `_overflowing` 复位、整栏出现横向 `right: 0 <-> 10` 跳动及滚动回顶。
class _SettingsMain extends StatefulWidget {
  final Widget child;
  const _SettingsMain({required this.child});

  @override
  State<_SettingsMain> createState() => _SettingsMainState();
}

class _SettingsMainState extends State<_SettingsMain> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final pad = EdgeInsets.symmetric(
        horizontal: Design.dz(28.33), vertical: Design.dz(25));
    final keyedChild = KeyedSubtree(key: _contentKey, child: widget.child);
    if (!s.nocturne) return GlassSurface(padding: pad, child: keyedChild);
    return DecoratedBox(
        key: const ValueKey('settings-main-contrast-plane'),
        decoration: BoxDecoration(
            color:
                s.wallpaperBacked ? s.surface : s.text.withValues(alpha: .028),
            borderRadius: BorderRadius.circular(s.radius),
            border: Border.all(
                color: s.dark
                    ? s.text.withValues(alpha: .11)
                    : Colors.white.withValues(alpha: .86))),
        child: Padding(padding: pad, child: keyedChild));
  }
}

/// 应用设置：导航播放器、音乐播放器、媒体导航联动、全局底栏、交互反馈与开机 HOME 键。
class DockSettings extends StatelessWidget {
  final LauncherController controller;
  const DockSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DockRuntimeSettings(controller: c),
        SizedBox(height: Design.dz(11.67)),
        _UiSoundBlock(controller: c),
        SizedBox(height: Design.dz(11.67)),
        Expanded(child: SystemDefaultHomeBlock(controller: c)),
      ],
    );
    final rightColumn =
        SizedBox.expand(child: BootAndHomeSettings(controller: c));
    return ScrollEdgeFade(
        child: SingleChildScrollView(
            key: const PageStorageKey('dock-settings-scroll'),
            padding: EdgeInsets.zero,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ConnectionSettings(scrollable: false),
                  SizedBox(height: Design.dz(11.67)),
                  IntrinsicHeight(
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: leftColumn),
                          SizedBox(width: Design.dz(11.67)),
                          Expanded(child: rightColumn),
                        ]),
                  ),
                ])));
  }
}

class _UiSoundBlock extends StatelessWidget {
  final LauncherController controller;
  const _UiSoundBlock({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return NativeSliceBuilder(
        valueListenable: c.native,
        select: (native) {
          final raw = native['integrationPreferences'];
          return raw is Map ? raw['uiSoundEnabled'] : null;
        },
        builder: (context, native) {
          final raw = native['integrationPreferences'];
          final enabled = raw is Map ? raw['uiSoundEnabled'] != false : true;
          return SettingBlock(
              title: l10n('交互反馈'),
              child: SettingRow(
                  label: l10n('按键点击音'),
                  height: 58,
                  divider: false,
                  trailing: DesignSwitch(
                      key: const ValueKey('ui-sound'),
                      value: enabled,
                      onChanged: (value) =>
                          c.command('ui-sound', enabled: value))));
        });
  }
}

/// 外观壁纸右栏的底栏开关：全局底栏，以及是否隐藏系统原有导航栏。
class _GlobalDockBlock extends StatelessWidget {
  final LauncherController controller;
  const _GlobalDockBlock({required this.controller});

  @override
  Widget build(BuildContext context) {
    final a = controller.appearance;
    final s = SurfaceStyle.of(context);
    return ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: controller.native,
        builder: (context, native, _) {
          Map<String, dynamic> mapOf(Object? value) =>
              value is Map ? Map<String, dynamic>.from(value) : {};
          final dock = mapOf(native['globalDock']);
          final navGranted = native['systemNavigationGranted'] == true;
          return SettingBlock(
              title: l10n('底栏'),
              dense: true,
              padding: AppearanceSettings.blockPadding(),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingRow(
                        label: l10n('全局底栏'),
                        note: l10n(dock['allowed'] == true
                            ? l10n('在其他应用中使用相同的首页、空调和音乐控制')
                            : l10n('开启后需允许悬浮显示')),
                        height: Design.dz(52),
                        trailing: DesignSwitch(
                            key: const ValueKey('global-dock'),
                            semanticLabel: l10n('全局底栏'),
                            value: dock['enabled'] == true,
                            onChanged: (value) => controller
                                .command('global-dock', enabled: value))),
                    SettingRow(
                        label: l10n('隐藏系统原有导航栏'),
                        note: l10n(navGranted
                            ? l10n('关闭后恢复原有显示；独立于全局底栏设置')
                            : l10n('需要系统授予导航栏管理权限')),
                        height: Design.dz(52),
                        trailing: DesignSwitch(
                            key: const ValueKey('system-navigation-hidden'),
                            semanticLabel: l10n('隐藏系统原有导航栏'),
                            value: native['systemNavigationHidden'] == true,
                            onChanged: navGranted
                                ? (value) => controller.command(
                                    'system-navigation-hidden',
                                    enabled: value)
                                : null)),
                    SizedBox(
                      key: const ValueKey('dock-background-row'),
                      height: Design.dz(42),
                      child: Row(children: [
                        Expanded(
                            child: Text(l10n('底栏背景'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: Design.dz(14.5),
                                    fontWeight: FontWeight.w500,
                                    color: s.text))),
                        SizedBox(width: Design.dz(12)),
                        DesignSwitch(
                            key: const ValueKey('dock-background-switch'),
                            value: a.dockBackground,
                            semanticLabel: l10n('底栏背景'),
                            onChanged: (v) => controller.setAppearance(
                                a.copyWith(dockBackground: v))),
                      ]),
                    ),
                    const SettingsDivider(),
                    SizedBox(height: Design.dz(8)),
                    Row(children: [
                      SizedBox(
                        width: Design.dz(96),
                        child: Text(l10n('底栏样式'),
                            style: TextStyle(
                                fontSize: Design.dz(13.5), color: s.muted)),
                      ),
                      for (final (index, layout) in [
                        ('floating', l10n('悬浮')),
                        ('full', l10n('铺满'))
                      ].indexed) ...[
                        if (index > 0) SizedBox(width: Design.dz(8)),
                        Expanded(
                            child: ChoiceButton(
                                key: ValueKey('dock-layout-${layout.$1}'),
                                kind: ChoiceKind.filled,
                                height: Design.compactControlHeight,
                                selected: a.dockLayout == layout.$1,
                                onPressed: () => controller.setAppearance(
                                    a.copyWith(dockLayout: layout.$1)),
                                child: Text(l10n(layout.$2),
                                    style:
                                        TextStyle(fontSize: Design.dz(13.5)))))
                      ]
                    ]),
                    SizedBox(height: Design.dz(8)),
                    Row(children: [
                      SizedBox(
                        width: Design.dz(96),
                        child: Text(l10n('底栏图标大小'),
                            style: TextStyle(
                                fontSize: Design.dz(13.5), color: s.muted)),
                      ),
                      for (final (index, item) in [
                        ('small', l10n('小')),
                        ('medium', l10n('中')),
                        ('large', l10n('大')),
                        ('extraLarge', l10n('超大')),
                      ].indexed) ...[
                        if (index > 0) SizedBox(width: Design.dz(8)),
                        Expanded(
                            child: ChoiceButton(
                                key: ValueKey('dock-size-${item.$1}'),
                                kind: ChoiceKind.filled,
                                height: Design.compactControlHeight,
                                selected: a.dockSize == item.$1,
                                onPressed: () => controller.setAppearance(
                                    a.copyWith(dockSize: item.$1)),
                                child: Text(l10n(item.$2),
                                    style:
                                        TextStyle(fontSize: Design.dz(13.5))))),
                      ],
                    ]),
                    SizedBox(height: Design.dz(8)),
                    Row(children: [
                      SizedBox(
                        width: Design.dz(96),
                        child: Text(l10n('底栏高度'),
                            style: TextStyle(
                                fontSize: Design.dz(13.5), color: s.muted)),
                      ),
                      for (final (index, item) in [
                        ('standard', l10n('标准 (96px)')),
                        ('tall', l10n('加高 (112px)')),
                        ('oem', l10n('原车 (136px)')),
                      ].indexed) ...[
                        if (index > 0) SizedBox(width: Design.dz(8)),
                        Expanded(
                            child: ChoiceButton(
                                key: ValueKey('dock-height-${item.$1}'),
                                kind: ChoiceKind.filled,
                                height: Design.compactControlHeight,
                                selected: a.dockHeight == item.$1,
                                onPressed: () => controller.setAppearance(
                                    a.copyWith(dockHeight: item.$1)),
                                child: Text(item.$2,
                                    style:
                                        TextStyle(fontSize: Design.dz(12.5))))),
                      ],
                    ]),
                  ]));
        });
  }
}

/// 底栏音乐控件：底栏歌词、底栏频谱、进度动效开关，以及开启后的动效样式。
class DockMusicToolbarBlock extends StatelessWidget {
  final LauncherController controller;
  const DockMusicToolbarBlock({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final a = c.appearance;
    final s = SurfaceStyle.of(context);
    final effectiveStyle = a.effectiveDockMusicProgressStyle;
    final autoStyle = a.dockMusicProgressStyleIsAuto;
    final showProgressStyle = a.dockMusicProgressBackground;
    Widget pairDivider() => Container(
        width: 0.75,
        height: Design.dz(20),
        margin: EdgeInsets.symmetric(horizontal: Design.dz(14)),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              s.edge.withValues(alpha: .55),
              Colors.transparent,
            ],
          ),
        ));
    const options = Appearance.dockMusicProgressStyleOptions;
    return SettingBlock(
        title: l10n('底栏音乐控件'),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: Design.dz(44),
            child: Row(children: [
              Expanded(
                child: Row(children: [
                  Expanded(
                    child: Text(l10n('底栏歌词'),
                        style: TextStyle(
                            fontSize: Design.dz(15),
                            fontWeight: FontWeight.w500,
                            color: s.text)),
                  ),
                  DesignSwitch(
                      key: const ValueKey('dock-music-lyrics-switch'),
                      value: a.dockMusicLyrics,
                      onChanged: (value) =>
                          c.setAppearance(a.copyWith(dockMusicLyrics: value))),
                ]),
              ),
              pairDivider(),
              Expanded(
                child: Row(children: [
                  Expanded(
                    child: Text(l10n('底栏频谱'),
                        style: TextStyle(
                            fontSize: Design.dz(15),
                            fontWeight: FontWeight.w500,
                            color: s.text)),
                  ),
                  DesignSwitch(
                      key: const ValueKey('dock-music-visual-switch'),
                      value: a.dockMusicVisual,
                      onChanged: (value) =>
                          c.setAppearance(a.copyWith(dockMusicVisual: value))),
                ]),
              ),
            ]),
          ),
          const SettingsDivider(),
          SizedBox(
            height: Design.dz(44),
            child: Row(children: [
              Expanded(
                child: Text(l10n('进度动效'),
                    style: TextStyle(
                        fontSize: Design.dz(15),
                        fontWeight: FontWeight.w500,
                        color: s.text)),
              ),
              DesignSwitch(
                key: const ValueKey('dock-music-progress-switch'),
                value: showProgressStyle,
                onChanged: (value) => c.setAppearance(
                    a.copyWith(dockMusicProgressBackground: value)),
              ),
            ]),
          ),
          if (showProgressStyle) ...[
            const SettingsDivider(),
            SizedBox(
              height: Design.dz(42),
              child: Row(children: [
                Expanded(
                  child: Text(l10n('动效样式'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.dz(15),
                          fontWeight: FontWeight.w500,
                          color: s.text)),
                ),
                if (!autoStyle)
                  DesignTextAction(
                    l10n('跟随主题'),
                    key: const ValueKey('dock-music-progress-style-auto'),
                    onPressed: () => c.setAppearance(a.copyWith(
                      dockMusicProgressStyle: 'auto',
                      dockMusicFluid: true,
                    )),
                  )
                else
                  Text(
                    l10n('主题默认'),
                    style: TextStyle(fontSize: Design.dz(12.5), color: s.muted),
                  ),
              ]),
            ),
            SizedBox(height: Design.dz(6)),
            Row(children: [
              for (var idx = 0; idx < options.length; idx++) ...[
                if (idx > 0) SizedBox(width: Design.dz(6)),
                Expanded(
                  child: ChoiceButton(
                    key: ValueKey(
                        'dock-music-progress-style-${options[idx].$1}'),
                    height: Design.dz(34),
                    selected: effectiveStyle == options[idx].$1,
                    onPressed: () => c.setAppearance(a.copyWith(
                      dockMusicProgressStyle: options[idx].$1,
                      dockMusicFluid: options[idx].$1 == 'fluid',
                    )),
                    child: Text(
                      l10n(options[idx].$2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: Design.dz(13)),
                    ),
                  ),
                ),
              ],
            ]),
          ],
        ]));
  }
}

/// 底栏快捷应用独立面板：直接显示当前已选应用图标与「+」入口，点击即可管理。
class DockShortcutsBlock extends StatelessWidget {
  final LauncherController controller;
  const DockShortcutsBlock({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = SurfaceStyle.of(context);
    final selected = c.dockShortcutApps;
    final slotSize = Design.dz(48);
    final corner = (s.controlRadius * .75).clamp(Design.dz(8), Design.dz(13));
    return NativeSliceBuilder(
      valueListenable: c.native,
      select: (n) => [n['apps'], n['appNames']],
      builder: (context, native) {
        final appsById = <String, Map<String, dynamic>>{};
        final rawApps = native['apps'];
        if (rawApps is List) {
          for (final raw in rawApps) {
            if (raw is Map && raw['id'] is String) {
              appsById[raw['id'] as String] = Map<String, dynamic>.from(raw);
            }
          }
        }
        return SettingBlock(
          title: l10n('底栏快捷应用'),
          trailing: DesignTextAction(
            l10n('管理 (${selected.length}/${Appearance.maxDockShortcuts})'),
            key: const ValueKey('dock-shortcuts-settings-manage'),
            onPressed: () => showDockShortcutPicker(context, c),
          ),
          child: Row(
            children: [
              for (var i = 0; i < selected.length; i++) ...[
                if (i > 0) SizedBox(width: Design.dz(10)),
                _shortcutAppTile(
                  context,
                  s: s,
                  appId: selected[i],
                  app: appsById[selected[i]],
                  slotSize: slotSize,
                  corner: corner,
                  onTap: () => showDockShortcutPicker(context, c),
                ),
              ],
              if (selected.length < Appearance.maxDockShortcuts) ...[
                if (selected.isNotEmpty) SizedBox(width: Design.dz(10)),
                InkWell(
                  key: const ValueKey('dock-shortcuts-add-slot'),
                  borderRadius: BorderRadius.circular(corner),
                  onTap: () => showDockShortcutPicker(context, c),
                  child: CustomPaint(
                    painter: DashedBorderPainter(
                      color: s.muted.withValues(alpha: .55),
                      radius: corner,
                    ),
                    child: SizedBox(
                      width: slotSize,
                      height: slotSize,
                      child: Center(
                        child: Icon(
                          Icons.add_rounded,
                          size: Design.dz(22),
                          color: s.tintedText,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (selected.isEmpty) ...[
                SizedBox(width: Design.dz(12)),
                Expanded(
                  child: Text(
                    l10n('点击 + 添加底栏快捷应用'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: Design.dz(13), color: s.muted),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _shortcutAppTile(
    BuildContext context, {
    required SurfaceStyle s,
    required String appId,
    required Map<String, dynamic>? app,
    required double slotSize,
    required double corner,
    required VoidCallback onTap,
  }) {
    final bytes = app?['iconBytes'];
    final label = app?['label']?.toString() ?? appId;
    return Tooltip(
      message: l10n(label),
      child: Material(
        color: s.soft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(corner),
          side: BorderSide(color: s.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('dock-shortcut-slot-$appId'),
          onTap: onTap,
          child: SizedBox(
            width: slotSize,
            height: slotSize,
            child: Padding(
              padding: EdgeInsets.all(Design.dz(6)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                    (corner - Design.dz(3)).clamp(0.0, corner)),
                child: bytes is Uint8List && bytes.isNotEmpty
                    ? Image.memory(
                        bytes,
                        cacheWidth: 96,
                        gaplessPlayback: true,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Icon(Icons.apps_rounded,
                            size: Design.dz(24), color: s.muted),
                      )
                    : Icon(Icons.apps_rounded,
                        size: Design.dz(24), color: s.muted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 开机与实体 HOME 键。
///
/// 上游 0.7.11 带进来时是 `Design.px` + `DesignSwitchTile` + `OutlinedButton`
/// 那一套老画法，塞进这页就明显比别的块小一圈、开关也不是同一颗。这里按设置
/// 页的统一控件重排：`.blk` + `.set-row` + 46×26 自绘开关 + `.opt` 档位按钮。
class BootAndHomeSettings extends StatelessWidget {
  final LauncherController controller;
  const BootAndHomeSettings({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) => native['integrationPreferences'],
        builder: (context, native) {
          final c = controller, s = SurfaceStyle.of(context);
          final prefs = native['integrationPreferences'] is Map
              ? Map<String, dynamic>.from(native['integrationPreferences'])
              : const <String, dynamic>{};
          final bootAutostart = prefs['bootAutostart'] != false;
          final rawApps = prefs['homeApps'] is List
              ? (prefs['homeApps'] as List).whereType<Map>().toList()
              : const <Map>[];
          final homeApps = <Map<String, dynamic>>[
            if (rawApps.isEmpty) ...[
              {
                'package': 'xyz.i4o.uni.launcher',
                'label': l10n('UNI 桌面'),
                'isUni': true
              },
              {
                'package': 'ecarx.launcher3',
                'label': l10n('原车系统桌面'),
                'isUni': false
              },
            ] else
              for (final app in rawApps) Map<String, dynamic>.from(app),
          ];

          final currentTarget = '${prefs['homeKeyTarget'] ?? 'uni'}';

          // 命令只认 uni / oem 两个别名和真实包名，选项显示的却是应用名，
          // 所以 key 与选中判定都从这里算，别在按钮里各写一份。
          String targetOf(Map<String, dynamic> app) {
            final isUni = app['isUni'] == true ||
                app['package'] == 'xyz.i4o.uni.launcher';
            if (isUni) return 'uni';
            if (app['package'] == 'ecarx.launcher3') return 'oem';
            return '${app['package']}';
          }

          bool selectedOf(Map<String, dynamic> app) {
            final key = targetOf(app);
            if (currentTarget == key) return true;
            return currentTarget == '${app['package']}';
          }

          // 直接返回块本身、不再套一层 Column：外面靠 Expanded 把它拉到和左栏同高，
          // 套一层 Column 会让高度在上层就被吃掉，块底还是短一截。
          return SettingBlock(
              title: l10n('开机 HOME 键'),
              trailing: DesignTextAction(l10n('双击最近任务'),
                  key: const ValueKey('home-double-tap-entry'),
                  onPressed: () => showHomeDoubleTapSheet(context, c)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingRow(
                      key: const ValueKey('boot-autostart'),
                      label: l10n('开机自启动 UNI 桌面'),
                      trailing: DesignSwitch(
                          key: const ValueKey('boot-autostart-switch'),
                          value: bootAutostart,
                          onChanged: (v) => c.setBootAutostart(v)),
                    ),
                    SizedBox(height: Design.dz(11)),
                    // 开机落在第几页。和上面那颗开关是同一件事的两半（进哪个
                    // 桌面 / 进哪一页），所以摆在一起。
                    // 它顺带管着「会不会把导航拉起来」：导航卡不在开机页上，
                    // 卡片就不会向原生发 create，导航应用也就不会被拉起来。
                    ListenableBuilder(
                        listenable: c,
                        builder: (context, _) {
                          final bootPage = c.appearance.bootPage;
                          return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                DesignFieldLabel(l10n('开机进入')),
                                SizedBox(height: Design.dz(9)),
                                Wrap(
                                    spacing: Design.dz(9),
                                    runSpacing: Design.dz(9),
                                    children: [
                                      for (final (label, value, keyName) in [
                                        (
                                          l10n('上次停留'),
                                          Appearance.bootPageLast,
                                          'boot-page-last'
                                        ),
                                        if (c.hasMinusOne)
                                          (
                                            l10n('负一屏'),
                                            Appearance.bootPageMinusOne,
                                            'boot-page-minus-1'
                                          ),
                                        for (var i = 0; i < c.pageCount; i++)
                                          (
                                            l10n('第 ${i + 1} 页'),
                                            i,
                                            'boot-page-$i'
                                          ),
                                      ])
                                        ChoiceButton(
                                            key: ValueKey(keyName),
                                            kind: ChoiceKind.filled,
                                            height: Design.controlHeight,
                                            radius: 11,
                                            shrink: true,
                                            selected: bootPage == value,
                                            onPressed: () =>
                                                c.setBootPage(value),
                                            child: Text(l10n(label),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize:
                                                        Design.dz(14.5)))),
                                    ]),
                              ]);
                        }),
                    SizedBox(height: Design.dz(11)),
                    DesignFieldLabel(l10n('实体 HOME 键打开的桌面')),
                    SizedBox(height: Design.dz(9)),
                    Wrap(
                        spacing: Design.dz(9),
                        runSpacing: Design.dz(9),
                        children: [
                          for (final app in homeApps)
                            ChoiceButton(
                                key: ValueKey('home-target-${targetOf(app)}'),
                                kind: ChoiceKind.filled,
                                height: Design.controlHeight,
                                radius: 11,
                                shrink: true,
                                selected: selectedOf(app),
                                onPressed: () =>
                                    c.setHomeKeyTarget(targetOf(app)),
                                child: Text('${app['label']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        TextStyle(fontSize: Design.dz(14.5)))),
                        ]),
                  ]));
        },
      );
}

class SystemDefaultHomeBlock extends StatelessWidget {
  final LauncherController controller;
  const SystemDefaultHomeBlock({super.key, required this.controller});
  @override
  Widget build(BuildContext context) => SettingBlock(
        title: l10n('系统默认桌面'),
        child: Align(
            alignment: Alignment.centerLeft,
            child: DesignSmallAction(l10n('打开系统设置'),
                key: const ValueKey('open-home-settings-button'),
                icon: Icons.settings_outlined,
                onPressed: controller.openHomeSettings)),
      );
}

class ConnectionSettings extends StatelessWidget {
  final bool scrollable;
  const ConnectionSettings({super.key, this.scrollable = true});
  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: SettingsControllerScope.of(context).native,
      select: (native) {
        final nav = native['navigation'];
        final navMap = nav is Map ? nav : null;
        final media = native['media'];
        final mediaMap = media is Map ? media : null;
        return [
          navMap?['preferredPackage'],
          navMap?['options'],
          navMap?['reason'],
          navMap?['enabled'],
          mediaMap?['lyricTimelineWords'],
          native['integrationPreferences'],
          native['apps'],
          native['appNames'],
        ];
      },
      builder: (context, native) => IntegrationSettings(
          controller: SettingsControllerScope.of(context),
          native: native,
          scrollable: scrollable));
}

List<List<MapEntry<String, String>>> _spectrumStyleRows() {
  const columns = 4;
  final entries = spectrumStyleLabels.entries.toList();
  return [
    for (var i = 0; i < entries.length; i += columns)
      entries.sublist(i, math.min(i + columns, entries.length)),
  ];
}

class SpectrumSettings extends StatelessWidget {
  final LauncherController controller;
  const SpectrumSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return SettingBlock(
        title: l10n('音乐频谱'),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 每行四张，多出来的样式换行，避免多张挤在一行里把小样压扁。
          for (final row in _spectrumStyleRows())
            Padding(
              padding: EdgeInsets.only(bottom: Design.dz(10)),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, entry) in row.indexed) ...[
                      if (index > 0) SizedBox(width: Design.dz(11.67)),
                      Expanded(
                        child: SpectrumChoiceCard(
                          style: entry.key,
                          label: l10n(entry.value),
                          selected: c.appearance.spectrumStyle == entry.key,
                          onTap: () => c.setAppearance(
                            c.appearance.copyWith(spectrumStyle: entry.key),
                          ),
                        ),
                      ),
                    ],
                    for (var i = row.length; i < 4; i++) ...[
                      SizedBox(width: Design.dz(11.67)),
                      const Expanded(child: SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
            ),
          SizedBox(height: Design.dz(10)),
          SettingRow(
              label: l10n('全屏音乐封面背景'),
              divider: false,
              trailing: DesignSwitch(
                  key: const ValueKey('artwork-backdrop-switch'),
                  value: c.appearance.artworkBackdrop,
                  onChanged: (value) => c.setAppearance(
                      c.appearance.copyWith(artworkBackdrop: value))))
        ]));
  }
}

class AmbientLightSettingsTab extends StatefulWidget {
  final LauncherController controller;
  const AmbientLightSettingsTab({super.key, required this.controller});
  @override
  State<AmbientLightSettingsTab> createState() =>
      _AmbientLightSettingsTabState();
}

class _AmbientLightSettingsTabState extends State<AmbientLightSettingsTab> {
  @override
  void initState() {
    super.initState();
    // The capability is read when the tab opens: the vehicle service may
    // have connected after the app started.
    AmbientLightService.shared.refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ScrollEdgeFade(
        child: ListView(
            key: const PageStorageKey('ambient-settings-scroll'),
            padding: EdgeInsets.zero,
            children: [
          // 面板自己出 f13 的三块（音乐律动氛围灯 / 两列滑杆 / 分区编排），
          // 仅权限与状态诊断订阅 AmbientLightService，避免 1Hz 轮询重建 18 个滑杆。
          AmbientLightSettingsPanel(
              settings: c.ambientLight,
              service: AmbientLightService.shared,
              onChanged: c.setAmbientLight,
              onPreview: c.previewAmbientLight,
              onChangeEnd: c.finishAmbientLightChange),
        ]));
  }
}

/// 主题外观：左栏主题样式 / 主题风格 / 主题配色 / 卡片圆角，右栏底栏。
/// `#f9 .blk` 把块内边距收到 8/16/9、块间距 7。
class AppearanceSettings extends StatefulWidget {
  final LauncherController controller;
  const AppearanceSettings({super.key, required this.controller});

  /// f9 专属块内边距。
  ///
  /// 设计稿是 `padding:8px 16px 9px`、块间距 7——但那是按「没有底栏占位」的
  /// 整屏画的。实机可视高度只有 517 画布（见 `launcher_shell` 里 BottomDock
  /// 常驻），五块加起来多出 31，底部「卡片圆角」被切掉半行、右缘还挂一条
  /// 滚动条。这里把上下各收 2、块间距收 2，五块正好落在一屏里。
  static EdgeInsetsGeometry blockPadding() => EdgeInsets.fromLTRB(
      Design.dz(16), Design.dz(6), Design.dz(16), Design.dz(7));

  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  final _scroll = ScrollController();

  /// 内容真的超出一屏时才挂滚动条。
  ///
  /// 这页按设计是一屏，常驻一根细条既压卡片右缘、又暗示「下面还有东西」，
  /// 所以默认不画；只有 `maxScrollExtent > 0` 才亮出来。
  bool _overflowing = false;

  @override
  void initState() {
    super.initState();
    // 首帧的 metrics 通知不一定赶在第一次绘制前派发，补一次。
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncBar());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _syncBar() {
    if (!mounted || !_scroll.hasClients) return;
    final over = _scroll.position.maxScrollExtent > 0;
    if (over != _overflowing) setState(() => _overflowing = over);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return LayoutBuilder(builder: (context, box) {
      return ScrollEdgeFade(
          child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _syncBar();
                return false;
              },
              child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: _overflowing,
                  thickness: Design.dz(4),
                  radius: Radius.circular(Design.dz(2)),
                  child: SingleChildScrollView(
                      controller: _scroll,
                      key: const PageStorageKey('appearance-settings-scroll'),
                      padding: EdgeInsets.only(right: Design.dz(10)),
                      child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                    flex: 10,
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        spacing: Design.dz(10),
                                        children: [
                                          _ThemeStyleBlock(controller: c),
                                          _ThemeModeBlock(controller: c),
                                          _PaletteBlock(controller: c),
                                          RadiusSetting(controller: c),
                                        ])),
                                SizedBox(width: Design.dz(20)),
                                Expanded(
                                    flex: 11,
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        spacing: Design.dz(10),
                                        children: [
                                          _GlobalDockBlock(controller: c),
                                          DockMusicToolbarBlock(controller: c),
                                          DockShortcutsBlock(controller: c),
                                        ])),
                              ]))))));
    });
  }
}

/// 主题样式：液态玻璃 / 暗夜 / 零界 / 经典，及各自归属的子开关。
/// - 液态玻璃：实时玻璃效果
/// - 暗夜：流光边缘
/// - 零界：1px 分界线（圆角仍按用户存的值，画面上锁成 0）
/// - 经典：无子开关
class _ThemeStyleBlock extends StatelessWidget {
  final LauncherController controller;
  const _ThemeStyleBlock({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), c = controller, a = c.appearance;
    final styles = [
      ('blueGlass', l10n('液态玻璃')),
      ('nocturne', l10n('暗夜')),
      ('zeroEdge', l10n('零界')),
      ('classic', l10n('经典')),
    ];
    final hasSubSwitch = a.themeStyle == 'blueGlass' ||
        a.themeStyle == 'nocturne' ||
        a.themeStyle == 'zeroEdge';
    return SettingBlock(
        title: l10n('主题样式'),
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            for (final (index, style) in styles.indexed) ...[
              if (index > 0) SizedBox(width: Design.dz(9)),
              Expanded(
                  child: ChoiceButton(
                      key: ValueKey('theme-style-${style.$1}'),
                      height: 36,
                      padding: EdgeInsets.symmetric(horizontal: Design.dz(13)),
                      selected: a.themeStyle == style.$1,
                      onPressed: () {
                        final next = a.withThemeStyle(style.$1);
                        c.setAppearance(next.copyWith(
                            glass: style.$1 == 'blueGlass' ? true : a.glass,
                            radius: style.$1 == 'nocturne' && a.radius == 0
                                ? Nocturne.defaultRadius
                                : a.radius));
                      },
                      child: Text(l10n(style.$2),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: Design.dz(14)))))
            ],
          ]),
          if (hasSubSwitch) ...[
            SizedBox(height: Design.dz(8)),
            const SettingsDivider(),
            SizedBox(
              key: const ValueKey('capability-switch-row'),
              height: Design.dz(42),
              child: a.themeStyle == 'zeroEdge'
                  ? Row(children: [
                      Expanded(
                          child: Text(l10n('1px 分界线'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.dz(14.5),
                                  fontWeight: FontWeight.w500,
                                  color: s.text))),
                      SizedBox(width: Design.dz(12)),
                      DesignSwitch(
                          key: const ValueKey('zero-edge-hairline-switch'),
                          value: a.zeroEdgeHairline,
                          onChanged: (v) =>
                              c.setAppearance(a.copyWith(zeroEdgeHairline: v))),
                    ])
                  : a.themeStyle == 'nocturne'
                      ? Row(children: [
                          Expanded(
                              child: Text(l10n('流光边缘'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: Design.dz(14.5),
                                      fontWeight: FontWeight.w500,
                                      color: s.text))),
                          SizedBox(width: Design.dz(12)),
                          DesignSwitch(
                              key: const ValueKey('border-beam-switch'),
                              value: a.borderBeam,
                              onChanged: (v) =>
                                  c.setAppearance(a.copyWith(borderBeam: v))),
                        ])
                      : Row(children: [
                          Expanded(
                            child: Row(children: [
                              Expanded(
                                  child: Text(l10n('动态高光'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: Design.dz(14.5),
                                          fontWeight: FontWeight.w500,
                                          color: s.text))),
                              SizedBox(width: Design.dz(8)),
                              DesignSwitch(
                                  key: const ValueKey(
                                      'liquid-optics-motion-switch'),
                                  value: a.liquidOpticsMotion,
                                  onChanged: (v) => c.setAppearance(
                                      a.copyWith(liquidOpticsMotion: v))),
                            ]),
                          ),
                          SizedBox(width: Design.dz(20)),
                          Expanded(
                            child: Row(children: [
                              Expanded(
                                  child: Text(l10n('实时玻璃效果'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: Design.dz(14.5),
                                          fontWeight: FontWeight.w500,
                                          color: s.text))),
                              SizedBox(width: Design.dz(8)),
                              DesignSwitch(
                                  key: const ValueKey('glass-switch'),
                                  value: a.glass,
                                  onChanged: (v) =>
                                      c.setAppearance(a.copyWith(glass: v))),
                            ]),
                          ),
                        ]),
            ),
          ],
        ]));
  }
}

/// 主题风格：`.opt` 四个等宽实心选项（f9 高 42）。
class _ThemeModeBlock extends StatelessWidget {
  final LauncherController controller;
  const _ThemeModeBlock({required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller, a = c.appearance;
    final modes = [
      ('smart', Icons.auto_awesome_outlined, l10n('智能调色')),
      ('system', Icons.brightness_auto_outlined, l10n('跟随系统')),
      ('light', Icons.light_mode_outlined, l10n('浅色')),
      ('dark', Icons.dark_mode_outlined, l10n('深色')),
    ];
    final s = SurfaceStyle.of(context);
    return SettingBlock(
        title: l10n('主题风格'),
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        trailing: InkWell(
            key: const ValueKey('daynight-linkage-entry'),
            borderRadius: BorderRadius.circular(Design.dz(6)),
            onTap: () => showDayNightSheet(context, c),
            child: Padding(
                padding: EdgeInsets.symmetric(horizontal: Design.dz(4)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(l10n('日夜联动'),
                      style: TextStyle(
                          fontSize: Design.dz(12.5), color: s.tintedText)),
                  Icon(Icons.chevron_right,
                      size: Design.dz(14), color: s.tintedText),
                ]))),
        child: Row(children: [
          for (final (index, mode) in modes.indexed) ...[
            if (index > 0) SizedBox(width: Design.dz(11.67)),
            Expanded(
                child: ChoiceButton(
                    key: ValueKey('mode-${mode.$1}'),
                    // sim f9 的 `.opt` 是 47，暗夜为塞进一屏收紧到 42。
                    // 三套皮肤**必须同一高度**：换主题时这一排会跟着变高变矮，
                    // 下面的块一起上下挪，看着像换了另一套版式。统一取暗夜的
                    // 42——它是最紧的那个，另两套只会更松，不会切到内容。
                    height: Design.controlHeight,
                    onPressed: () => c.setAppearance(a.copyWith(mode: mode.$1)),
                    selected: a.mode == mode.$1,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      DesignIcon(mode.$2, size: Design.dz(19)),
                      SizedBox(width: Design.dz(9)),
                      Text(l10n(mode.$3),
                          style: TextStyle(fontSize: Design.dz(16)))
                    ])))
          ]
        ]));
  }
}

/// 主题配色：三套主题共用完全一致的鲜艳配色方案，色卡示例的质感样式与当前主题一致。
class _PaletteBlock extends StatelessWidget {
  final LauncherController controller;
  const _PaletteBlock({required this.controller});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), c = controller, a = c.appearance;
    Color swatchAccent(String id) => a.copyWith(palette: id).accent(s.dark);

    final items = <(String, String, Color)>[
      for (final p in accentPresets) (p.id, p.name, swatchAccent(p.id)),
      ('custom', l10n('自定义'), swatchAccent('custom')),
    ];
    return SettingBlock(
        title: l10n('主题配色'),
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        child: Row(children: [
          for (final (index, item) in items.indexed) ...[
            if (index > 0) SizedBox(width: Design.dz(11.67)),
            Expanded(
                child: ChoiceButton(
                    key: ValueKey(item.$1 == 'custom'
                        ? 'custom-color'
                        : 'palette-${item.$1}'),
                    kind: ChoiceKind.tinted,
                    // 同上：sim f9 的 `.pcol` 是 86，统一取暗夜的 76。
                    height: 76,
                    padding: EdgeInsets.symmetric(vertical: Design.dz(6)),
                    selected: a.palette == item.$1,
                    onPressed: () => item.$1 == 'custom'
                        ? editCustomColor(context, c)
                        : c.setAppearance(a.copyWith(palette: item.$1)),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      _PaletteDot(
                        key: ValueKey('dot-${item.$1}'),
                        id: item.$1,
                        accent: item.$3,
                        selected: a.palette == item.$1,
                      ),
                      SizedBox(height: Design.dz(8)),
                      Text(l10n(item.$2),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: Design.dz(14),
                              color: a.palette == item.$1
                                  ? s.tintedText
                                  : s.muted))
                    ])))
          ]
        ]));
  }
}

/// 「主题配色」里那颗 38×38 的示例色卡：
/// - 颜色三套主题完全统一（共用同一组鲜艳 `accent`）；
/// - 色卡质感严格匹配当前主题样式：暗夜为立体三段流光球 + 弧形高光，液态玻璃为通透光学晶面 +
///   亮白折射边，经典为干净利落的轻缎面平面色块。
class _PaletteDot extends StatelessWidget {
  final String id;
  final Color accent;
  final bool selected;
  const _PaletteDot(
      {super.key,
      required this.id,
      required this.accent,
      required this.selected});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final isCustom = id == 'custom';
    final preset = accentPresets.where((p) => p.id == id).firstOrNull;
    return ThemeColorSwatch(
      accent: s.nocturne && s.dark && preset != null ? preset.seed : accent,
      dotTop: s.dark && preset != null ? preset.dotTop : null,
      dotBottom: s.dark && preset != null ? preset.dotBottom : null,
      sweepColors: isCustom ? customDotColors(accent) : null,
    );
  }
}

/// 壁纸屏保：左栏桌面壁纸，右栏屏保模式。
class WallpaperScreensaverSettings extends StatefulWidget {
  final LauncherController controller;
  const WallpaperScreensaverSettings({super.key, required this.controller});

  @override
  State<WallpaperScreensaverSettings> createState() =>
      _WallpaperScreensaverSettingsState();
}

class _WallpaperScreensaverSettingsState
    extends State<WallpaperScreensaverSettings> {
  final _scroll = ScrollController();
  bool _overflowing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncBar());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _syncBar() {
    if (!mounted || !_scroll.hasClients) return;
    final over = _scroll.position.maxScrollExtent > 0;
    if (over != _overflowing) setState(() => _overflowing = over);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return LayoutBuilder(builder: (context, box) {
      return ScrollEdgeFade(
          child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _syncBar();
                return false;
              },
              child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: _overflowing,
                  thickness: Design.dz(4),
                  radius: Radius.circular(Design.dz(2)),
                  child: SingleChildScrollView(
                      controller: _scroll,
                      key: const PageStorageKey('wallpaper-settings-scroll'),
                      padding: EdgeInsets.only(right: Design.dz(10)),
                      child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                    flex: 10,
                                    child: WallpaperSetting(controller: c)),
                                SizedBox(width: Design.dz(20)),
                                Expanded(
                                    flex: 11,
                                    child: ScreenSaverSettingsBlock(
                                        controller: c)),
                              ]))))));
    });
  }
}

/// 桌面壁纸：收拢为点击打开壁纸库弹窗编辑，仅展示当前已选壁纸（单张、日夜双槽或轮播池）的缩略折叠列表。
class WallpaperSetting extends StatelessWidget {
  final LauncherController controller;
  const WallpaperSetting({super.key, required this.controller});

  static String _labelOf(String id, String path) {
    final preset = Appearance.presetById(id);
    if (preset != null) return preset.name;
    if (path.isNotEmpty) {
      final seg = path.split('/').where((e) => e.isNotEmpty).lastOrNull ?? '';
      final dot = seg.lastIndexOf('.');
      final clean = dot > 0 ? seg.substring(0, dot) : seg;
      if (clean.isNotEmpty) {
        return clean.length > 14 ? '${clean.substring(0, 14)}…' : clean;
      }
    }
    return '自定义图片';
  }

  static List<_SelectedWallpaperThumb> _selectedThumbs(
      Appearance a, bool dark) {
    if (a.wallpaperCarousel) {
      final pool = a.carouselWallpapers.isNotEmpty
          ? a.carouselWallpapers
          : wallpaperPresets
              .where((p) => p.id != 'gradient')
              .map((p) => p.id)
              .toList(growable: false);
      return [
        for (final entry in pool)
          Appearance.presetById(entry) != null
              ? _SelectedWallpaperThumb(
                  id: entry,
                  appearance:
                      a.copyWith(dualWallpaper: false, wallpaper: entry),
                )
              : _SelectedWallpaperThumb(
                  id: 'custom',
                  appearance: a.copyWith(
                      dualWallpaper: false,
                      wallpaper: 'custom',
                      wallpaperPath: entry),
                ),
      ];
    }
    if (a.dualWallpaper) {
      return [
        _SelectedWallpaperThumb(
          id: a.wallpaper,
          appearance: a.copyWith(dualWallpaper: false),
        ),
        _SelectedWallpaperThumb(
          id: a.nightWallpaper,
          appearance: a.copyWith(
            dualWallpaper: false,
            wallpaper: a.nightWallpaper,
            wallpaperPath: a.nightWallpaperPath,
          ),
        ),
      ];
    }
    final activeId = a.effectiveWallpaper(dark);
    final activePath = a.effectiveWallpaperPath(dark);
    return [
      _SelectedWallpaperThumb(
        id: activeId,
        appearance: a.copyWith(
          dualWallpaper: false,
          wallpaper: activeId,
          wallpaperPath: activePath,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = controller, a = c.appearance, s = SurfaceStyle.of(context);
    final thumbs = _selectedThumbs(a, s.dark);
    final activeId = a.effectiveWallpaper(s.dark);
    final activePath = a.effectiveWallpaperPath(s.dark);

    final String summaryTitle;
    String? summaryMeta;
    if (a.wallpaperCarousel) {
      summaryTitle = a.carouselWallpapers.isNotEmpty
          ? '壁纸轮播 · 已选 ${a.carouselWallpapers.length} 张'
          : '壁纸轮播 · 全部 ${thumbs.length} 张';
      final anim =
          Appearance.wallpaperTransitionLabels[a.wallpaperTransition] ??
              a.wallpaperTransition;
      summaryMeta =
          '${l10n(anim)} · ${l10n(Appearance.formatCarouselDuration(a.effectiveCarouselSeconds))}';
    } else if (a.dualWallpaper) {
      summaryTitle =
          '${_labelOf(a.wallpaper, a.wallpaperPath)} / ${_labelOf(a.nightWallpaper, a.nightWallpaperPath)}';
      summaryMeta = '日夜双槽';
    } else {
      summaryTitle = _labelOf(activeId, activePath);
    }

    final radius = BorderRadius.circular(s.controlRadius);
    return SettingBlock(
      title: '桌面壁纸',
      dense: true,
      padding: AppearanceSettings.blockPadding(),
      trailing: c.hasMinusOne
          ? DesignTextAction(
              '操作引导',
              key: const ValueKey('replay-minus-one-guide'),
              onPressed: () => c.openMinusOneGuide(),
            )
          : null,
      child: Material(
        color: s.nocturne ? s.controlSurface : s.soft,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: s.nocturne ? s.controlBorder : s.edge),
        ),
        child: InkWell(
          key: const ValueKey('wallpaper-setting-entry'),
          onTap: () => showWallpaperLibrary(context, c),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: Design.dz(12),
              vertical: Design.dz(10),
            ),
            child: Row(
              children: [
                _CollapsedWallpaperStack(
                  key: const ValueKey('wallpaper-collapsed-stack'),
                  thumbs: thumbs,
                ),
                SizedBox(width: Design.dz(14)),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n(summaryTitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: Design.dz(14),
                          fontWeight: FontWeight.w500,
                          color: s.text,
                        ),
                      ),
                      if (summaryMeta != null) ...[
                        SizedBox(height: Design.dz(4)),
                        Text(
                          l10n(summaryMeta),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: Design.dz(12),
                            color: s.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: Design.dz(8)),
                Text(
                  l10n('壁纸库'),
                  style: TextStyle(
                    fontSize: Design.dz(13),
                    color: s.tintedText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                SizedBox(width: Design.dz(2)),
                Icon(
                  Icons.chevron_right_rounded,
                  size: Design.dz(18),
                  color: s.tintedText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectedWallpaperThumb {
  final String id;
  final Appearance appearance;
  const _SelectedWallpaperThumb({required this.id, required this.appearance});
}

class _CollapsedWallpaperStack extends StatelessWidget {
  final List<_SelectedWallpaperThumb> thumbs;
  const _CollapsedWallpaperStack({super.key, required this.thumbs});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final shown = thumbs.take(4).toList(growable: false);
    final extra = thumbs.length - shown.length;
    const cardW = 112.0;
    const cardH = 63.0; // exact 16:9
    const overlapStep = 26.0;
    final totalW = cardW + (shown.length - 1) * overlapStep;
    final cardRadius = BorderRadius.circular(Design.dz(8));

    return SizedBox(
      width: totalW,
      height: cardH,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = shown.length - 1; i >= 0; i--)
            Positioned(
              left: i * overlapStep,
              top: 0,
              width: cardW,
              height: cardH,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: cardRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .32),
                      blurRadius: 8,
                      offset: const Offset(2, 2),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: cardRadius,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: cardRadius,
                      border: Border.all(
                        color: i == 0
                            ? s.accent.withValues(alpha: .72)
                            : Colors.white.withValues(alpha: .28),
                        width: i == 0 ? 1.5 : 1,
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SceneBackground(
                          key: i == 0
                              ? ValueKey('wallpaper-preview-${shown[i].id}')
                              : ValueKey('wallpaper-stack-${shown[i].id}-$i'),
                          wallpaperCacheWidth: 360,
                          animateWallpaper: false,
                          measureBrightness: false,
                          appearance: shown[i].appearance,
                          child: const SizedBox.expand(),
                        ),
                        if (Appearance.presetById(shown[i].id)?.dynamic == true)
                          Positioned(
                            left: Design.dz(4),
                            bottom: Design.dz(4),
                            child: Container(
                              key: ValueKey(
                                  'wallpaper-stack-dynamic-${shown[i].id}'),
                              width: Design.dz(18),
                              height: Design.dz(18),
                              decoration: BoxDecoration(
                                color: const Color(0xA609101C),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: .36),
                                  width: 0.8,
                                ),
                              ),
                              child: Center(
                                child: Icon(
                                  Icons.motion_photos_on_rounded,
                                  size: Design.dz(11),
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        if (i == shown.length - 1 && extra > 0)
                          Positioned(
                            right: Design.dz(4),
                            bottom: Design.dz(4),
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: Design.dz(5),
                                vertical: Design.dz(1.5),
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xCC0A111C),
                                borderRadius:
                                    BorderRadius.circular(Design.dz(999)),
                              ),
                              child: Text(
                                '+$extra',
                                style: TextStyle(
                                  fontSize: Design.dz(10.5),
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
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
    );
  }
}

/// 卡片圆角：`.sld` 细轨 + 15×26 的竖胶囊滑块，两端 0 / 48 标尺。
class RadiusSetting extends StatelessWidget {
  final LauncherController controller;
  const RadiusSetting({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller, a = c.appearance, s = SurfaceStyle.of(context);
    final locked = a.themeStyle == 'zeroEdge';
    return SettingBlock(
        title: '卡片圆角',
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        child: Row(children: [
          Text('0',
              style: TextStyle(fontSize: Design.dz(13.5), color: s.muted)),
          SizedBox(width: Design.dz(12)),
          Expanded(
              child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                      trackHeight: Design.dz(6),
                      activeTrackColor: s.accent,
                      inactiveTrackColor: designSliderInactiveTrack(s),
                      thumbColor: Colors.white,
                      overlayShape: SliderComponentShape.noOverlay,
                      thumbShape: DesignSliderThumb(s),
                      trackShape: const RoundedRectSliderTrackShape()),
                  child: Slider(
                      key: const ValueKey('radius-slider'),
                      value: locked ? 0 : a.radius,
                      min: 0,
                      max: 48,
                      divisions: 48,
                      onChanged: locked ? null : c.previewRadius,
                      onChangeEnd:
                          locked ? null : (_) => c.finishRadiusChange()))),
          SizedBox(width: Design.dz(12)),
          Text('48',
              style: TextStyle(fontSize: Design.dz(13.5), color: s.muted)),
          SizedBox(width: Design.dz(16)),
          // 设计稿只有滑杆；数字输入是本项目原有能力，收成右下角 15 号的
          // 无边框小字段，不占视觉重心。零界只把画面锁成 0，不改存下来的圆角。
          if (locked)
            SizedBox(
                width: Design.dz(120),
                child: Text(l10n('0px（零界锁定）'),
                    key: const ValueKey('radius-zero-edge-lock'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: Design.dz(13), color: s.muted)))
          else
            SizedBox(
                width: Design.dz(56),
                child: TextFormField(
                    key: ValueKey('radius-number-${a.radius.round()}'),
                    initialValue: '${a.radius.round()}',
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.right,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3)
                    ],
                    style:
                        TextStyle(fontSize: Design.dz(15), color: s.tintedText),
                    decoration: const InputDecoration(
                        isDense: true,
                        // 全局 InputDecorationTheme 是 filled + s.soft：在暗夜深色
                        // 有壁纸时 s.soft 是 70% 近黑，这个 40×30 的小字段就带了
                        // 一块比面板更深的黑底（用户 2026-11-19 截图指出）。
                        // 这一格设计上就是无框小数字，直接关掉填充。
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        suffixText: 'px',
                        contentPadding: EdgeInsets.zero),
                    onFieldSubmitted: (v) => c.setAppearance(a.copyWith(
                        radius:
                            (double.tryParse(v) ?? a.radius).clamp(0, 48)))))
        ]));
  }
}

class SettingsControllerScope extends InheritedWidget {
  final LauncherController controller;
  const SettingsControllerScope(
      {super.key, required this.controller, required super.child});
  static LauncherController of(BuildContext c) => c
      .dependOnInheritedWidgetOfExactType<SettingsControllerScope>()!
      .controller;
  @override
  bool updateShouldNotify(SettingsControllerScope old) =>
      old.controller != controller;
}

class CustomColorRow extends StatefulWidget {
  final LauncherController controller;
  const CustomColorRow({super.key, required this.controller});
  @override
  State<CustomColorRow> createState() => _CustomColorRowState();
}

class _CustomColorRowState extends State<CustomColorRow> {
  late final TextEditingController input;
  String? error;
  @override
  void initState() {
    super.initState();
    input = TextEditingController(text: widget.controller.appearance.custom);
  }

  @override
  void didUpdateWidget(CustomColorRow old) {
    super.didUpdateWidget(old);
    if (old.controller.appearance.custom != input.text &&
        !input.selection.isValid)
      input.text = widget.controller.appearance.custom;
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void apply() {
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(input.text)) {
      setState(() => error = '使用 #RRGGBB');
      return;
    }
    setState(() => error = null);
    widget.controller.setAppearance(widget.controller.appearance
        .copyWith(palette: 'custom', custom: input.text.toUpperCase()));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, s = SurfaceStyle.of(context);
    return Row(children: [
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l10n('自定义颜色'), style: TextStyle(fontSize: Design.px(22))),
        SizedBox(height: Design.px(10)),
        Text(l10n('从取色器选择，或输入 HEX 色值'),
            style: TextStyle(fontSize: Design.px(17), color: s.muted))
      ])),
      InkWell(
          key: const ValueKey('custom-color'),
          onTap: () async {
            final value = await editCustomColor(context, c);
            if (value != null) input.text = value;
          },
          child: GlassSurface(
              tone: SurfaceTone.soft,
              radius: s.radius * .61,
              padding: EdgeInsets.all(Design.px(8)),
              shadow: false,
              child: Container(
                  width: Design.px(34),
                  height: Design.px(34),
                  decoration: BoxDecoration(
                      color: Color(0xFF000000 |
                          int.parse(c.appearance.custom.substring(1),
                              radix: 16)),
                      borderRadius: BorderRadius.circular(s.radius * .29))))),
      SizedBox(width: Design.px(12)),
      SizedBox(
          width: Design.px(138),
          child: TextField(
              key: const ValueKey('hex-field'),
              controller: input,
              maxLength: 7,
              style:
                  TextStyle(fontSize: Design.px(20), fontFamily: 'monospace'),
              decoration: InputDecoration(
                  counterText: '',
                  errorText: error == null ? null : l10n(error!),
                  isDense: true),
              onSubmitted: (_) => apply())),
      TextButton(onPressed: apply, child: Text(l10n('应用')))
    ]);
  }
}

Future<String?> editCustomColor(
    BuildContext context, LauncherController c) async {
  final result = await showCustomColorPicker(context,
      title: '自定义主题色',
      initial: Color(
          0xFF000000 | int.parse(c.appearance.custom.substring(1), radix: 16)),
      presets: [
        ...accentPresets.map((item) => item.seed),
        ...standardPickerColors
      ]);
  if (result != null) {
    c.setAppearance(c.appearance.copyWith(palette: 'custom', custom: result));
  }
  return result;
}

class PageMotionSettings extends StatelessWidget {
  final LauncherController controller;
  const PageMotionSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return ScrollEdgeFade(
        child: SingleChildScrollView(
            key: const PageStorageKey('motion-settings-scroll'),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // sim f12 · 桌面翻屏：五张 fxcard 一行排开（flex:1，等高）。
                  SettingBlock(
                      title: '桌面翻屏',
                      child: IntrinsicHeight(
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                            for (final (index, option)
                                in pageEffects.indexed) ...[
                              if (index > 0) SizedBox(width: Design.dz(11.67)),
                              Expanded(
                                  child: SettingsChoiceCard(
                                      key: ValueKey('transition-${option.id}'),
                                      title: l10n(option.name),
                                      detail: option.detail,
                                      selected: c.appearance.pageTransition ==
                                          option.id,
                                      onTap: () => c.setAppearance(c.appearance
                                          .copyWith(pageTransition: option.id)),
                                      preview:
                                          PageEffectPreview(effect: option.id)))
                            ]
                          ]))),
                  SizedBox(height: Design.dz(11.67)),
                  SpectrumSettings(controller: c),
                ])));
  }
}
