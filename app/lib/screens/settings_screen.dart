import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../controller/launcher_controller.dart';
import '../model/appearance.dart';
import '../model/minus_one_layout.dart';
import '../model/page_motion.dart';
import '../model/vehicle_data.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../widgets/glass_surface.dart';
import '../widgets/liquid_press.dart';
import '../widgets/liquid_material.dart';
import '../widgets/desktop.dart';
import '../widgets/bottom_dock.dart';
import '../widgets/embedded_navigation.dart';
import '../widgets/scene_background.dart';
import '../widgets/uni_icon.dart';
import '../widgets/launcher_dialog.dart';
import '../widgets/system_settings.dart';
import '../widgets/setting_block.dart';
import '../widgets/dock_size_settings.dart';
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
import '../widgets/shortcut_grid_picker.dart';
import '../platform/ambient_light.dart';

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
        'dock' => DockSettings(controller: c),
        'connections' => const ConnectionSettings(),
        'motion' => PageMotionSettings(controller: c),
        'ambient' => AmbientLightSettingsTab(controller: c),
        'cluster' => const ClusterLyricsSettingsTab(),
        'memory' => VehicleMemorySettings(controller: c),
        'cleaner' => CleanerPanel(controller: c),
        'system' => SystemSettingsPanel(controller: c),
        'about' => update == null
            ? const Center(child: Text('更新服务暂不可用'))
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
    final c = SettingsControllerScope.of(context), s = SurfaceStyle.of(context);
    return Row(children: [
      DesignCircleButton(
          key: const ValueKey('settings-back'),
          icon: Icons.arrow_back_ios_new,
          label: '返回桌面',
          onTap: c.home,
          size: Design.dz(53.33),
          iconSize: Design.dz(24),
          iconColor: s.nocturne ? s.text.withValues(alpha: .8) : s.text),
      SizedBox(width: Design.dz(20)),
      Flexible(
        child: WallpaperInk(
          appearance: c.appearance,
          child: Text('桌面设置',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: Design.dz(30),
                  height: 1.15,
                  fontWeight: FontWeight.w500,
                  letterSpacing: Design.dz(-.3))),
        ),
      ),
      const Spacer()
    ]);
  }
}

/// 左导航：sim `.ss-nav`（271.67 宽、25 圆角、11.67 内边距、8.33 行距）。
class _SettingsNav extends StatelessWidget {
  const _SettingsNav();
  @override
  Widget build(BuildContext context) {
    final c = SettingsControllerScope.of(context), s = SurfaceStyle.of(context);
    const tabs = [
      ('appearance', Icons.palette_outlined, '外观与壁纸'),
      ('dock', Icons.dashboard_outlined, '应用与底栏'),
      ('connections', Icons.route_outlined, '导航与媒体'),
      ('motion', Icons.animation_outlined, '动画与频谱'),
      ('ambient', Icons.light_outlined, '氛围灯'),
      ('cluster', Icons.connected_tv_outlined, '仪表投屏'),
      ('memory', Icons.tune_outlined, '记忆配置'),
      ('cleaner', Icons.cleaning_services_outlined, '垃圾清理'),
      ('system', Icons.settings_suggest_outlined, '系统与调试'),
      ('about', Icons.info_outline, '关于与更新'),
    ];
    final list = SingleChildScrollView(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 左导航在 `SettingsScreen` 里是 `const SizedBox(child: _SettingsNav())`：
      // 那块 SizedBox 是编译期常量，父级重建时 element 直接命中「同一个
      // widget」的短路，整棵子树根本不进 build。而 Scope 的
      // updateShouldNotify 只比 controller 引用，永远不会变——结果就是
      // 点别的分类时正文换了、左边高亮一直钉在第一项上。
      // 这里自己订阅一次 controller，重建与父级是否短路无关。
      ListenableBuilder(
          listenable: c,
          builder: (context, _) =>
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (index, tab) in tabs.indexed) ...[
                  if (index != 0) SizedBox(height: Design.dz(8.33)),
                  ChoiceButton(
                      key: ValueKey('tab-${tab.$1}'),
                      kind: ChoiceKind.nav,
                      height: 46.67,
                      radius: 14,
                      selected: c.settingsTab == tab.$1,
                      padding:
                          EdgeInsets.symmetric(horizontal: Design.dz(13.33)),
                      alignment: Alignment.centerLeft,
                      onPressed: () => c.tab(tab.$1),
                      child: Row(children: [
                        DesignIcon(tab.$2, size: Design.dz(20)),
                        SizedBox(width: Design.dz(11.67)),
                        Expanded(
                            child: Text(tab.$3,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                // 颜色取自 ChoiceButton 的同一套规则，不再各写一份。
                                style: TextStyle(
                                    fontSize: Design.dz(16),
                                    color: ChoiceButton.foregroundOf(
                                        s,
                                        ChoiceKind.nav,
                                        c.settingsTab == tab.$1))))
                      ]))
                ]
              ]))
    ]));
    final pad = EdgeInsets.all(Design.dz(11.67));
    if (!s.nocturne) {
      return GlassSurface(padding: pad, child: list);
    }
    return DecoratedBox(
        decoration: BoxDecoration(
            color:
                s.wallpaperBacked ? s.surface : s.text.withValues(alpha: .035),
            borderRadius: BorderRadius.circular(s.radius),
            border: Border.all(color: s.text.withValues(alpha: .08))),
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
            border: Border.all(color: s.text.withValues(alpha: .08))),
        child: Padding(padding: pad, child: keyedChild));
  }
}

