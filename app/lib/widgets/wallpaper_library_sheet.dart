import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controller/launcher_controller.dart';
import '../model/appearance.dart';
import '../platform/adaptive_quality.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'border_beam.dart';
import 'choice_button.dart';
import 'deferred_reveal.dart';
import 'dynamic_wallpaper.dart';
import 'file_transfer_popup.dart';
import 'video_wallpaper.dart';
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
) {
  // Opening decodes/rasterizes previews for a moment. That burst must not trip
  // the frame watchdog into a whole-UI quality switch (itself a visible flash
  // plus a full rebuild), and the desktop's decorations behind the dimmed
  // sheet pause briefly so the raster thread serves the sheet first.
  AdaptiveQuality.shared.ignoreFor(const Duration(milliseconds: 2500));
  DecorationClock.shared.holdFor(const Duration(milliseconds: 1500));
  return showLauncherSheet<void>(
    context,
    title: l10n('壁纸库'),
    subtitle: null,
    closeLabel: l10n('关闭壁纸库'),
    width: Design.px(1440),
    glowType: 'clockWeather',
    // Full-screen BackdropFilter over 24 decoding tiles + live desktop/3D showroom
    // causes multi-pass GPU readbacks and frame drops on 820A; keep static glass.
    // 静态底改走桌面卡片 / 全部应用同一套半透明材质，避免弹层实心灰板。
    sampleBackdrop: false,
    desktopSurface: true,
    titleWidget: _LibraryHeader(controller: controller),
    builder: (context) => _WallpaperLibrary(controller: controller),
  );
}

class _LibraryHeader extends StatefulWidget {
  final LauncherController controller;
  const _LibraryHeader({required this.controller});

  @override
  State<_LibraryHeader> createState() => _LibraryHeaderState();
}

class _LibraryHeaderState extends State<_LibraryHeader> {
  late Appearance _appearance = widget.controller.appearance;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
  }

  @override
  void didUpdateWidget(covariant _LibraryHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onController);
      _appearance = widget.controller.appearance;
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    super.dispose();
  }

  void _onController() {
    final next = widget.controller.appearance;
    if (identical(next, _appearance)) return;
    setState(() => _appearance = next);
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final a = _appearance;
    final name = wallpaperPresets
        .firstWhere((p) => p.id == a.wallpaper,
            orElse: () => const WallpaperPreset('', '本地壁纸'))
        .name;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l10n('壁纸库'),
          style: TextStyle(
              fontSize: Design.px(34), fontWeight: FontWeight.w500)),
      SizedBox(height: Design.px(12)),
      Text(l10n('当前「$name」'),
          style: TextStyle(fontSize: Design.px(20), color: s.muted)),
    ]);
  }
}

/// 壁纸库的条目清单：矢量动态预设在最前，静态预设居中，主题渐变紧邻本地图片之前。
List<_WallpaperItem> _buildItems(
    Appearance a, Map<String, PickedWallpaper> catalog) {
  final customPaths = <String>{
    ...catalog.keys,
    for (final entry in a.carouselWallpapers)
      if (Appearance.presetById(entry) == null && entry.isNotEmpty) entry,
    if (a.wallpaperPath.isNotEmpty) a.wallpaperPath,
    if (a.nightWallpaperPath.isNotEmpty) a.nightWallpaperPath,
  };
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
    for (final path in customPaths)
      _WallpaperItem(
        id: 'local-$path',
        name: catalog[path]?.name ?? _basenameOf(path),
        category: isVideoWallpaper(path) ? _Category.video : _Category.local,
        customPath: path,
        carouselEntry: path,
        luminance: catalog[path]?.luminance,
        durationMs: catalog[path]?.duration.inMilliseconds ?? 0,
      ),
  ];
}

String _basenameOf(String path) {
  final seg = path.split('/').where((e) => e.isNotEmpty).lastOrNull ?? '';
  if (seg.isEmpty) return l10n('本地壁纸');
  final dot = seg.lastIndexOf('.');
  final clean = dot > 0 ? seg.substring(0, dot) : seg;
  return clean.length > 14 ? '${clean.substring(0, 14)}…' : clean;
}

enum _Category { gradient, system, dynamic, local, video }

class _WallpaperItem {
  final String id, name;
  final _Category category;
  final String? customPath;
  final String? carouselEntry;
  final bool isDynamic;
  final double? luminance;
  final int durationMs;

