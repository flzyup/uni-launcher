import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/minus_one_layout.dart';
import '../model/simulation_mode.dart';
import '../model/traffic_light.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../model/weather_condition.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'card_content.dart';
import 'choice_button.dart';
import 'glass_surface.dart';
import 'launcher_dialog.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'marquee_text.dart';
import 'media_artwork.dart';
import 'media_progress.dart';
import 'native_slice_builder.dart';
import 'shortcut_grid_picker.dart';
import 'traffic_light_card.dart';
import 'uni_icon.dart';
import 'weather_details_sheet.dart';
import 'weather_icon.dart';

/// Compact card rendered inside the Negative-One bottom strip (~158px height).
class CompactWidgetCard extends StatelessWidget {
  final CompactWidgetItem item;
  final LauncherController controller;
  final bool editing;
  const CompactWidgetCard({
    super.key,
    required this.item,
    required this.controller,
    this.editing = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return GlassSurface(
      card: true,
      padding: EdgeInsets.zero,
      borderColor: editing ? s.accent.withValues(alpha: .55) : null,
      child: IgnorePointer(
        ignoring: editing,
        child: NativeSliceBuilder(
          valueListenable: controller.native,
          select: (native) => [
            native['demo'],
            native['mediaDemo'],
            for (final key in switch (item.type) {
              'trafficLight' => [
                  'trafficLights',
                  'navigation',
                  'apps',
                  'appNames',
                ],
              'music' => ['media', 'apps', 'appNames', 'integrationPreferences'],
              'shortcuts' => ['apps', 'appNames'],
              'tpms' || 'doors' || 'vehicle' => ['vehicle'],
              'clockWeather' => ['weather'],
              _ => const <String>[],
            })
              native[key],
          ],
          builder: (context, native) => switch (item.type) {
            'trafficLight' => _CompactTrafficLight(
                controller: controller, native: native, editing: editing),
            'music' => _CompactMusic(controller: controller, native: native),
            'shortcuts' => _CompactShortcuts(
                item: item, controller: controller, native: native),
            'tpms' => _CompactTpms(native: native),
            'doors' => _CompactDoors(native: native),
            'clockWeather' => _CompactClockWeather(
                controller: controller, native: native),
            'vehicle' => _CompactVehicle(native: native),
            _ => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }
}

class _CompactTrafficLight extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  final bool editing;
  const _CompactTrafficLight({
    required this.controller,
    required this.native,
    required this.editing,
  });

  @override
  Widget build(BuildContext context) {
    final nav = mapOf(native['navigation']);
    return TrafficLightCard(
      snapshot: TrafficLightSnapshot.fromNative(native),
      title: '红绿灯',
      editing: editing,
      sourceLabel: controller.appName({
        'package': nav['package'],
        'label': nav['label'] ?? '地图导航',
      }),
      onOpenMap: nav['installed'] == true
          ? () => controller.command('launch-navigation')
          : null,
    );
  }
}

class _CompactMusic extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  const _CompactMusic({required this.controller, required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final demo = mediaIsDemo(native);
    final media = mapOf(native['media']);
    final playing = media['playing'] == true;
    final rawTitle = media['title']?.toString().trim() ?? '';
    final rawArtist = media['artist']?.toString().trim() ?? '';
    final title =
        rawTitle.isNotEmpty ? rawTitle : (demo ? '夜航星 · 领克精选' : '等待媒体播放');
    final artist =
        rawArtist.isNotEmpty ? rawArtist : (demo ? '不才 / 三体宇宙' : '点击打开音乐播放器');
    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(s.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('compact-music-open'),
        borderRadius: BorderRadius.circular(s.radius),
        enableFeedback: false,
        highlightColor: s.accent.withValues(alpha: .12),
        hoverColor: s.accent.withValues(alpha: .05),
        focusColor: s.accent.withValues(alpha: .08),
        splashColor: s.accent.withValues(alpha: .10),
        onTap: () => showMusicPlayer(context, controller),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: Design.px(20), vertical: Design.px(16)),
          child: Row(children: [
            SizedBox.square(
              dimension: Design.px(98),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Design.px(18)),
                child: MediaArtwork(media: media, demo: demo),
              ),
            ),
            SizedBox(width: Design.px(18)),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MarqueeText(
                    key: const ValueKey('compact-music-title'),
                    data: title,
                    style: TextStyle(
                      fontSize: Design.px(19),
                      height: 1.18,
                      fontWeight: FontWeight.w500,
                      color: s.text,
                    ),
                  ),
                  SizedBox(height: Design.px(3)),
                  MarqueeText(
                    data: artist,
                    style: TextStyle(
                      fontSize: Design.px(13.5),
                      height: 1.18,
                      color: s.muted,
                    ),
                  ),
                  SizedBox(height: Design.px(5)),
                  MediaProgress(
                    media: media,
                    dense: true,
                    trackHeight: Design.px(3),
                    thumbRadius: 0,
                    showLabels: false,
                  ),
                  SizedBox(height: Design.px(4)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      _CompactMediaBtn(
                        key: const ValueKey('compact-music-prev'),
                        icon: Icons.skip_previous_rounded,
                        label: '上一首',
                        onTap: () => controller.command('media-prev'),
                      ),
                      SizedBox(width: Design.px(14)),
                      _CompactMediaBtn(
                        key: const ValueKey('compact-music-toggle'),
                        icon: playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        label: playing ? '暂停' : '播放',
                        playing: playing,
                        primary: true,
                        onTap: () => controller.command('media-toggle'),
                      ),
                      SizedBox(width: Design.px(14)),
                      _CompactMediaBtn(
                        key: const ValueKey('compact-music-next'),
                        icon: Icons.skip_next_rounded,
                        label: '下一首',
                        onTap: () => controller.command('media-next'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CompactMediaBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool playing;
  final VoidCallback onTap;
  const _CompactMediaBtn({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.playing = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final size = Design.px(primary ? 40 : 34);
    if (primary) {
      return DesignPlayButton(
        playing: playing,
        onTap: onTap,
        size: size,
        iconSize: Design.px(22),
      );
    }
    return DesignCircleButton(
      icon: icon,
      label: label,
      onTap: onTap,
      size: size,
      iconSize: Design.px(20),
      iconColor: s.nocturne ? s.text.withValues(alpha: .82) : s.text,
      tooltip: true,
    );
  }
}

class _CompactShortcuts extends StatefulWidget {
  final CompactWidgetItem item;
  final LauncherController controller;
  final Map<String, dynamic> native;
  const _CompactShortcuts({
    required this.item,
    required this.controller,
    required this.native,
  });

  @override
  State<_CompactShortcuts> createState() => _CompactShortcutsState();
}

class _CompactShortcutsState extends State<_CompactShortcuts> {
  static const int _perPage = 4;
  late final PageController _pager = PageController();
  int _currentPage = 0;

  List<String> _selectedIds(CompactWidgetItem item) {
    final source = item.shortcutApps.isNotEmpty
        ? item.shortcutApps
        : widget.controller.sharedShortcutApps;
    return source.take(LauncherController.maxSharedShortcuts).toList();
  }

  int _pageCountFor(int count) =>
      count == 0 ? 1 : (count + _perPage - 1) ~/ _perPage;

  @override
  void didUpdateWidget(covariant _CompactShortcuts oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPages = _pageCountFor(_selectedIds(widget.item).length);
    if (_currentPage >= nextPages) {
      final clamped = nextPages - 1;
      _currentPage = clamped;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pager.hasClients) _pager.jumpToPage(clamped);
      });
    }
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _goToPage(int index) {
    if (!_pager.hasClients) return;
    _pager.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final allApps =
        (widget.native['apps'] is List ? widget.native['apps'] as List : const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where(
                (app) => app['enabled'] != false && app['launchable'] != false)
            .toList();
    final byId = {
      for (final app in allApps)
        if (app['id'] is String) app['id'] as String: app
    };
    final selected = _selectedIds(widget.item);
    final pageCount = _pageCountFor(selected.length);
    final activePage = _currentPage.clamp(0, pageCount - 1);
    final iconSide = Design.px(pageCount > 1 ? 50 : 54);

    Future<void> openPicker() =>
        showCompactShortcutPicker(context, widget.controller, widget.item);

    Widget buildPage(int pageIndex) {
      final start = pageIndex * _perPage;
      final end = math.min(start + _perPage, selected.length);
      final pageIds =
          start < selected.length ? selected.sublist(start, end) : const <String>[];
      final showAdd =
          pageIndex == pageCount - 1 && pageIds.length < _perPage;
      final tiles = <Widget>[
        for (final id in pageIds)
          _CompactAppTile(
            key: ValueKey('compact-shortcut-$id'),
            app: byId[id],
            label: byId[id] == null
                ? '应用不可用'
                : widget.controller.appName(byId[id]!),
            side: iconSide,
            onTap: byId[id] == null
                ? null
                : () => widget.controller.command('launch-app', value: id),
          ),
        if (showAdd)
          _CompactAddTile(
            key: ValueKey('compact-shortcut-add-${widget.item.id}'),
            side: iconSide,
            onTap: openPicker,
          ),
      ];
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: Design.px(18)),
        child: Row(
          children: [
            for (var col = 0; col < _perPage; col++) ...[
              if (col > 0) SizedBox(width: Design.px(10)),
              Expanded(
                child: col < tiles.length
                    ? tiles[col]
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: openPicker,
      child: Padding(
        padding: EdgeInsets.only(
          top: Design.px(pageCount > 1 ? 12 : 14),
          bottom: Design.px(pageCount > 1 ? 8 : 14),
        ),
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                key: ValueKey('compact-shortcuts-pager-${widget.item.id}'),
                controller: _pager,
                itemCount: pageCount,
                physics: pageCount > 1
                    ? const PageScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                onPageChanged: (index) {
                  if (_currentPage != index) {
                    setState(() => _currentPage = index);
                  }
                },
                itemBuilder: (_, pageIndex) => buildPage(pageIndex),
              ),
            ),
            if (pageCount > 1) ...[
              SizedBox(height: Design.px(4)),
              Row(
                key: ValueKey('compact-shortcuts-dots-${widget.item.id}'),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < pageCount; i++)
                    GestureDetector(
                      key: ValueKey(
                          'compact-shortcuts-dot-${widget.item.id}-$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _goToPage(i),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: Design.px(4),
                          vertical: Design.px(3),
                        ),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: Design.px(i == activePage ? 16 : 5),
                          height: Design.px(5),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(Design.px(999)),
                            color: i == activePage
                                ? s.accent
                                : s.muted.withValues(alpha: .42),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CompactAddTile extends StatelessWidget {
  final double side;
  final VoidCallback onTap;
  const _CompactAddTile({
    super.key,
    required this.side,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final radius = side * .22;
    return LiquidPress(
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(Design.px(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          highlightColor: s.accent.withValues(alpha: .20),
          hoverColor: s.accent.withValues(alpha: .08),
          focusColor: s.accent.withValues(alpha: .14),
          splashColor: s.accent.withValues(alpha: .16),
          onTap: onTap,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: side,
                  child: CustomPaint(
                    painter: DashedBorderPainter(
                      color: s.text.withValues(alpha: .22),
                      radius: radius,
                    ),
                    child: Center(
                      child: Icon(
                        Icons.add,
                        size: side * .64,
                        color: s.text.withValues(alpha: .52),
                      ),
                    ),
                  ),
                ),
                SizedBox(height: Design.px(7)),
                Text(
                  '添加',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Design.px(12.5),
                    color: s.muted,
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

class _CompactAppTile extends StatelessWidget {
  final Map<String, dynamic>? app;
  final String label;
  final double side;
  final VoidCallback? onTap;
  const _CompactAppTile({
    super.key,
    required this.app,
    required this.label,
    required this.side,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final bytes = app?['iconBytes'];
    final iconWidget = bytes is Uint8List
        ? Image.memory(
            bytes,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.apps, size: side, color: s.muted),
          )
        : Icon(Icons.apps, size: side, color: s.muted);
    return LiquidPress(
      enabled: onTap != null,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(Design.px(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          highlightColor: s.accent.withValues(alpha: .20),
          hoverColor: s.accent.withValues(alpha: .08),
          focusColor: s.accent.withValues(alpha: .14),
          splashColor: s.accent.withValues(alpha: .16),
          onTap: onTap,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: side,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(side * .22),
                    child: FittedBox(fit: BoxFit.contain, child: iconWidget),
                  ),
                ),
                SizedBox(height: Design.px(7)),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Design.px(12.5),
                    color: app == null
                        ? s.muted
                        : s.text.withValues(alpha: .85),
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

class _CompactTpms extends StatelessWidget {
  final Map<String, dynamic> native;
  const _CompactTpms({required this.native});

  // 冬季冷胎压常见 2.0~2.2 bar，仅在真正异常低/高胎压时告警，正常态全程遵循主题配色。
  static const _warnLow = 1.85;
  static const _warnHigh = 3.15;

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final warnColor = Theme.of(context).colorScheme.error;
    final fl = VehicleField.fromNative(native, 'pressureFrontLeft');
    final fr = VehicleField.fromNative(native, 'pressureFrontRight');
    final rl = VehicleField.fromNative(native, 'pressureRearLeft');
    final rr = VehicleField.fromNative(native, 'pressureRearRight');
    final anyValid = fl.valid || fr.valid || rl.valid || rr.valid;

    bool warn(VehicleField f) =>
        f.valid &&
        f.value is num &&
        ((f.value as num) < _warnLow || (f.value as num) > _warnHigh);

    Widget cell(String tag, VehicleField field, {required bool alignEnd}) {
      final isWarn = warn(field);
      final valueColor = isWarn
          ? warnColor
          : (field.valid ? s.text : s.muted);
      final valueGroup = Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            field.display(decimals: 2),
            style: TextStyle(
              fontSize: Design.px(21),
              height: 1.05,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: valueColor,
            ),
          ),
          if (field.valid) ...[
            SizedBox(width: Design.px(3)),
            Text(
              'bar',
              style: TextStyle(fontSize: Design.px(11.5), color: s.muted),
            ),
          ],
        ],
      );
      final tagWidget = Text(
        tag,
        style: TextStyle(
          fontSize: Design.px(12.5),
          fontWeight: FontWeight.w500,
          color: isWarn
              ? warnColor
              : (field.valid ? s.accent.withValues(alpha: .88) : s.muted),
        ),
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: alignEnd
            ? [
                valueGroup,
                SizedBox(width: Design.px(7)),
                tagWidget,
              ]
            : [
                tagWidget,
                SizedBox(width: Design.px(7)),
                valueGroup,
              ],
      );
    }

    // 车辆横向排布、车头朝左（俯视逆时针旋转 90°）：
    // 上排为车身右侧（左=右前，右=右后），下排为车身左侧（左=左前，右=左后）。
    // 将四角胎压读数收敛在车体两侧合理宽度内，避免紧贴卡片四角边缘。
    return Padding(
      key: const ValueKey('compact-tpms-horizontal'),
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(24), vertical: Design.px(16)),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: Design.px(320)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: cell('右前', fr, alignEnd: false),
                    ),
                  ),
                  SizedBox(width: Design.px(12)),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: cell('右后', rr, alignEnd: true),
                    ),
                  ),
                ],
              ),
              SizedBox(
                key: const ValueKey('compact-tpms-car'),
                width: Design.px(136),
                height: Design.px(60),
                child: CustomPaint(
                  painter: _MiniCarTopPainter(
                    bodyColor: s.text.withValues(alpha: .14),
                    strokeColor: s.text.withValues(alpha: .36),
                    wheelColor: s.accent.withValues(alpha: anyValid ? .90 : .35),
                    warnColor: warnColor,
                    warnWheels: [warn(fl), warn(fr), warn(rl), warn(rr)],
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: cell('左前', fl, alignEnd: false),
                    ),
                  ),
                  SizedBox(width: Design.px(12)),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: cell('左后', rl, alignEnd: true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactDoors extends StatelessWidget {
  final Map<String, dynamic> native;
  const _CompactDoors({required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final warnColor = Theme.of(context).colorScheme.error;
    final doors = VehicleDoorSnapshot.fromNative(native);
    final accent = doors.anyOpen
        ? warnColor
        : (doors.hasData ? s.accent : s.muted);
    return Padding(
      key: const ValueKey('compact-doors-horizontal'),
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(22), vertical: Design.px(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            key: const ValueKey('compact-doors-car'),
            width: Design.px(130),
            height: Design.px(58),
            child: CustomPaint(
              painter: _MiniCarTopPainter(
                bodyColor: s.text.withValues(alpha: .14),
                strokeColor: s.text.withValues(alpha: .36),
                wheelColor: s.accent.withValues(alpha: doors.hasData ? .45 : .24),
                warnColor: warnColor,
                doors: doors,
              ),
            ),
          ),
          SizedBox(width: Design.px(20)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: Design.px(9),
                      height: Design.px(9),
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: .45),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: Design.px(9)),
                    Expanded(
                      child: Text(
                        doors.statusLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: Design.px(19),
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                          color: doors.anyOpen ? accent : s.text,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: Design.px(7)),
                Text(
                  doors.hasData
                      ? (doors.tailgate == true
                          ? '尾门已开启'
                          : (doors.hood == true ? '机舱盖已开启' : '尾门与机舱盖正常'))
                      : '连接车辆后自动同步',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.px(13), color: s.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactClockWeather extends StatefulWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;
  const _CompactClockWeather({required this.controller, required this.native});

  @override
  State<_CompactClockWeather> createState() => _CompactClockWeatherState();
}

class _CompactClockWeatherState extends State<_CompactClockWeather> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final weather = WeatherSnapshot.fromNative(widget.native);
    final now = DateTime.now();
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final time =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final date = '${now.month}月${now.day}日 · ${weekdays[now.weekday - 1]}';

    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(s.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(s.radius),
        highlightColor: s.accent.withValues(alpha: .12),
        hoverColor: s.accent.withValues(alpha: .05),
        focusColor: s.accent.withValues(alpha: .08),
        splashColor: s.accent.withValues(alpha: .10),
        onTap: () => showWeatherDetails(context, widget.controller),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: Design.px(24), vertical: Design.px(18)),
          child: Row(children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    time,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: Design.px(42),
                      height: 1.0,
                      fontWeight: FontWeight.w200,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: s.text,
                    ),
                  ),
                  SizedBox(height: Design.px(8)),
                  Text(
                    date,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: Design.px(14), color: s.muted),
                  ),
                ],
              ),
            ),
            SizedBox(width: Design.px(16)),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  WeatherIcon(
                      condition: weather.condition,
                      night: weather.night,
                      size: Design.px(34),
                      color: s.accent),
                  SizedBox(width: Design.px(8)),
                  Text(
                    weather.available ? '${weather.temperature}°' : '—°',
                    style: TextStyle(
                      fontSize: Design.px(28),
                      fontWeight: FontWeight.w300,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: s.text,
                    ),
                  ),
                ]),
                SizedBox(height: Design.px(6)),
                Text(
                  weather.available
                      ? '${weather.city} · ${weather.description}'
                      : '天气暂未更新',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.px(13), color: s.muted),
                ),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}

class _CompactVehicle extends StatelessWidget {
  final Map<String, dynamic> native;
  const _CompactVehicle({required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    // Vehicle demo modes publish simulated telemetry under the same keys.
    final live = native['demo'] == true ? <String, dynamic>{} : native;
    final range = VehicleCardReading.fromNative(live, 'range');
    final battery = VehicleCardReading.fromNative(live, 'batteryPercent');
    final fuel = VehicleCardReading.fromNative(live, 'fuelPercent');
    final odo = VehicleCardReading.fromNative(live, 'odometer');
    final powertrain = detectPowertrain(native);
    final readings = switch (powertrain) {
      PowertrainType.phev => [('电量', battery), ('油量', fuel)],
      PowertrainType.ev => [('电量', battery)],
      PowertrainType.ice => [('油量', fuel)],
    };

    return Padding(
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(24), vertical: Design.px(18)),
      child: Row(children: [
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('综合续航',
                  style: TextStyle(fontSize: Design.px(13), color: s.muted)),
              SizedBox(height: Design.px(4)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    range.display,
                    style: TextStyle(
                      fontSize: Design.px(36),
                      fontWeight: FontWeight.w300,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: s.text,
                    ),
                  ),
                  SizedBox(width: Design.px(5)),
                  Text('km',
                      style: TextStyle(fontSize: Design.px(14), color: s.muted)),
                ],
              ),
              SizedBox(height: Design.px(4)),
              Text(
                '总里程 ${odo.available ? '${odo.display} km' : '—'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: Design.px(12.5), color: s.muted),
              ),
            ],
          ),
        ),
        SizedBox(width: Design.px(16)),
        Container(
          padding: EdgeInsets.symmetric(
              horizontal: Design.px(18), vertical: Design.px(12)),
          decoration: BoxDecoration(
            color: s.accent.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(Design.px(14)),
            border: Border.all(color: s.accent.withValues(alpha: .3)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < readings.length; i++) ...[
              if (i > 0) SizedBox(width: Design.px(16)),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text(readings[i].$1,
                    style: TextStyle(fontSize: Design.px(12), color: s.muted)),
                SizedBox(height: Design.px(2)),
                Text(
                  readings[i].$2.available ? '${readings[i].$2.display}%' : '—',
                  key: ValueKey('compact-vehicle-${readings[i].$1}'),
                  style: TextStyle(
                    fontSize: Design.px(22),
                    fontWeight: FontWeight.w600,
                    color: s.accent,
                  ),
                ),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Clean horizontal top-view car silhouette (front facing LEFT) used by compact
/// TPMS and Door cards to maximize horizontal card real estate.
class _MiniCarTopPainter extends CustomPainter {
  final Color bodyColor;
  final Color strokeColor;
  final Color wheelColor;
  final Color warnColor;
  final List<bool> warnWheels;
  final VehicleDoorSnapshot? doors;

  const _MiniCarTopPainter({
    required this.bodyColor,
    required this.strokeColor,
    required this.wheelColor,
    required this.warnColor,
    this.warnWheels = const [false, false, false, false],
    this.doors,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Realistic top-down coupe-SUV body (~2.25:1) facing LEFT (front nose on left,
    // sculpted hood, side mirrors, wider athletic rear haunches on right).
    final bodyPath = Path()
      ..moveTo(w * .05, h * .50)
      ..cubicTo(w * .05, h * .24, w * .12, h * .15, w * .26, h * .14)
      ..lineTo(w * .74, h * .14)
      ..cubicTo(w * .88, h * .14, w * .95, h * .22, w * .95, h * .50)
      ..cubicTo(w * .95, h * .78, w * .88, h * .86, w * .74, h * .86)
      ..lineTo(w * .26, h * .86)
      ..cubicTo(w * .12, h * .85, w * .05, h * .76, w * .05, h * .50)
      ..close();
    canvas.drawPath(bodyPath, Paint()..color = bodyColor);
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Side mirrors (top = right mirror, bottom = left mirror) for instant left-front readability
    final mirrorPaint = Paint()..color = strokeColor.withValues(alpha: .62);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .30, h * .05, w * .055, h * .085),
        Radius.circular(h * .04),
      ),
      mirrorPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .30, h * .865, w * .055, h * .085),
        Radius.circular(h * .04),
      ),
      mirrorPaint,
    );

    // Left-facing LED DRL front headlights + subtle right rear light bar
    final headlightPaint = Paint()
      ..color = strokeColor.withValues(alpha: .82)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * .085, h * .27),
      Offset(w * .135, h * .21),
      headlightPaint,
    );
    canvas.drawLine(
      Offset(w * .085, h * .73),
      Offset(w * .135, h * .79),
      headlightPaint,
    );
    canvas.drawLine(
      Offset(w * .925, h * .26),
      Offset(w * .925, h * .74),
      Paint()
        ..color = strokeColor.withValues(alpha: .42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );

    // Swept front windshield (left), panoramic roof (center), and rear glass (right)
    final windshield = Path()
      ..moveTo(w * .26, h * .24)
      ..lineTo(w * .43, h * .21)
      ..lineTo(w * .43, h * .79)
      ..lineTo(w * .26, h * .76)
      ..close();
    canvas.drawPath(
      windshield,
      Paint()..color = strokeColor.withValues(alpha: .32),
    );
    final roof = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .45, h * .23, w * .22, h * .54),
      Radius.circular(h * .08),
    );
    canvas.drawRRect(
      roof,
      Paint()..color = strokeColor.withValues(alpha: .16),
    );
    final rearGlass = Path()
      ..moveTo(w * .69, h * .22)
      ..lineTo(w * .83, h * .26)
      ..lineTo(w * .83, h * .74)
      ..lineTo(w * .69, h * .78)
      ..close();
    canvas.drawPath(
      rearGlass,
      Paint()..color = strokeColor.withValues(alpha: .26),
    );

    // 4 horizontal wheels (index order: 0=FL bottom-left, 1=FR top-left, 2=RL bottom-right, 3=RR top-right)
    final wheelW = w * .19;
    final wheelH = h * .125;
    final positions = [
      Rect.fromLTWH(w * .16, h * .86, wheelW, wheelH), // FL (左前 = 左下)
      Rect.fromLTWH(w * .16, h * .015, wheelW, wheelH), // FR (右前 = 左上)
      Rect.fromLTWH(w * .64, h * .86, wheelW, wheelH), // RL (左后 = 右下)
      Rect.fromLTWH(w * .64, h * .015, wheelW, wheelH), // RR (右后 = 右上)
    ];
    for (var i = 0; i < 4; i++) {
      final warn = i < warnWheels.length && warnWheels[i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(positions[i], Radius.circular(wheelH * .45)),
        Paint()..color = warn ? warnColor : wheelColor,
      );
    }

    // Highlight open doors / hood (left) / tailgate (right)
    final d = doors;
    if (d != null) {
      final openPaint = Paint()
        ..color = warnColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round;
      if (d.frontLeft == true) {
        canvas.drawLine(
          Offset(w * .34, h * .84),
          Offset(w * .46, h * .98),
          openPaint,
        );
      }
      if (d.frontRight == true) {
        canvas.drawLine(
          Offset(w * .34, h * .16),
          Offset(w * .46, h * .02),
          openPaint,
        );
      }
      if (d.rearLeft == true) {
        canvas.drawLine(
          Offset(w * .55, h * .84),
          Offset(w * .66, h * .98),
          openPaint,
        );
      }
      if (d.rearRight == true) {
        canvas.drawLine(
          Offset(w * .55, h * .16),
          Offset(w * .66, h * .02),
          openPaint,
        );
      }
      if (d.hood == true) {
        canvas.drawLine(
          Offset(w * .05, h * .28),
          Offset(w * .05, h * .72),
          openPaint,
        );
      }
      if (d.tailgate == true) {
        canvas.drawLine(
          Offset(w * .95, h * .28),
          Offset(w * .95, h * .72),
          openPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniCarTopPainter old) =>
      old.bodyColor != bodyColor ||
      old.strokeColor != strokeColor ||
      old.wheelColor != wheelColor ||
      old.warnColor != warnColor ||
      old.doors != doors ||
      old.warnWheels.toString() != warnWheels.toString();
}

/// Modal library for adding compact cards to the Negative-One bottom strip.
Future<void> showCompactWidgetLibrary(
        BuildContext context, LauncherController c, {int? targetSlot}) =>
    showLauncherSheet<void>(
      context,
      title: '添加负一屏紧凑卡片',
      subtitle: '四等分底部栏 · 已选 ${c.minusOne.items.length} / ${MinusOneConfig.maxItems} 张',
      closeLabel: '关闭紧凑卡片库',
      width: Design.dz(920),
      height: Design.dz(620),
      glowType: 'shortcuts',
      builder: (context) => AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final remainingSlots =
              math.max(0, MinusOneConfig.maxItems - c.minusOne.items.length);
          final s = SurfaceStyle.of(context);
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  remainingSlots > 0
                      ? '四等分工整排布，还可添加 $remainingSlots 张紧凑卡片'
                      : '底部 4 个位置已满，请先移除一张卡片后再添加',
                  style: TextStyle(fontSize: Design.dz(14), color: s.muted),
                ),
                SizedBox(height: Design.dz(18)),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: Design.dz(14),
                  crossAxisSpacing: Design.dz(14),
                  childAspectRatio: 3.1,
                  children: [
                    for (final spec in compactWidgetSpecs)
                      _CompactLibraryTile(
                        spec: spec,
                        enabled: remainingSlots > 0,
                        onTap: () {
                          if (c.addCompactWidget(spec.type,
                              targetSlot: targetSlot)) {
                            Navigator.pop(context);
                          } else {
                            showLauncherToast(context, '底部 4 个位置已满，请先移除一张卡片');
                          }
                        },
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );

class _CompactLibraryTile extends StatelessWidget {
  final CompactWidgetSpec spec;
  final bool enabled;
  final VoidCallback onTap;
  const _CompactLibraryTile({
    required this.spec,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final radius = BorderRadius.circular(s.controlRadius);
    final tile = Material(
      color: s.liquidGlass
          ? Colors.transparent
          : (s.nocturne ? s.text.withValues(alpha: .04) : s.soft),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: s.liquidGlass
            ? BorderSide.none
            : BorderSide(color: enabled ? s.edge : s.edge.withValues(alpha: .35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('add-compact-${spec.type}'),
        onTap: onTap,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: Design.dz(18), vertical: Design.dz(14)),
            child: Row(children: [
              Container(
                width: Design.dz(44),
                height: Design.dz(44),
                decoration: BoxDecoration(
                  color: s.accent.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(Design.dz(12)),
                ),
                child: Center(
                  child: UniIcon(cardSymbol(spec.type),
                      size: Design.dz(22), color: s.accent),
                ),
              ),
              SizedBox(width: Design.dz(14)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      spec.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Design.dz(16),
                        fontWeight: FontWeight.w500,
                        color: s.text,
                      ),
                    ),
                    SizedBox(height: Design.dz(4)),
                    Text(
                      spec.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: Design.dz(12.5), color: s.muted),
                    ),
                  ],
                ),
              ),
              SizedBox(width: Design.dz(10)),
              UniIcon('plus',
                  size: Design.dz(22),
                  color: enabled ? s.accent : s.muted),
            ]),
          ),
        ),
      ),
    );
    return LiquidPress(
      child: s.liquidGlass
          ? LiquidMaterial(radius: radius, shadow: false, child: tile)
          : tile,
    );
  }
}

/// Picker dialog for selecting apps in a compact shortcuts card (shares the
/// exact same picker, capacity, and backing data as the normal shortcuts card).
Future<void> showCompactShortcutPicker(
  BuildContext context,
  LauncherController controller,
  CompactWidgetItem item,
) async {
  final initial = item.shortcutApps.isNotEmpty
      ? item.shortcutApps
      : controller.sharedShortcutApps;
  final chosen = await showSharedShortcutPicker(
    context,
    controller,
    initial: initial,
  );
  if (chosen != null) {
    await controller.setCompactShortcutApps(item.id, chosen);
  }
}