/// sim f10 · 应用与底栏。
///
/// 两栏：左边是「底栏长什么样」（样式 / 图标大小 / 音乐工具条），右边是
/// 「底栏接管了什么」（全局底栏、开机与 HOME 键）。以前是一列往下排，加了开机
/// 自启与 HOME 键两块之后要滚动才能看全；两栏 + 收紧块内留白后一屏放得下。
class DockSettings extends StatelessWidget {
  final LauncherController controller;
  const DockSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // sim f10 · 底栏样式：ops 限宽 420，两个 47 高的实心选项。
        SettingBlock(
            title: '底栏样式',
            dense: true,
            child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                    width: Design.dz(420),
                    child: Builder(builder: (context) {
                      final a = c.appearance;
                      return Row(children: [
                        for (final (index, layout) in [
                          ('floating', '悬浮'),
                          ('full', '铺满'),
                          ('transparent', '透明')
                        ].indexed) ...[
                          if (index > 0) SizedBox(width: Design.dz(11.67)),
                          Expanded(
                              child: ChoiceButton(
                                  key: ValueKey('dock-layout-${layout.$1}'),
                                  height: Design.controlHeight,
                                  selected: layout.$1 == 'transparent'
                                      ? a.dockTransparent
                                      : !a.dockTransparent && a.dockLayout == layout.$1,
                                  onPressed: () => c.setAppearance(a.copyWith(
                                      dockTransparent: layout.$1 == 'transparent',
                                      dockLayout: layout.$1 == 'transparent' ? null : layout.$1)),
                                  child: Text(layout.$2,
                                      style:
                                          TextStyle(fontSize: Design.dz(16)))))
                        ]
                      ]);
                    })))),
        SizedBox(height: Design.dz(11.67)),
        DockSizeSettings(controller: c),
        SizedBox(height: Design.dz(11.67)),
        _musicToolbarBlock(context, c),
        SizedBox(height: Design.dz(11.67)),
        _uiSoundBlock(context, c),
        SizedBox(height: Design.dz(11.67)),
        Expanded(child: SystemDefaultHomeBlock(controller: c)),
      ],
    );
    final rightColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DockRuntimeSettings(controller: c),
        SizedBox(height: Design.dz(11.67)),
        // 右栏比左栏矮，让它吃掉剩下的高度，两栏的下沿才会齐在一条线上——
        // 之前右栏短一截，看着像右边漏了一块。
        // SizedBox.expand 不能省：SettingBlock 内部是 mainAxisSize.min 的
        // Column，拿到松约束就只报内容高度，Expanded 给的那截会变成下沿缺口。
        Expanded(
            child: SizedBox.expand(child: BootAndHomeSettings(controller: c))),
      ],
    );
    return SingleChildScrollView(
        key: const PageStorageKey('dock-settings-scroll'),
        padding: EdgeInsets.zero,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 25, child: leftColumn),
            SizedBox(width: Design.dz(12)),
            Expanded(flex: 27, child: rightColumn),
          ]),
        ));
  }

  /// 交互反馈：目前只有按键点击音一颗，默认开。
  ///
  /// 这颗开关管的是全应用的点击音（Dart 侧统一落到 `SystemSound.play`）。
  /// 原生把它翻成窗口的 `setSoundEffectsEnabled`，主窗口、底栏、面板各设一次，
  /// 41 处 `InkWell` 和 16 处 `tapFeedback` 都不用改。
  Widget _uiSoundBlock(BuildContext context, LauncherController c) {
    return ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: c.native,
        builder: (context, native, _) {
          final raw = native['integrationPreferences'];
          final prefs = raw is Map
              ? Map<String, dynamic>.from(raw)
              : const <String, dynamic>{};
          return SettingBlock(
              title: '交互反馈',
              dense: true,
              child: SettingRow(
                  label: '按键点击音',
                  height: 48,
                  divider: false,
                  trailing: DesignSwitch(
                      key: const ValueKey('ui-sound'),
                      value: prefs['uiSoundEnabled'] != false,
                      onChanged: (value) =>
                          c.command('ui-sound', enabled: value))));
        });
  }

  /// 底部音乐工具条：歌词开关 + 频谱区开关 + 进度条流体效果 + 独立底栏快捷应用。
  /// 两行双列紧凑排布，保证「应用与底栏」整页无需滚动即可一屏看完。
  Widget _musicToolbarBlock(BuildContext context, LauncherController c) {
    final a = c.appearance;
    final s = SurfaceStyle.of(context);
    final nocturne = s.nocturne;
    Widget pairDivider() => Container(
        width: 1,
        height: Design.dz(22),
        margin: EdgeInsets.symmetric(horizontal: Design.dz(14)),
        color: s.edge.withValues(alpha: .6));
    return SettingBlock(
        title: '底部音乐工具条',
        dense: true,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: Design.dz(46),
            child: Row(children: [
              Expanded(
                child: Row(children: [
                  Expanded(
                    child: Text('底栏歌词',
                        style: TextStyle(
                            fontSize: Design.dz(15.5),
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
                    child: Text('底栏频谱',
                        style: TextStyle(
                            fontSize: Design.dz(15.5),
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
          Divider(height: 1, thickness: 1, color: s.edge.withValues(alpha: .5)),
          SizedBox(
            height: Design.dz(46),
            child: Row(children: [
              Expanded(
                child: Row(children: [
                  Expanded(
                    child: Text('进度条烟雾流体',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.dz(15.5),
                            fontWeight: FontWeight.w500,
                            color: nocturne ? s.text : s.muted)),
                  ),
                  DesignSwitch(
                      key: const ValueKey('dock-music-fluid-switch'),
                      value: nocturne && a.dockMusicFluid,
                      onChanged: nocturne
                          ? (value) =>
                              c.setAppearance(a.copyWith(dockMusicFluid: value))
                          : null),
                ]),
              ),
              pairDivider(),
              Expanded(
                child: Row(children: [
                  Expanded(
                    child: Text(
                        '快捷应用 (${a.dockShortcutApps.length}/${Appearance.maxDockShortcuts})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: Design.dz(15.5),
                            fontWeight: FontWeight.w500,
                            color: s.text)),
                  ),
                  DesignSmallAction(
                    '管理',
                    key: const ValueKey('dock-shortcuts-settings-manage'),
                    onPressed: () => showDockShortcutPicker(context, c),
                  ),
                ]),
              ),
            ]),
          ),
        ]));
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
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: controller.native,
        builder: (context, native, _) {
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
              const {
                'package': 'xyz.i4o.uni.launcher',
                'label': 'UNI 桌面',
                'isUni': true
              },
              const {
                'package': 'ecarx.launcher3',
                'label': '原车系统桌面',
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
              title: '开机与 HOME 键',
              dense: true,
              trailing: DesignTextAction('双击最近任务',
                  key: const ValueKey('home-double-tap-entry'),
                  onPressed: () => showHomeDoubleTapSheet(context, c)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingRow(
                      key: const ValueKey('boot-autostart'),
                      label: '开机自启动 UNI 桌面',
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
                          final defaultHome = c.appearance.defaultHomePage;
                          return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(children: [
                                  Text('默认主屏',
                                      style: TextStyle(
                                          fontSize: Design.dz(13.5),
                                          color: s.muted)),
                                  SizedBox(width: Design.dz(12)),
                                  Expanded(
                                      child: Wrap(
                                          spacing: Design.dz(8),
                                          runSpacing: Design.dz(8),
                                          children: [
                                        for (final (id, label) in [
                                          if (c.hasMinusOne)
                                            ('minusOne', '负一屏'),
                                          for (var i = 0; i < c.pageCount; i++)
                                            (
                                              Appearance.defaultHomePageId(i),
                                              '第 ${i + 1} 页'
                                            ),
                                        ])
                                          ChoiceButton(
                                              key: ValueKey(
                                                  'dock-default-home-$id'),
                                              kind: ChoiceKind.filled,
                                              height: 36,
                                              radius: 10,
                                              shrink: true,
                                              selected: defaultHome == id,
                                              onPressed: () =>
                                                  c.setDefaultHomePage(id),
                                              child: Text(label,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                      fontSize:
                                                          Design.dz(13)))),
                                      ])),
                                ]),
                                SizedBox(height: Design.dz(10)),
                                Text('开机进入',
                                    style: TextStyle(
                                        fontSize: Design.dz(13.5),
                                        color: s.muted)),
                                SizedBox(height: Design.dz(9)),
                                Wrap(
                                    spacing: Design.dz(9),
                                    runSpacing: Design.dz(9),
                                    children: [
                                      for (final (label, value, keyName) in [
                                        (
                                          '上次停留',
                                          Appearance.bootPageLast,
                                          'boot-page-last'
                                        ),
                                        (
                                          '默认主屏',
                                          Appearance.bootPageDefault,
                                          'boot-page-default'
                                        ),
                                        if (c.hasMinusOne)
                                          (
                                            '负一屏',
                                            Appearance.bootPageMinusOne,
                                            'boot-page-minus-1'
                                          ),
                                        for (var i = 0; i < c.pageCount; i++)
                                          ('第 ${i + 1} 页', i, 'boot-page-$i'),
                                      ])
                                        ChoiceButton(
                                            key: ValueKey(keyName),
                                            kind: ChoiceKind.filled,
                                            height: 40,
                                            radius: 11,
                                            shrink: true,
                                            selected: bootPage == value,
                                            onPressed: () =>
                                                c.setBootPage(value),
                                            child: Text(label,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize:
                                                        Design.dz(13.5)))),
                                    ]),
                              ]);
                        }),
                    SizedBox(height: Design.dz(11)),
                    Text('实体 HOME 键打开的桌面',
                        style: TextStyle(
                            fontSize: Design.dz(13.5), color: s.muted)),
                    SizedBox(height: Design.dz(9)),
                    Wrap(
                        spacing: Design.dz(9),
                        runSpacing: Design.dz(9),
                        children: [
                          for (final app in homeApps)
                            ChoiceButton(
                                key: ValueKey('home-target-${targetOf(app)}'),
                                kind: ChoiceKind.filled,
                                height: 40,
                                radius: 11,
                                shrink: true,
                                selected: selectedOf(app),
                                onPressed: () =>
                                    c.setHomeKeyTarget(targetOf(app)),
                                child: Text('${app['label']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        TextStyle(fontSize: Design.dz(13.5)))),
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
        title: '系统默认桌面',
        dense: true,
        child: Align(
            alignment: Alignment.centerLeft,
            child: DesignSmallAction('打开系统设置',
                key: const ValueKey('open-home-settings-button'),
                icon: Icons.settings_outlined,
                onPressed: controller.openHomeSettings)),
      );
}

class ConnectionSettings extends StatelessWidget {
  const ConnectionSettings({super.key});
  @override
  Widget build(BuildContext context) => NativeSliceBuilder(
      valueListenable: SettingsControllerScope.of(context).native,
      select: (native) => native,
      builder: (context, native) => IntegrationSettings(
          controller: SettingsControllerScope.of(context), native: native));
}

class SpectrumSettings extends StatelessWidget {
  final LauncherController controller;
  const SpectrumSettings({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return SettingBlock(
        title: '音乐频谱',
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // sim f12 · 音乐频谱：四张 spcard 一行排开（flex:1）。
          IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                for (final (index, entry)
                    in spectrumStyleLabels.entries.toList().indexed) ...[
                  if (index > 0) SizedBox(width: Design.dz(11.67)),
                  Expanded(
                      child: SpectrumChoiceCard(
                          style: entry.key,
                          label: entry.value,
                          selected: c.appearance.spectrumStyle == entry.key,
                          onTap: () => c.setAppearance(
                              c.appearance.copyWith(spectrumStyle: entry.key))))
                ]
              ])),
          SizedBox(height: Design.dz(10)),
          SettingRow(
              label: '音乐进度动态背景',
              trailing: DesignSwitch(
                  key: const ValueKey('dock-music-progress-switch'),
                  value: c.appearance.dockMusicProgressBackground,
                  onChanged: (value) => c.setAppearance(c.appearance
                      .copyWith(dockMusicProgressBackground: value)))),
          SettingRow(
              label: '全屏音乐封面背景',
              divider: false,
              trailing: DesignSwitch(
                  key: const ValueKey('artwork-backdrop-switch'),
                  value: c.appearance.artworkBackdrop,
                  onChanged: (value) => c.setAppearance(c.appearance
                      .copyWith(artworkBackdrop: value))))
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
    return ListenableBuilder(
        listenable: AmbientLightService.shared,
        builder: (context, _) => ListView(
                key: const PageStorageKey('ambient-settings-scroll'),
                padding: EdgeInsets.zero,
                children: [
                  // 面板自己出 f13 的三块（音乐律动氛围灯 / 两列滑杆 / 分区编排）。
                  AmbientLightSettingsPanel(
                      settings: c.ambientLight,
                      service: AmbientLightService.shared,
                      onChanged: c.setAmbientLight),
                ]));
  }
}

/// sim f9：左栏五组（主题样式 / 主题风格 / 主题配色 / 桌面壁纸 / 卡片圆角），
/// 右栏 516.67 宽的实时预览。`#f9 .blk` 把块内边距收到 8/16/9、块间距 7。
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
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: LayoutBuilder(builder: (context, box) {
        // 五块加起来比可视高度短一点点（约 8 画布）。原来那点空隙全落在底部：
        // 上沿离边线 25 画布、下沿 33，而右栏「返回桌面查看」由 Spacer 推到
        // 底，又比左栏下沿低 8——三处互不齐。
        //
        // 这里给整列「至少一屏」的高度、余量由 spaceBetween 均分到块间距，
        // 于是上下留白都是 25，左栏下沿与右栏按钮下沿落在同一条线上。
        //
        // 用 `ConstrainedBox(minHeight)` + 滚动视图，而不是 `IntrinsicHeight`
        // 把列缩到内容高：壁纸那块内部有 `LayoutBuilder`（按可用宽反算缩略图
        // 宽度），整页求 intrinsic 会直接抛异常。
        //
        // 也不能像以前那样直接给死 `SizedBox(height: box.maxHeight)`：车机原生
        // 状态栏和本页顶栏同时出现时，可视高度被啃掉一截，五块放不下，底部
        // 「卡片圆角」就整块超出边界被裁掉（用户 2026-11-19 截图）。现在内容
        // 超过一屏就滚动，够一屏时仍是原来那套 spaceBetween 的一屏版式。
        return NotificationListener<ScrollMetricsNotification>(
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
                    // 溢出时给滚动条让出右缘，免得它压在卡片描边上。
                    padding: EdgeInsets.only(
                        right: _overflowing ? Design.dz(10) : 0),
                    child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box.maxHeight),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            spacing: Design.dz(5),
                            children: [
                              _ThemeStyleBlock(controller: c),
                              _ThemeModeBlock(controller: c),
                              _PaletteBlock(controller: c),
                              WallpaperSetting(controller: c),
                              RadiusSetting(controller: c),
                            ])))));
      })),
      SizedBox(width: Design.dz(20)),
      SizedBox(width: Design.dz(516.67), child: const DesktopPreview()),
    ]);
  }
}

