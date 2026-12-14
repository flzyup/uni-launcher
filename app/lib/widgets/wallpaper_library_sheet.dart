import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../model/appearance.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'choice_button.dart';
import 'launcher_dialog.dart';
import 'scene_background.dart';
import 'uni_icon.dart';
import '../l10n/uni_l10n.dart';

/// 壁纸库（eclipse 设计稿 f28）：独立网格屏，替代「外观与壁纸」里那条内联横排。
///
/// 数据全部走源码既有链路：`Appearance.wallpaper` / `wallpaperPresets` /
/// `gateway.pickWallpaper()`。轮播关闭时点一下就设为当前壁纸；轮播开启时
/// 点一下加入或移出轮播池。长按删除本地图片没有接口，不做这个手势。
Future<void> showWallpaperLibrary(
  BuildContext context,
  LauncherController controller,
) =>
    showLauncherSheet<void>(
      context,
      title: l10n('壁纸库'),
      subtitle: null,
      closeLabel: l10n('关闭壁纸库'),
      width: Design.px(1440),
      glowType: 'clockWeather',
      titleWidget: _LibraryHeader(controller: controller),
      builder: (context) => _WallpaperLibrary(controller: controller),
    );

class _LibraryHeader extends StatelessWidget {
  final LauncherController controller;
  const _LibraryHeader({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final a = controller.appearance;
        final name = wallpaperPresets
            .firstWhere((p) => p.id == a.wallpaper,
                orElse: () => const WallpaperPreset('', '自定义图片'))
            .name;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n('壁纸库'),
              style: TextStyle(
                  fontSize: Design.px(34), fontWeight: FontWeight.w500)),
          SizedBox(height: Design.px(12)),
          Text(l10n('${_buildItems(a).length} 张 · 当前「$name」'),
              style: TextStyle(fontSize: Design.px(20), color: s.muted)),
        ]);
      },
    );
  }
}

/// 壁纸库的条目清单：矢量动态预设在最前，静态预设居中，主题渐变紧邻本地图片之前。
List<_WallpaperItem> _buildItems(Appearance a) {
  final customPaths = <String>{
    for (final entry in a.carouselWallpapers)
      if (Appearance.presetById(entry) == null && entry.isNotEmpty) entry,
    if (a.wallpaperPath.isNotEmpty) a.wallpaperPath,
    if (a.nightWallpaperPath.isNotEmpty) a.nightWallpaperPath,
  }.toList(growable: false);
  return [
    for (final preset in wallpaperPresets)
      _WallpaperItem(
        id: preset.id,
        name: preset.name,
        category: preset.id == 'gradient'
            ? _Category.gradient
            : (preset.dynamic ? _Category.dynamic : _Category.system),
        carouselEntry: preset.id == 'gradient' ? null : preset.id,
        isDynamic: preset.dynamic,
      ),
    for (var i = 0; i < customPaths.length; i++)
      _WallpaperItem(
        id: 'local-$i',
        name: _basenameOf(customPaths[i], i + 1),
        category: _Category.local,
        customPath: customPaths[i],
        carouselEntry: customPaths[i],
      ),
    _WallpaperItem(
        id: 'custom', name: l10n('本地图片'), category: _Category.local),
  ];
}

String _basenameOf(String path, int index) {
  final seg = path.split('/').where((e) => e.isNotEmpty).lastOrNull ?? '';
  if (seg.isEmpty) return l10n('本地壁纸 $index');
  final dot = seg.lastIndexOf('.');
  final clean = dot > 0 ? seg.substring(0, dot) : seg;
  return clean.length > 14 ? '${clean.substring(0, 14)}…' : clean;
}

enum _Category { gradient, system, dynamic, local }

class _WallpaperItem {
  final String id, name;
  final _Category category;
  final String? customPath;
  final String? carouselEntry;
  final bool isDynamic;
  const _WallpaperItem({
    required this.id,
    required this.name,
    required this.category,
    this.customPath,
    this.carouselEntry,
    this.isDynamic = false,
  });
}

class _WallpaperLibrary extends StatefulWidget {
  final LauncherController controller;
  const _WallpaperLibrary({required this.controller});
  @override
  State<_WallpaperLibrary> createState() => _WallpaperLibraryState();
}