  bool get isVideo => category == _Category.video;
  const _WallpaperItem({
    required this.id,
    required this.name,
    required this.category,
    this.customPath,
    this.carouselEntry,
    this.isDynamic = false,
    this.luminance,
    this.durationMs = 0,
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

  Map<String, PickedWallpaper> _catalog = {};
  int _loadGeneration = 0;
  Object? _transferRevision;
  bool _picking = false;
  late Appearance _appearance = widget.controller.appearance;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    widget.controller.native.addListener(_transferChanged);
    _transferChanged();
  }

  @override
  void didUpdateWidget(covariant _WallpaperLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.native.removeListener(_transferChanged);
      _appearance = widget.controller.appearance;
      widget.controller.addListener(_onControllerChanged);
      widget.controller.native.addListener(_transferChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.native.removeListener(_transferChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final next = widget.controller.appearance;
    if (identical(next, _appearance)) return;
    setState(() => _appearance = next);
  }

  void _transferChanged() {
    final transfer = widget.controller.native.value['transfer'];
    final revision = transfer is Map ? transfer['wallpaperRevision'] ?? 0 : 0;
    if (revision == _transferRevision) return;
    _transferRevision = revision;
    unawaited(_refreshCatalog());
  }

  Future<void> _refreshCatalog() async {
    final generation = ++_loadGeneration;
    try {
      final media = await widget.controller.gateway.listWallpapers();
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _catalog = {for (final entry in media) entry.path: entry});
    } on PlatformException {
      // Existing selections remain available from Appearance.
    } on MissingPluginException {
      // A secondary engine can lack the media catalog channel.
    }
  }

  Future<void> _transfer() async {
    if (!mounted) return;
    if (_filter != _Category.video) setState(() => _filter = _Category.local);
    await showFileTransferPopup(context, widget.controller, wallpaper: true);
    if (mounted) await _refreshCatalog();
  }

  Future<void> _preview(_WallpaperItem item) => showLauncherSheet<void>(
        context,
        title: item.name,
        subtitle: null,
        closeLabel: l10n('关闭预览'),
        width: Design.px(1152),
        builder: (context) => Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: SceneBackground(
              appearance: widget.controller.appearance.copyWith(
                  dualWallpaper: false,
                  wallpaper: 'custom',
                  wallpaperPath: item.customPath),
              animateWallpaper: false,
              measureBrightness: false,
              playVideoWallpaper: widget.controller.gateway is AndroidGateway,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

  Iterable<_WallpaperItem> _itemsFor(
          List<_WallpaperItem> all, _Category? filter) =>
      all.where((item) => filter == null
          ? item.category != _Category.video
          : item.category == filter);

  Future<void> _pickLocal() async {
    if (_picking) return;
    final c = widget.controller;
    setState(() => _picking = true);
    PickedWallpaper? picked;
    try {
      picked = await c.gateway.pickWallpaper();
    } on PlatformException catch (error) {
      if (error.code == 'open-wallpaper-transfer') {
        if (mounted) setState(() => _picking = false);
        await _transfer();
        return;
      }
      if (mounted) {
        showLauncherToast(context, error.message ?? l10n('无法导入壁纸'));
      }
    } on MissingPluginException {
      if (mounted) showLauncherToast(context, l10n('本地文件选择器不可用'));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (!mounted) return;
    if (picked == null) return;
    final entry = picked;
    final a = c.appearance;
    final pool =
        <String>{...a.carouselWallpapers, picked.path}.take(24).toList();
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
    setState(() {
      _filter = isVideoWallpaper(entry.path) ? _Category.video : _Category.local;
      _catalog = {..._catalog, entry.path: entry};
    });
    unawaited(_refreshCatalog());
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final a = _appearance;
    final all = _buildItems(a, _catalog);
    final items = _itemsFor(all, _filter).toList();
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _importActions(s),
          SizedBox(height: Design.px(16)),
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
                      final width =
                          (box.maxWidth - Design.px(14) * 3) / 4;
                      return Wrap(
                          spacing: Design.px(14),
                          runSpacing: Design.px(14),
                          children: [
                            for (final item in items)
                              SizedBox(
                                  key: ValueKey('wallpaper-cell-${item.id}'),
                                  width: width,
                                  child: _tile(item, s))
                          ]);
                    }),
                ],
              ),
            ),
          ),
        ]);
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
                  if (!v && _editingNight)
                    setState(() => _editingNight = false);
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
                child: Text(l10n('日间槽位'),
                    style: TextStyle(fontSize: Design.px(15))),
              ),
              SizedBox(width: Design.px(8)),
              ChoiceButton(
                key: const ValueKey('wallpaper-slot-night'),
                kind: ChoiceKind.filled,
                height: 36,
                shrink: true,
                selected: _editingNight,
                onPressed: () => setState(() => _editingNight = true),
                child: Text(l10n('夜间槽位'),
                    style: TextStyle(fontSize: Design.px(15))),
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
                  final slot = night ? a.nightWallpaper : a.wallpaper;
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
                  child: Text(l10n(label),
                      style: TextStyle(fontSize: Design.px(13.5))),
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
              Text(
                l10n(selectedCount > 0
                    ? l10n('已选 $selectedCount 张')
                    : l10n('点按壁纸加入轮播')),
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
            Text(l10n(label),
                style: TextStyle(fontSize: Design.px(19), color: fg)),
            SizedBox(width: Design.px(8)),
            Text('$count',
                style: TextStyle(fontSize: Design.px(16), color: s.muted)),
          ]));
    }

    int countOf(_Category? filter) => _itemsFor(all, filter).length;
    return Wrap(spacing: Design.px(10), runSpacing: Design.px(10), children: [
      tab(l10n('全部'), null, countOf(null)),
      tab(l10n('静态'), _Category.system, countOf(_Category.system)),
      tab(l10n('动态'), _Category.dynamic, countOf(_Category.dynamic)),
      tab(l10n('本地壁纸'), _Category.local, countOf(_Category.local)),
      tab(l10n('视频'), _Category.video, countOf(_Category.video)),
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
    final customPath = item.customPath;
    final slotPath = editNight ? a.nightWallpaperPath : a.wallpaperPath;
    final slotId = editNight ? a.nightWallpaper : a.wallpaper;
    final selected = customPath != null
        ? (slotId == 'custom' && slotPath == customPath)
        : slotId == item.id;
    final carouselEntry = item.carouselEntry;
    final carouselIndex = carouselEntry == null
        ? -1
        : a.carouselWallpapers.indexOf(carouselEntry);
    final inCarousel = carouselIndex >= 0;
    final pickingCarousel = a.wallpaperCarousel && carouselEntry != null;
    final showCarouselBadge = pickingCarousel && inCarousel;
    final highlighted = pickingCarousel ? inCarousel : selected;

    void applyTile() {
      if (customPath != null) {
        if (editNight) {
          c.setAppearance(a.copyWith(
              nightWallpaper: 'custom',
              nightWallpaperPath: customPath,
              nightWallpaperLuminance: item.luminance));
        } else {
          c.setAppearance(a.copyWith(
              wallpaper: 'custom',
              wallpaperPath: customPath,
              wallpaperLuminance: item.luminance,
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
                    DeferredReveal(
                        revealKey: 'wallpaper-thumb-${item.id}',
                        placeholder: const SizedBox.expand(),
                        child: SceneBackground(
                            wallpaperCacheWidth:
                                DynamicWallpaperThumbnail.renderWidth,
                            animateWallpaper: false,
                            measureBrightness: false,
                            appearance: a.copyWith(
                                dualWallpaper: false,
                                wallpaper:
                                    customPath == null ? item.id : 'custom',
                                wallpaperPath: customPath),
                            child: const SizedBox.expand())),
                    if (item.isVideo)
                      Positioned(
                        right: Design.px(7),
                        bottom: Design.px(7),
                        child: ChoiceButton(
                          key: ValueKey('wallpaper-preview-' + item.id),
                          selected: false,
                          kind: ChoiceKind.filled,
                          height: 36,
                          shrink: true,
                          onPressed: () => _preview(item),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.play_arrow_rounded),
                            Text(item.durationMs > 0
                                ? Duration(milliseconds: item.durationMs)
                                    .toString()
                                    .split('.')
                                    .first
                                    .substring(2)
                                : l10n('预览视频')),
                          ]),
                        ),
                      ),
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

  Widget _importActions(SurfaceStyle s) => Row(children: [
        DesignSmallAction(_picking ? '正在导入壁纸…' : '导入图片或视频',
            key: const ValueKey('wallpaper-import'),
            onPressed: _picking ? null : _pickLocal,
            icon: Icons.add_rounded),
        SizedBox(width: Design.px(16)),
        DesignSmallAction('手机扫码传壁纸',
            key: const ValueKey('wallpaper-transfer'),
            onPressed: _transfer,
            icon: Icons.qr_code_rounded),
        SizedBox(width: Design.px(16)),
        Expanded(
            child: Text(l10n('MP4 视频最高 1920×1080 · 30 fps'),
                style: TextStyle(fontSize: Design.px(16), color: s.muted))),
      ]);
}