/// 主题样式：`.tcar` 横排材质卡（36 高、11 圆角、左边一块 24×17 色板、
/// 选中挂 14 的圆勾），末尾是 86 宽的虚线「更多」。
///
/// 色板**不再画**：三套材质的色板都是 #101820→#04060A 这一档的近黑色块，
/// 摆在纯黑卡片上就是三颗看不出内容的小方块，反而像渲染出错。文字 + 选中
/// 勾已经足够表达「选的是哪套」。
class _ThemeStyleBlock extends StatelessWidget {
  final LauncherController controller;
  const _ThemeStyleBlock({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context), c = controller, a = c.appearance;
    const styles = [
      ('blueGlass', '液态玻璃'),
      ('nocturne', '暗夜'),
      ('classic', '经典'),
    ];
    return SettingBlock(
        title: '主题样式',
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        child: Column(children: [
          Row(children: [
            for (final (index, style) in styles.indexed) ...[
              if (index > 0) SizedBox(width: Design.dz(9)),
              Expanded(
                  child: ChoiceButton(
                      key: ValueKey('theme-style-${style.$1}'),
                      kind: ChoiceKind.tinted,
                      height: 36,
                      radius: 11,
                      padding: EdgeInsets.symmetric(horizontal: Design.dz(13)),
                      selected: a.themeStyle == style.$1,
                      selectedBorder: s.accent.withValues(alpha: .7),
                      selectedFill: s.accent.withValues(alpha: .1),
                      fill: s.text.withValues(alpha: .05),
                      border: s.text.withValues(alpha: .16),
                      onPressed: () => c.setAppearance(a.copyWith(
                          themeStyle: style.$1,
                          glass: style.$1 == 'blueGlass' ? true : a.glass,
                          radius: style.$1 == 'nocturne' && a.radius == 0
                              ? Nocturne.defaultRadius
                              : a.radius)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Text(style.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: Design.dz(14)))),
                        if (a.themeStyle == style.$1) ...[
                          SizedBox(width: Design.dz(6)),
                          Container(
                              width: Design.dz(14),
                              height: Design.dz(14),
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: s.accent.withValues(alpha: .9)),
                              child: Icon(Icons.check,
                                  size: Design.dz(10), color: s.accentText))
                        ]
                      ])))
            ],
            SizedBox(width: Design.dz(9)),
            const SizedBox(width: 86, child: _MoreStylesCard())
          ]),
          // 「流光边缘」不在这一栏了：它和「实时玻璃效果」争同一个开关位，
          // 现在统一由右栏按当前皮肤决定显示哪一个（暗夜 → 流光边缘，
          // 液态玻璃/经典 → 实时玻璃效果）。
        ]));
  }
}