class _WallpaperLibraryState extends State<_WallpaperLibrary> {
  _Category? _filter;
  bool _editingNight = false;

  List<_WallpaperItem> _allFor(Appearance a) => _buildItems(a);

  List<_WallpaperItem> _visibleFrom(List<_WallpaperItem> all) =>
      _filter == null
          ? all
          : all.where((item) => item.category == _filter).toList();

  Future<void> _pickLocal() async {
    final c = widget.controller;
    PickedWallpaper? picked;
    try {
      picked = await c.gateway.pickWallpaper();
    } catch (_) {
      picked = null;
    }
    if (picked == null) {
      // 取消、没给存储权限、当前环境根本没有文件选择器（Windows 预览）都走
      // 这里。以前直接 return，点下去一点反馈都没有，看起来就是按键坏了。
      if (mounted) showLauncherToast(context, l10n('没有选中图片：本地导入需要文件选择器与存储权限'));
      return;
    }
    final a = c.appearance;
    final pool = <String>{...a.carouselWallpapers, picked.path}.take(24).toList();
    if (a.dualWallpaper && _editingNight) {
      c.setAppearance(a.copyWith(
          nightWallpaper: 'custom',
          nightWallpaperPath: picked.path,
          nightWallpaperLuminance: picked.luminance,
          carouselWallpapers: pool));
    } else {
      c.setAppearance(a.copyWith(
          wallpaper: 'custom',
          wallpaperPath: picked.path,
          wallpaperLuminance: picked.luminance,
          carouselWallpapers: pool,
          mode: a.dualWallpaper ? a.mode : 'smart'));
    }
    if (mounted) setState(() => _filter = _Category.local);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final a = widget.controller.appearance;
          final all = _allFor(a);
          final items = _visibleFrom(all);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _dualAndCarouselRow(s),
                        SizedBox(height: Design.px(16)),
                        _tabs(s, all),
                        SizedBox(height: Design.px(20)),
                        if (items.isEmpty)
                          _emptyState(s)
                        else
                          LayoutBuilder(builder: (context, box) {
                            // 四列等宽：容器宽度减三档间距再除以四，跟着弹层实际宽度走。
                            final width = (box.maxWidth - Design.px(14) * 3) / 4;
                            return Wrap(
                                spacing: Design.px(14),
                                runSpacing: Design.px(14),
                                children: [
                                  for (final item in items)
                                    SizedBox(width: width, child: _tile(item, s))
                                ]);
                          }),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: Design.px(16)),
                _footer(s),
              ]);
        });
  }

  Widget _dualAndCarouselRow(SurfaceStyle s) {
    final c = widget.controller, a = c.appearance;
    final selectedCount = a.carouselWallpapers.length;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(18), vertical: Design.px(14)),
      decoration: BoxDecoration(
          color: s.soft,
          borderRadius: BorderRadius.circular(s.controlRadius * .8),
          border: Border.all(color: s.edge)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Text(l10n('日夜双槽壁纸'),
                style: TextStyle(fontSize: Design.px(19), color: s.text)),
            SizedBox(width: Design.px(12)),
            DesignSwitch(
                key: const ValueKey('wallpaper-dual-switch'),
                value: a.dualWallpaper,
                onChanged: (v) {
                  c.setAppearance(a.copyWith(dualWallpaper: v));
                  if (!v && _editingNight) setState(() => _editingNight = false);
                }),
            SizedBox(width: Design.px(18)),
            if (a.dualWallpaper) ...[
              ChoiceButton(
                key: const ValueKey('wallpaper-slot-day'),
                kind: ChoiceKind.filled,
                height: 36,
                shrink: true,
                selected: !_editingNight,
                onPressed: () => setState(() => _editingNight = false),
                child: Text(l10n('日间槽位'), style: TextStyle(fontSize: Design.px(15))),
              ),
              SizedBox(width: Design.px(8)),
              ChoiceButton(
                key: const ValueKey('wallpaper-slot-night'),
                kind: ChoiceKind.filled,
                height: 36,
                shrink: true,
                selected: _editingNight,
                onPressed: () => setState(() => _editingNight = true),
                child: Text(l10n('夜间槽位'), style: TextStyle(fontSize: Design.px(15))),
              ),
            ],
            const Spacer(),
            Text(l10n('叠加主题渐变'),
                style: TextStyle(
                    fontSize: Design.px(17),
                    color: s.text.withValues(alpha: .85))),
            SizedBox(width: Design.px(10)),
            DesignSwitch(
                key: const ValueKey('wallpaper-overlay'),
                value: (a.dualWallpaper && _editingNight
                        ? a.nightWallpaper
                        : a.wallpaper) ==
                    'gradient'
                    ? true
                    : a.wallpaperOverlay,
                onChanged: (value) {
                  final night = a.dualWallpaper && _editingNight;
                  final slot =
                      night ? a.nightWallpaper : a.wallpaper;
                  if (!value && slot == 'gradient') {
                    c.deselectThemeGradient(night: night, clearOverlay: true);
                    return;
                  }
                  c.setAppearance(a.copyWith(wallpaperOverlay: value));
                }),
          ]),
          SizedBox(height: Design.px(12)),
          Row(children: [
            Text(l10n('定时轮播壁纸'),
                style: TextStyle(fontSize: Design.px(19), color: s.text)),
            SizedBox(width: Design.px(12)),
            DesignSwitch(
                key: const ValueKey('wallpaper-carousel-switch'),
                value: a.wallpaperCarousel,
                onChanged: (v) =>
                    c.setAppearance(a.copyWith(wallpaperCarousel: v))),
            SizedBox(width: Design.px(14)),
            for (final (secs, label, keySuffix) in [
              (15, l10n('15秒'), '15s'),
              (30, l10n('30秒'), '30s'),
              (60, l10n('1分钟'), '1'),
              (300, l10n('5分钟'), '5'),
              (900, l10n('15分钟'), '15'),
              (1800, l10n('30分钟'), '30'),
              (3600, l10n('60分钟'), '60'),
            ]) ...[
              Padding(
                padding: EdgeInsets.only(right: Design.px(6)),
                child: ChoiceButton(
                  key: ValueKey('wallpaper-carousel-$keySuffix'),
                  kind: ChoiceKind.filled,
                  height: 34,
                  shrink: true,
                  selected: a.effectiveCarouselSeconds == secs,
                  onPressed: () => c.setAppearance(a.copyWith(
                    wallpaperCarouselSeconds: secs,
                    wallpaperCarouselMinutes: (secs / 60).ceil().clamp(1, 1440),
                  )),
                  child: Text(l10n(label), style: TextStyle(fontSize: Design.px(13.5))),
                ),
              ),
            ],
            const Spacer(),
            DesignTextAction(l10n('立即轮换'),
                key: const ValueKey('wallpaper-carousel-next'),
                chevron: false,
                onPressed: c.advanceWallpaperCarousel),
          ]),
          SizedBox(height: Design.px(12)),
          Row(children: [
            Text(l10n('切换动画'),
                style: TextStyle(fontSize: Design.px(17), color: s.muted)),
            SizedBox(width: Design.px(14)),
            for (final id in Appearance.wallpaperTransitions) ...[
              Padding(
                padding: EdgeInsets.only(right: Design.px(8)),
                child: ChoiceButton(
                  key: ValueKey('wallpaper-transition-$id'),
                  kind: ChoiceKind.filled,
                  height: 34,
                  shrink: true,
                  selected: a.wallpaperTransition == id,
                  onPressed: () => c.setWallpaperTransition(id),
                  child: Text(
                    Appearance.wallpaperTransitionLabels[id] ?? id,
                    style: TextStyle(fontSize: Design.px(14)),
                  ),
                ),
              ),
            ],
            const Spacer(),
            if (a.wallpaperCarousel)
              Text(l10n(selectedCount > 0 ? l10n('已选 $selectedCount 张') : l10n('点按壁纸加入轮播')),
                key: const ValueKey('wallpaper-carousel-count'),
                style: TextStyle(fontSize: Design.px(14), color: s.muted),
              ),
            if (selectedCount > 0) ...[
              SizedBox(width: Design.px(10)),
              DesignTextAction(
                l10n('清空已选'),
                key: const ValueKey('wallpaper-carousel-clear'),
                chevron: false,
                onPressed: c.clearCarouselWallpapers,
              ),
            ],
          ]),
        ],
      ),
    );
  }

  Widget _tabs(SurfaceStyle s, List<_WallpaperItem> all) {
    Widget tab(String label, _Category? filter, int count) {
      final selected = _filter == filter;
      final fg = ChoiceButton.foregroundOf(s, ChoiceKind.tinted, selected);
      return ChoiceButton(
          key: ValueKey('wallpaper-tab-${filter?.name ?? 'all'}'),
          kind: ChoiceKind.tinted,
          selected: selected,
          shrink: true,
          height: null,
          padding: EdgeInsets.symmetric(
              horizontal: Design.px(22), vertical: Design.px(11)),
          onPressed: () => setState(() => _filter = filter),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(l10n(label), style: TextStyle(fontSize: Design.px(19), color: fg)),
            SizedBox(width: Design.px(8)),
            Text('$count',
                style: TextStyle(fontSize: Design.px(16), color: s.muted)),
          ]));
    }

    int countOf(_Category? filter) => filter == null
        ? all.length
        : all.where((i) => i.category == filter).length;
    return Wrap(spacing: Design.px(10), runSpacing: Design.px(10), children: [
      tab(l10n('全部'), null, countOf(null)),
      tab(l10n('静态'), _Category.system, countOf(_Category.system)),
      tab(l10n('动态'), _Category.dynamic, countOf(_Category.dynamic)),
      tab(l10n('我的图片'), _Category.local, countOf(_Category.local)),
    ]);
  }

  Widget _emptyState(SurfaceStyle s) => Container(
      height: Design.px(240),
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: s.soft,
          borderRadius: BorderRadius.circular(s.controlRadius * .8)),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        UniIcon('camera', size: Design.px(38), color: s.muted),
        SizedBox(height: Design.px(14)),
        Text(l10n('这一分类暂时没有壁纸'),
            style: TextStyle(fontSize: Design.px(20), color: s.text)),
      ]));

  Widget _tile(_WallpaperItem item, SurfaceStyle s) {
    final c = widget.controller;
    final a = c.appearance;
    final editNight = a.dualWallpaper && _editingNight;
    final isImportEntry = item.id == 'custom';
    final customPath = item.customPath;
    final slotPath = editNight ? a.nightWallpaperPath : a.wallpaperPath;
    final slotId = editNight ? a.nightWallpaper : a.wallpaper;
    final hasCustom = customPath != null || slotPath.isNotEmpty;
    final selected = customPath != null
        ? (slotId == 'custom' && slotPath == customPath)
        : (isImportEntry
            ? (slotId == 'custom' && a.carouselWallpapers.isEmpty)
            : slotId == item.id);
    final carouselEntry = item.carouselEntry;
    final carouselIndex = carouselEntry == null
        ? -1
        : a.carouselWallpapers.indexOf(carouselEntry);
    final inCarousel = carouselIndex >= 0;
    final pickingCarousel = a.wallpaperCarousel && carouselEntry != null;
    final showCarouselBadge = pickingCarousel && inCarousel;
    final highlighted = pickingCarousel ? inCarousel : selected;

    void applyTile() {
      if (isImportEntry) {
        _pickLocal();
        return;
      }
      if (customPath != null) {
        if (editNight) {
          c.setAppearance(
              a.copyWith(nightWallpaper: 'custom', nightWallpaperPath: customPath));
        } else {
          c.setAppearance(a.copyWith(
              wallpaper: 'custom',
              wallpaperPath: customPath,
              mode: a.dualWallpaper ? a.mode : 'smart'));
        }
        return;
      }
      if (editNight) {
        c.setAppearance(a.copyWith(nightWallpaper: item.id));
      } else {
        c.setAppearance(a.copyWith(
            wallpaper: item.id, mode: a.dualWallpaper ? a.mode : 'smart'));
      }
    }

    return Material(
        color: highlighted
            ? Color.alphaBlend(s.accent.withValues(alpha: .11), s.soft)
            : s.soft,
        clipBehavior: Clip.antiAlias,
        shape: s.controlShape(selected: highlighted).copyWith(
            side: BorderSide(
                color: highlighted
                    ? s.accent
                    : (s.nocturne ? s.text.withValues(alpha: .10) : s.edge),
                width: highlighted ? Design.px(2) : 1)),
        child: InkWell(
            key: ValueKey('library-wallpaper-${item.id}'),
            onTap: () {
              final entry = carouselEntry;
              if (item.id == 'gradient' &&
                  a.wallpaperCarousel &&
                  slotId == 'gradient') {
                c.deselectThemeGradient(night: editNight);
                return;
              }
              if (a.wallpaperCarousel && entry != null) {
                c.toggleCarouselWallpaper(entry, night: editNight);
              } else {
                applyTile();
              }
            },
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(fit: StackFit.expand, children: [
                    if (!isImportEntry || hasCustom)
                      SceneBackground(
                          wallpaperCacheWidth: 280,
                          animateWallpaper: false,
                          measureBrightness: false,
                          appearance: customPath != null
                              ? a.copyWith(
                                  dualWallpaper: false,
                                  wallpaper: 'custom',
                                  wallpaperPath: customPath)
                              : isImportEntry
                                  ? a.copyWith(
                                      dualWallpaper: false,
                                      wallpaper: 'custom',
                                      wallpaperPath: slotPath)
                                  : a.copyWith(
                                      dualWallpaper: false, wallpaper: item.id),
                          child: const SizedBox.expand())
                    else
                      Center(
                          child: UniIcon('camera',
                              size: Design.px(31), color: s.muted)),
                    if (showCarouselBadge)
                      Align(
                        alignment: Alignment.topLeft,
                        child: Padding(
                          padding: EdgeInsets.all(Design.px(7)),
                          child: Container(
                            key: ValueKey('carousel-order-${item.id}'),
                            width: Design.px(26),
                            height: Design.px(26),
                            decoration: BoxDecoration(
                              color: s.accent,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Text(
                                '${carouselIndex + 1}',
                                style: TextStyle(
                                  fontSize: Design.px(12.5),
                                  fontWeight: FontWeight.w700,
                                  color: s.accentText,
                                  height: 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (selected && !a.wallpaperCarousel)
                      Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                              padding: EdgeInsets.all(Design.px(7)),
                              child: Container(
                                  width: Design.px(25),
                                  height: Design.px(25),
                                  decoration: BoxDecoration(
                                      color: s.accent, shape: BoxShape.circle),
                                  child: Center(
                                      child: UniIcon('check',
                                          size: Design.px(15),
                                          color: s.accentText))))),
                    if (item.isDynamic)
                      Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                              padding: EdgeInsets.all(Design.px(7)),
                              child: Container(
                                  key: ValueKey(
                                      'wallpaper-dynamic-badge-${item.id}'),
                                  width: Design.px(26),
                                  height: Design.px(26),
                                  decoration: BoxDecoration(
                                    color: const Color(0xA609101C),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: .36),
                                      width: 1,
                                    ),
                                  ),
                                  child: Center(
                                      child: Icon(
                                    Icons.motion_photos_on_rounded,
                                    size: Design.px(15),
                                    color: Colors.white,
                                  )))))
                  ])),
              SizedBox(
                  height: Design.px(38),
                  child: Center(
                      child: Text(l10n(item.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: Design.px(16))))),
            ])));
  }

  Widget _footer(SurfaceStyle s) => Row(children: [
        OutlinedButton.icon(
            key: const ValueKey('wallpaper-import'),
            onPressed: _pickLocal,
            icon: UniIcon('plus', size: Design.px(20), color: s.text),
            label: Text(l10n('导入本地图片'),
                style: TextStyle(fontSize: Design.px(19)))),
        SizedBox(width: Design.px(16)),
        Expanded(
            child: Text(
                l10n('支持静态与动态壁纸自由加入轮播，导入的本地图片会自动加入轮播池'),
                style: TextStyle(fontSize: Design.px(16), color: s.muted))),
      ]);
}