/// `.tadd`：设计稿的虚线「更多」入口。Flutter 没有虚线描边，这里用实线
/// 弱描边代替（唯一一处有意为之的差异，见计划书）。
class _MoreStylesCard extends StatelessWidget {
  const _MoreStylesCard();
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final color = s.muted;
    final radius = BorderRadius.circular(s.controlRadius);
    final inner = Material(
        color: Colors.transparent,
        child: InkWell(
            borderRadius: radius,
            onTap: () => showLauncherToast(context, '更多外观样式随固件更新提供'),
            child: SizedBox(
                height: Design.dz(36),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add, size: Design.dz(15), color: color),
                      SizedBox(width: Design.dz(6)),
                      Text('更多',
                          style:
                              TextStyle(fontSize: Design.dz(13), color: color))
                    ]))));
    return LiquidPress(
        child: s.liquidGlass
            ? LiquidMaterial(radius: radius, shadow: false, child: inner)
            : DecoratedBox(
                decoration: BoxDecoration(
                    borderRadius: radius,
                    color: s.nocturne ? s.text.withValues(alpha: .02) : s.soft,
                    border: Border.all(
                        color: s.nocturne
                            ? s.text.withValues(alpha: .2)
                            : s.edge)),
                child: inner));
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
      ('smart', Icons.auto_awesome_outlined, '智能调色'),
      ('system', Icons.brightness_auto_outlined, '跟随系统'),
      ('light', Icons.light_mode_outlined, '浅色'),
      ('dark', Icons.dark_mode_outlined, '深色'),
    ];
    final s = SurfaceStyle.of(context);
    return SettingBlock(
        title: '主题风格',
        dense: true,
        padding: AppearanceSettings.blockPadding(),
        trailing: InkWell(
            key: const ValueKey('daynight-linkage-entry'),
            borderRadius: BorderRadius.circular(Design.dz(6)),
            onTap: () => showDayNightSheet(context, c),
            child: Padding(
                padding: EdgeInsets.symmetric(horizontal: Design.dz(4)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('日夜联动',
                      style: TextStyle(
                          fontSize: Design.dz(12.5), color: s.accent)),
                  Icon(Icons.chevron_right,
                      size: Design.dz(14), color: s.accent),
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
                      Text(mode.$3, style: TextStyle(fontSize: Design.dz(16)))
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
    Color swatchAccent(String id) =>
        a.copyWith(palette: id).accent(s.dark);

    final items = <(String, String, Color)>[
      for (final p in accentPresets) (p.id, p.name, swatchAccent(p.id)),
      ('custom', '自定义', swatchAccent('custom')),
    ];
    return SettingBlock(
        title: '主题配色',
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
                    radius: 14,
                    padding: EdgeInsets.symmetric(vertical: Design.dz(6)),
                    selected: a.palette == item.$1,
                    selectedBorder: s.accent.withValues(alpha: .85),
                    selectedFill: s.accent.withValues(alpha: .05),
                    border: s.text.withValues(alpha: .1),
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
                      Text(item.$2,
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
    final size = Design.dz(38);
    final corner = s.nocturne
        ? Design.dz(13)
        : (s.controlRadius * .72).clamp(0.0, Design.dz(13));
    final radius = BorderRadius.circular(corner);
    final checkColor = s.accentText;

    final BoxDecoration deco;
    if (s.nocturne) {
      final preset = accentPresets.where((p) => p.id == id).firstOrNull;
      final top = s.dark && preset != null
          ? preset.dotTop
          : Color.lerp(accent, Colors.white, .24)!;
      final mid = s.dark && preset != null ? preset.seed : accent;
      final bottom = s.dark && preset != null
          ? preset.dotBottom
          : Color.lerp(accent, Colors.black, .20)!;
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: s.text.withValues(alpha: .14)),
          boxShadow: [
            BoxShadow(
                color: accent.withValues(alpha: s.dark ? .38 : .24),
                offset: Offset(0, Design.dz(5)),
                blurRadius: Design.dz(14),
                spreadRadius: -Design.dz(4))
          ],
          gradient: isCustom
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: customDotColors(accent))
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .55, 1],
                  colors: [top, mid, bottom]));
    } else if (s.liquidGlass) {
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(
              color: Colors.white.withValues(alpha: s.dark ? .46 : .78),
              width: 1.2),
          boxShadow: [
            BoxShadow(
                color: accent.withValues(alpha: s.dark ? .34 : .24),
                offset: Offset(0, Design.dz(4)),
                blurRadius: Design.dz(11),
                spreadRadius: -Design.dz(3))
          ],
          gradient: isCustom
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: customDotColors(accent))
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(accent, Colors.white, .28)!
                        .withValues(alpha: .94),
                    accent.withValues(alpha: .86),
                  ]));
    } else {
      deco = BoxDecoration(
          borderRadius: radius,
          border: Border.all(
              color: s.dark
                  ? Colors.white.withValues(alpha: .18)
                  : Colors.black.withValues(alpha: .10)),
          gradient: isCustom
              ? SweepGradient(
                  transform: const GradientRotation(120 * math.pi / 180),
                  colors: customDotColors(accent))
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(accent, Colors.white, .18)!,
                    accent,
                  ]));
    }

    return Container(
      width: size,
      height: size,
      decoration: deco,
      child: ClipRRect(
          borderRadius: radius,
          child: Stack(children: [
            if (s.nocturne)
              Positioned(
                  left: Design.dz(3),
                  right: Design.dz(3),
                  top: Design.dz(2),
                  height: size * .45,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.vertical(
                              top: Radius.circular(Design.dz(12)),
                              bottom: Radius.circular(Design.dz(10))),
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: .32),
                                Colors.white.withValues(alpha: 0)
                              ]))))
            else if (s.liquidGlass)
              Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: size * .34,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: .24),
                                Colors.white.withValues(alpha: 0)
                              ])))),
            if (selected)
              Center(
                  child: Icon(Icons.check_rounded,
                      size: Design.dz(19), color: checkColor))
          ])),
    );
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
                  appearance: a.copyWith(dualWallpaper: false, wallpaper: entry),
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
      final anim = Appearance.wallpaperTransitionLabels[a.wallpaperTransition] ??
          a.wallpaperTransition;
      summaryMeta =
          '$anim · ${Appearance.formatCarouselDuration(a.effectiveCarouselSeconds)}';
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
      child: Material(
        color: s.nocturne ? s.text.withValues(alpha: .035) : s.soft,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
              color: s.nocturne ? s.text.withValues(alpha: .10) : s.edge),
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
                        summaryTitle,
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
                          summaryMeta,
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
                  '壁纸库',
                  style: TextStyle(
                    fontSize: Design.dz(13),
                    color: s.accent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                SizedBox(width: Design.dz(2)),
                Icon(
                  Icons.chevron_right_rounded,
                  size: Design.dz(18),
                  color: s.accent,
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
                              : ValueKey(
                                  'wallpaper-stack-${shown[i].id}-$i'),
                          wallpaperCacheWidth: 360,
                          animateWallpaper: false,
                          appearance: shown[i].appearance,
                          child: const SizedBox.expand(),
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

/// 卡片圆角：`.sld` 细轨 + 15×26 的竖胶囊滑块，两端 0 / 40 标尺。
class RadiusSetting extends StatelessWidget {
  final LauncherController controller;
  const RadiusSetting({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    final c = controller, a = c.appearance, s = SurfaceStyle.of(context);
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
                      value: a.radius,
                      min: 0,
                      max: 40,
                      divisions: 40,
                      onChanged: c.previewRadius,
                      onChangeEnd: (_) => c.finishRadiusChange()))),
          SizedBox(width: Design.dz(12)),
          Text('40',
              style: TextStyle(fontSize: Design.dz(13.5), color: s.muted)),
          SizedBox(width: Design.dz(16)),
          // 设计稿只有滑杆；数字输入是本项目原有能力，收成右下角 15 号的
          // 无边框小字段，不占视觉重心。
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
                  style: TextStyle(fontSize: Design.dz(15), color: s.accent),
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
                      radius: (double.tryParse(v) ?? a.radius).clamp(0, 40)))))
        ]));
  }
}

/// sim f9 右栏：实时预览 / 主题色说明 / 玻璃质感 / 返回桌面查看。
///
/// 预览框里放的是**真桌面**（顶栏 + 桌面 + 底栏），和源码同一条路径：
/// 1600×900 画布整体等比缩进 16:9 的框，`Theme` 换成按当前 `appearance`
/// 推出的预览主题，`EmbeddedContentPolicy(enabled: false)` 掐掉会启动第二份
/// 地图的原生嵌入，`IgnorePointer` 让它只读。主题样式 / 明暗 / 配色 / 圆角 /
/// 壁纸 / 毛玻璃任何一项一动，这里同一帧就跟着变，不用另写同步逻辑。
class DesktopPreview extends StatelessWidget {
  const DesktopPreview({super.key});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context),
        c = SettingsControllerScope.of(context),
        a = c.appearance;
    final palette = a.palette == 'custom'
        ? '自定义'
        : accentPresets
            .firstWhere((p) => p.id == a.palette,
                orElse: () => accentPresets.first)
            .name;
    // 上半部分（说明 + 预览 + 开关）放进可滚区，底部按钮固定贴底。
    //
    // 原来是整列加一个 `Spacer` 把按钮推到底；高度被车机原生状态栏啃掉一截
    // 时，这一列自己先溢出 45（用户 2026-11-19 的矮屏场景）。改用
    // 「Expanded + 滚动」后，够一屏时版式与 Spacer 完全一致（内容顶部对齐、
    // 按钮贴底），不够时上半部分能滚，按钮永远点得到。
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
          child: SingleChildScrollView(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _aboveButton(s, c, a, palette)))),
      SizedBox(height: Design.dz(12)),
      LiquidPress(
          child: SizedBox(
              height: Design.dz(50),
              child: Builder(builder: (context) {
                final fg = s.liquidGlass ? s.tintedText : s.accent;
                final button = OutlinedButton(
                    key: const ValueKey('back-to-desktop'),
                    onPressed: c.home,
                    style: s.selectionStyle(false).copyWith(
                        foregroundColor: WidgetStatePropertyAll(fg),
                        backgroundColor: s.liquidGlass
                            ? const WidgetStatePropertyAll(Colors.transparent)
                            : s.nocturne
                                ? WidgetStatePropertyAll(
                                    s.text.withValues(alpha: .05))
                                : null,
                        side: s.liquidGlass
                            ? const WidgetStatePropertyAll(BorderSide.none)
                            : s.nocturne
                                ? WidgetStatePropertyAll(BorderSide(
                                    color: s.text.withValues(alpha: .12)))
                                : null),
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.home_outlined, size: Design.dz(18)),
                          SizedBox(width: Design.dz(9)),
                          Text('返回桌面查看',
                              style: TextStyle(fontSize: Design.dz(16)))
                        ]));
                return s.liquidGlass
                    ? LiquidMaterial(
                        radius: BorderRadius.circular(s.controlRadius),
                        shadow: false,
                        child: button)
                    : button;
              })))
    ]);
  }

  /// 按钮以上的那几段。拆出来是为了让它们整块能滚。
  List<Widget> _aboveButton(
          SurfaceStyle s, LauncherController c, Appearance a, String palette) =>
      [
        Row(children: [
          Text('实时预览',
              style: TextStyle(
                  fontSize: Design.dz(21.67), fontWeight: FontWeight.w500)),
          const Spacer(),
          Text('${s.dark ? '深色' : '浅色'} · $palette',
              style: TextStyle(fontSize: Design.dz(15), color: s.muted))
        ]),
        SizedBox(height: Design.dz(18.33)),
        _LiveDesktopPreview(controller: c),
        SizedBox(height: Design.dz(16.67)),
        Row(children: [
          Container(
              width: Design.dz(43.33),
              height: Design.dz(43.33),
              decoration: BoxDecoration(
                  gradient: s.liquidGlass
                      ? LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color.lerp(s.accent, Colors.white, .28)!
                                .withValues(alpha: .94),
                            s.accent.withValues(alpha: .86),
                          ])
                      : s.nocturne
                          ? s.accentFill
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color.lerp(s.accent, Colors.white, .18)!,
                                s.accent,
                              ]),
                  border: s.liquidGlass
                      ? Border.all(
                          color: Colors.white
                              .withValues(alpha: s.dark ? .46 : .78),
                          width: 1.2)
                      : s.nocturne
                          ? Border.all(color: s.text.withValues(alpha: .14))
                          : Border.all(
                              color: s.dark
                                  ? Colors.white.withValues(alpha: .18)
                                  : Colors.black.withValues(alpha: .10)),
                  borderRadius: BorderRadius.circular(s.nocturne
                      ? Design.dz(14)
                      : (s.controlRadius * .78).clamp(0.0, Design.dz(14))),
                  boxShadow: s.nocturne
                      ? [
                          BoxShadow(
                              color: s.accent.withValues(alpha: .35),
                              blurRadius: Design.dz(18))
                        ]
                      : s.liquidGlass
                          ? [
                              BoxShadow(
                                  color: s.accent
                                      .withValues(alpha: s.dark ? .30 : .22),
                                  offset: Offset(0, Design.dz(4)),
                                  blurRadius: Design.dz(12),
                                  spreadRadius: -Design.dz(3))
                            ]
                          : null)),
          SizedBox(width: Design.dz(16.67)),
          Expanded(
              child: Text('路线、播放按钮与选中状态\n使用同一组主题色',
                  style: TextStyle(
                      fontSize: Design.dz(15), height: 1.5, color: s.muted)))
        ]),
        SizedBox(height: Design.dz(10)),
        // 这个开关位按当前皮肤只放一项能力：暗夜给「流光边缘」（只对暗夜深色
        // 卡片生效），其余皮肤给「实时玻璃效果」。两项不同时出现，避免同一
        // 屏里出现一个点了没反应的开关。
        Container(
            key: const ValueKey('capability-switch-row'),
            height: Design.dz(50),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: s.text.withValues(alpha: .055)))),
            child: Row(children: [
              Expanded(
                  child: Text(s.nocturne ? '流光边缘' : '实时玻璃效果',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: Design.dz(15),
                          color: s.text.withValues(alpha: .86)))),
              SizedBox(width: Design.dz(12)),
              if (s.nocturne)
                DesignSwitch(
                    key: const ValueKey('border-beam-switch'),
                    value: a.borderBeam,
                    onChanged: (v) =>
                        c.setAppearance(a.copyWith(borderBeam: v)))
              else
                DesignSwitch(
                    key: const ValueKey('glass-switch'),
                    value: a.glass,
                    onChanged: (v) => c.setAppearance(a.copyWith(glass: v)))
            ])),
        if (c.hasMinusOne) ...[
          SizedBox(height: Design.dz(8)),
          _MinusOnePreviewSettings(controller: c),
        ],
      ];
}

class _MinusOnePreviewSettings extends StatelessWidget {
  final LauncherController controller;
  const _MinusOnePreviewSettings({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final c = controller;
    final a = c.appearance;
    final centerMode = c.minusOne.centerMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: Design.dz(48),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: s.text.withValues(alpha: .055)),
            ),
          ),
          child: Row(children: [
            Expanded(
              child: Text('负一屏壁纸桌面',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: Design.dz(15),
                      color: s.text.withValues(alpha: .86))),
            ),
            SizedBox(width: Design.dz(12)),
            DesignSwitch(
              key: const ValueKey('minus-one-enabled-switch'),
              value: a.minusOneEnabled,
              onChanged: c.setMinusOneEnabled,
            ),
          ]),
        ),
        if (a.minusOneEnabled) ...[
          SizedBox(height: Design.dz(10)),
          Row(children: [
            Text('默认主屏',
                style: TextStyle(fontSize: Design.dz(13), color: s.muted)),
            const Spacer(),
            for (final (id, label) in [
              ('minusOne', '负一屏'),
              ('main', '主屏'),
            ]) ...[
              SizedBox(width: Design.dz(8)),
              ChoiceButton(
                key: ValueKey('default-home-$id'),
                kind: ChoiceKind.filled,
                height: 32,
                radius: 10,
                shrink: true,
                selected: a.defaultHomePage == id,
                onPressed: () => c.setDefaultHomePage(id),
                child: Text(label, style: TextStyle(fontSize: Design.dz(13))),
              ),
            ],
          ]),
          SizedBox(height: Design.dz(10)),
          Row(children: [
            Text('中心展示',
                style: TextStyle(fontSize: Design.dz(13), color: s.muted)),
            const Spacer(),
            for (final (mode, label) in [
              (MinusOneCenterMode.none, '纯壁纸'),
              (MinusOneCenterMode.lyrics, '歌词'),
              (MinusOneCenterMode.spectrum, '频谱'),
            ]) ...[
              SizedBox(width: Design.dz(6)),
              ChoiceButton(
                key: ValueKey('settings-minus1-center-${mode.name}'),
                kind: ChoiceKind.filled,
                height: 32,
                radius: 10,
                shrink: true,
                selected: centerMode == mode,
                onPressed: () => c.setMinusOneCenterMode(mode),
                child: Text(label, style: TextStyle(fontSize: Design.dz(12.5))),
              ),
            ],
          ]),
          SizedBox(height: Design.dz(10)),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DesignTextAction(
                '蒙版操作教程',
                key: const ValueKey('replay-minus-one-guide'),
                onPressed: c.openMinusOneGuide,
              ),
              SizedBox(width: Design.dz(12)),
              DesignTextAction(
                '自定义负一屏卡片',
                key: const ValueKey('edit-minus-one-button'),
                onPressed: c.openMinusOneEditor,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 真桌面缩略：和桌面用同一套组件（[Header] / [Desktop] / [BottomDock]），
/// 只把主题换成「按预览值算出来的那套」，所以预览和自己手改的桌面永远一致。
class _LiveDesktopPreview extends StatelessWidget {
  final LauncherController controller;
  const _LiveDesktopPreview({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // 系统明暗取原生上报值（与 [LauncherApp] 同一入参），壁纸/配色/圆角/
    // 材质全部来自当前 appearance——设置一动，下一次 build 就是新结果。
    final previewStyle = SurfaceStyle.from(
        controller.appearance, controller.native.value['dark'] == true,
        adaptToWallpaper: true);
    return AspectRatio(
        key: const ValueKey('live-preview'),
        aspectRatio: 16 / 9,
        child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Design.dz(16))),
            // 描边画在前景，否则会被铺满的桌面盖住。
            foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Design.dz(16)),
                border: Border.all(color: s.text.withValues(alpha: .08))),
            child: Theme(
                data: launcherTheme(previewStyle),
                child: IgnorePointer(
                    child: EmbeddedContentPolicy(
                        enabled: false,
                        child: FittedBox(
                            fit: BoxFit.contain,
                            child: SizedBox(
                                width: Design.canvasWidth,
                                height: 900,
                                child: SceneBackground(
                                    appearance: controller.appearance,
                                    wallpaperCacheWidth: 640,
                                    protectText: true,
                                    child: Column(children: [
                                      Header(controller: controller),
                                      Expanded(
                                          child:
                                              Desktop(controller: controller)),
                                      Padding(
                                          padding: EdgeInsets.fromLTRB(
                                              Design.dz(32),
                                              0,
                                              Design.dz(32),
                                              Design.dz(16)),
                                          child: BottomDock(
                                              controller: controller))
                                    ])))))))));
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
        Text('自定义颜色', style: TextStyle(fontSize: Design.px(22))),
        SizedBox(height: Design.px(10)),
        Text('从取色器选择，或输入 HEX 色值',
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
                  counterText: '', errorText: error, isDense: true),
              onSubmitted: (_) => apply())),
      TextButton(onPressed: apply, child: const Text('应用'))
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
    return SingleChildScrollView(
        key: const PageStorageKey('motion-settings-scroll'),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // sim f12 · 桌面翻屏：五张 fxcard 一行排开（flex:1，等高）。
          SettingBlock(
              title: '桌面翻屏',
              child: IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    for (final (index, option) in pageEffects.indexed) ...[
                      if (index > 0) SizedBox(width: Design.dz(11.67)),
                      Expanded(
                          child: SettingsChoiceCard(
                              key: ValueKey('transition-${option.id}'),
                              title: option.name,
                              detail: option.detail,
                              selected:
                                  c.appearance.pageTransition == option.id,
                              onTap: () => c.setAppearance(c.appearance
                                  .copyWith(pageTransition: option.id)),
                              preview: PageEffectPreview(effect: option.id)))
                    ]
                  ]))),
          SizedBox(height: Design.dz(11.67)),
          SpectrumSettings(controller: c),
        ]));
  }
}
