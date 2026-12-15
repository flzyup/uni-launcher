import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../model/minus_one_layout.dart';
import '../model/simulation_mode.dart';
import '../model/traffic_light.dart';
import '../model/vehicle_card_data.dart';
import '../model/vehicle_data.dart';
import '../model/weather_condition.dart';
import '../platform/uni_log.dart';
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
import 'music_app_picker.dart';
import 'native_slice_builder.dart';
import 'shortcut_grid_picker.dart';
import 'traffic_light_card.dart';
import 'uni_icon.dart';
import 'weather_details_sheet.dart';
import 'weather_icon.dart';
import '../l10n/uni_l10n.dart';

/// Compact card rendered inside the Negative-One bottom strip (~158px height).
class CompactWidgetCard extends StatelessWidget {
  final CompactWidgetItem item;
  final LauncherController controller;
  final bool editing;

  /// 3D 车模铺在卡片后面时，玻璃底板变透，车身从卡片里透出来，文字保持实色。
  final bool seeThrough;
  const CompactWidgetCard({
    super.key,
    required this.item,
    required this.controller,
    this.editing = false,
    this.seeThrough = false,
  });

  static Object? _selectForCompact(String type, Map<String, dynamic> native) {
    final vehicle = native['vehicle'];
    final vMap = vehicle is Map ? vehicle : null;
    final vFields = vMap?['fields'] is Map ? vMap!['fields'] as Map : null;
    switch (type) {
      case 'trafficLight':
        final nav = native['navigation'];
        final navMap = nav is Map ? nav : null;
        return [
          native['demo'],
          native['trafficLights'],
          navMap?['package'],
          navMap?['label'],
          navMap?['installed'],
          native['appNames'],
        ];
      case 'music':
        final m = native['media'];
        final mMap = m is Map ? m : null;
        return [
          native['mediaDemo'],
          mMap?['playing'],
          mMap?['title'],
          mMap?['artist'],
          mMap?['artwork'],
          mMap?['canToggle'],
          mMap?['canPrevious'],
          mMap?['canNext'],
          mMap?['available'],
          mMap?['actionCaps'],
          mMap?['favorited'],
          mMap?['playMode'],
        ];
      case 'mediaSources':
        final m = native['media'];
        final mMap = m is Map ? m : null;
        return [
          native['demo'],
          native['mediaDemo'],
          mMap?['carSourceType'],
          mMap?['source'],
          mMap?['available'],
          mMap?['cached'],
        ];
      case 'shortcuts':
        return [native['apps'], native['appNames']];
      case 'tpms':
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['pressureFrontLeft'],
          vFields?['pressureFrontRight'],
          vFields?['pressureRearLeft'],
          vFields?['pressureRearRight'],
        ];
      case 'doors':
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['doorFrontLeft'],
          vFields?['doorFrontRight'],
          vFields?['doorRearLeft'],
          vFields?['doorRearRight'],
          vFields?['tailgateOpen'],
          vFields?['hoodOpen'],
        ];
      case 'vehicle':
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['range'],
          vFields?['electricRange'],
          vFields?['batteryPercent'],
          vFields?['fuelPercent'],
          vFields?['odometer'],
        ];
      case 'clockWeather':
        return [native['demo'], native['weather']];
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final content = IgnorePointer(
        ignoring: editing,
        child: NativeSliceBuilder(
          valueListenable: controller.native,
          select: (native) => _selectForCompact(item.type, native),
          builder: (context, native) => switch (item.type) {
            'trafficLight' => _CompactTrafficLight(
                controller: controller, native: native, editing: editing),
            'music' => _CompactMusic(controller: controller, native: native),
            'mediaSources' =>
              _CompactMediaSources(controller: controller, native: native),
            'shortcuts' => _CompactShortcuts(
                item: item, controller: controller, native: native),
            'tpms' => _CompactTpms(native: native),
            'doors' => _CompactDoors(native: native),
            'clockWeather' => _CompactClockWeather(
                controller: controller, native: native),
            'vehicle' => _CompactVehicle(native: native),
            _ => const SizedBox.shrink(),
          },
        ));
    final plate = GlassSurface(
      card: true,
      padding: EdgeInsets.zero,
      borderColor: editing ? s.accent.withValues(alpha: .55) : null,
      child: seeThrough ? const SizedBox.expand() : content,
    );
    if (!seeThrough) return plate;
    return Stack(fit: StackFit.expand, children: [
      Positioned.fill(
        child: IgnorePointer(
          child: Opacity(opacity: 0.42, child: plate),
        ),
      ),
      content,
    ]);
  }
}

class _CompactMediaSources extends StatelessWidget {
  final LauncherController controller;
  final Map<String, dynamic> native;

  const _CompactMediaSources({required this.controller, required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final media = mapOf(native['media']);
    final carSource = media['carSourceType'];
    final source = media['available'] == true && media['cached'] != true
        ? media['source']
        : null;
    final selected = switch (carSource) {
      1 || 7 => 'usb',
      2 => 'bluetooth',
      3 || 4 => 'radio',
      _ when source == 'com.android.bluetooth' => 'bluetooth',
      _ when source is String &&
          source.isNotEmpty &&
          source != 'ecarx.xsf.mediacenter' &&
          source != 'com.tencent.wecarflow' &&
          source != 'com.ecarx.multimedia' =>
        'online',
      _ => '',
    };

    const items = <(String id, String label, IconData icon)>[
      ('bluetooth', '蓝牙音乐', Icons.bluetooth_rounded),
      ('online', '在线音乐', Icons.music_note_rounded),
      ('usb', 'USB', Icons.usb_rounded),
      ('radio', '收音机', Icons.radio_rounded),
    ];
    final tileRadius = BorderRadius.circular(Design.px(14));
    final badgeRadius = BorderRadius.circular(Design.px(10));

    Widget sourceTile(String id, String label, IconData icon) {
      final active = selected == id;
      final onTap = id == 'online'
          ? () async {
              // 和另外三路一样是切通道：回到在线音乐并续播上次的播放器。
              // 没有可续的（还没听过、播放器也没装）才让用户挑一个。
              UniLog.event(UniLogTags.ui, '命令下发',
                  fields: {'action': 'resume-online-media-source'});
              final resumed =
                  await controller.gateway.resumeOnlineMediaSource();
              if (!resumed && context.mounted) {
                showMusicPicker(context, controller, quickSwitch: true);
              }
            }
          : () => controller.command('open-native-media-source', value: id);
      final activeFg = s.dark ? s.tintedText : s.accent;
      final tileBg = active
          ? s.accent.withValues(alpha: s.nocturne ? .24 : (s.dark ? .20 : .14))
          : (s.liquidGlass
              ? Colors.white.withValues(alpha: s.dark ? .035 : .22)
              : s.text.withValues(alpha: s.nocturne ? .045 : .04));
      final tileBorder = active
          ? s.accent.withValues(alpha: s.dark ? .82 : .74)
          : (s.liquidGlass
              ? Colors.white.withValues(alpha: s.dark ? .13 : .54)
              : s.text.withValues(alpha: s.dark ? .09 : .08));
      final badgeBg = active
          ? s.accent.withValues(alpha: s.dark ? .28 : .18)
          : (s.liquidGlass
              ? Colors.white.withValues(alpha: s.dark ? .06 : .34)
              : s.text.withValues(alpha: s.dark ? .08 : .06));
      final iconColor =
          active ? activeFg : s.text.withValues(alpha: s.dark ? .82 : .78);

      return Expanded(
        child: Semantics(
          key: ValueKey('compact-media-source-$id'),
          button: true,
          selected: active,
          label: l10n(label),
          child: LiquidPress(
            borderRadius: tileRadius,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: tileBg,
                borderRadius: tileRadius,
                border: Border.all(color: tileBorder, width: active ? 1.3 : 1),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: tileRadius,
                  splashColor: s.accent.withValues(alpha: .16),
                  highlightColor: s.accent.withValues(alpha: .08),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(4), vertical: Design.px(7)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: Design.px(36),
                          height: Design.px(36),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: badgeRadius,
                          ),
                          alignment: Alignment.center,
                          child: Icon(icon, size: Design.px(20), color: iconColor),
                        ),
                        SizedBox(height: Design.px(7)),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(l10n(label),
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: active ? s.text : s.muted,
                              fontWeight:
                                  active ? FontWeight.w600 : FontWeight.w500,
                              fontSize: Design.px(13),
                              height: 1.15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(14), vertical: Design.px(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) SizedBox(width: Design.px(8)),
            sourceTile(items[i].$1, items[i].$2, items[i].$3),
          ],
        ],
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
    final caps = mapOf(media['actionCaps']);
    final supportsFavorite = caps['favorite'] == true;
    final supportsPlayMode = caps['playMode'] == true;
    final rawFavorited = media['favorited'];
    final bool? favorited = rawFavorited is bool ? rawFavorited : null;
    final favFilled = favorited == true;
    final favKnown = favorited != null;
    final rawPlayMode = media['playMode'];
    final String? playMode =
        rawPlayMode is String && rawPlayMode.isNotEmpty ? rawPlayMode : null;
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
              horizontal: Design.px(18), vertical: Design.px(14)),
          child: Row(children: [
            SizedBox.square(
              dimension: Design.px(96),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Design.px(16)),
                child: MediaArtwork(media: media, demo: demo),
              ),
            ),
            SizedBox(width: Design.px(16)),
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
                      fontWeight: FontWeight.w600,
                      color: s.text,
                    ),
                  ),
                  SizedBox(height: Design.px(3)),
                  MarqueeText(
                    key: const ValueKey('compact-music-artist'),
                    data: artist,
                    style: TextStyle(
                      fontSize: Design.px(14),
                      height: 1.18,
                      color: s.muted,
                    ),
                  ),
                  SizedBox(height: Design.px(12)),
                  LayoutBuilder(
                    builder: (context, ctrlBox) {
                      final fit = ctrlBox.maxWidth > 0 &&
                              ctrlBox.maxWidth < Design.px(274)
                          ? (ctrlBox.maxWidth / Design.px(274)).clamp(0.65, 1.0)
                          : 1.0;
                      final wingGap = Design.px(16 * fit);
                      final sideBtnSize = Design.px(42 * fit);
                      final sideIconSize = Design.px(28 * fit);
                      final transport = Row(
                        key: const ValueKey('compact-music-transport'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _CompactMediaBtn(
                            key: const ValueKey('compact-music-prev'),
                            icon: Icons.skip_previous_rounded,
                            label: '上一首',
                            scale: fit,
                            onTap: () => controller.command('previous'),
                          ),
                          SizedBox(width: Design.px(12 * fit)),
                          _CompactMediaBtn(
                            key: const ValueKey('compact-music-toggle'),
                            icon: playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            label: l10n(playing ? '暂停' : '播放'),
                            playing: playing,
                            primary: true,
                            scale: fit,
                            onTap: () => controller.command('toggle-play'),
                          ),
                          SizedBox(width: Design.px(12 * fit)),
                          _CompactMediaBtn(
                            key: const ValueKey('compact-music-next'),
                            icon: Icons.skip_next_rounded,
                            label: '下一首',
                            scale: fit,
                            onTap: () => controller.command('next'),
                          ),
                        ],
                      );
                      return Row(
                        key: const ValueKey('compact-music-controls'),
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: supportsFavorite
                                  ? Padding(
                                      padding: EdgeInsets.only(right: wingGap),
                                      child: IconAction(
                                        key: const ValueKey(
                                            'compact-music-favorite'),
                                        icon: favFilled
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                        label: l10n(favFilled ? '取消收藏' : '收藏'),
                                        size: sideBtnSize,
                                        iconSize: sideIconSize,
                                        framed: false,
                                        foregroundColor: favFilled
                                            ? s.accent
                                            : favKnown
                                                ? s.muted
                                                : s.disabled,
                                        onTap: () => controller
                                            .command('favorite-toggle'),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                          transport,
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: supportsPlayMode
                                  ? Padding(
                                      padding: EdgeInsets.only(left: wingGap),
                                      child: IconAction(
                                        key: const ValueKey(
                                            'compact-music-play-mode'),
                                        icon: switch (playMode) {
                                          'REPEAT_ONE' => Icons.repeat_one,
                                          'SHUFFLE' => Icons.shuffle,
                                          _ => Icons.repeat,
                                        },
                                        label: l10n(switch (playMode) {
                                          'REPEAT_ONE' => '播放模式：单曲',
                                          'SHUFFLE' => '播放模式：随机',
                                          _ => '播放模式：顺序',
                                        }),
                                        size: sideBtnSize,
                                        iconSize: sideIconSize,
                                        framed: false,
                                        foregroundColor: playMode == null
                                            ? s.disabled
                                            : s.muted,
                                        onTap: () => controller
                                            .command('play-mode-toggle'),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                        ],
                      );
                    },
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
  final double scale;
  final VoidCallback onTap;
  const _CompactMediaBtn({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.playing = false,
    this.scale = 1.0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final size = Design.px((primary ? 50 : 42) * scale);
    if (primary) {
      return DesignPlayButton(
        playing: playing,
        onTap: onTap,
        size: size,
        iconSize: Design.px(28 * scale),
      );
    }
    return DesignCircleButton(
      icon: icon,
      label: l10n(label),
      onTap: onTap,
      size: size,
      iconSize: Design.px(24 * scale),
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
  final ValueNotifier<int> _currentPage = ValueNotifier<int>(0);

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
    if (_currentPage.value >= nextPages) {
      final clamped = nextPages - 1;
      _currentPage.value = clamped;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pager.hasClients) _pager.jumpToPage(clamped);
      });
    }
  }

  @override
  void dispose() {
    _currentPage.dispose();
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
    final selected = _selectedIds(widget.item);
    final selectedSet = selected.toSet();
    final byId = <String, Map<String, dynamic>>{};
    if (selectedSet.isNotEmpty && widget.native['apps'] is List) {
      for (final raw in widget.native['apps'] as List) {
        if (raw is! Map) continue;
        final id = raw['id'];
        if (id is! String || !selectedSet.contains(id)) continue;
        if (raw['enabled'] == false || raw['launchable'] == false) continue;
        byId[id] = raw is Map<String, dynamic>
            ? raw
            : Map<String, dynamic>.from(raw);
        if (byId.length == selectedSet.length) break;
      }
    }
    final pageCount = _pageCountFor(selected.length);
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
            label: l10n(byId[id] == null
                ? '应用不可用'
                : widget.controller.appName(byId[id]!)),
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
                  if (_currentPage.value != index) {
                    _currentPage.value = index;
                  }
                },
                itemBuilder: (_, pageIndex) => buildPage(pageIndex),
              ),
            ),
            if (pageCount > 1) ...[
              SizedBox(height: Design.px(4)),
              ValueListenableBuilder<int>(
                valueListenable: _currentPage,
                builder: (context, current, _) {
                  final activePage = current.clamp(0, pageCount - 1);
                  return Row(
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
                                borderRadius:
                                    BorderRadius.circular(Design.px(999)),
                                color: i == activePage
                                    ? s.accent
                                    : s.muted.withValues(alpha: .42),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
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
    final cachePx =
        (side * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 160);
    final iconWidget = bytes is Uint8List
        ? Image.memory(
            bytes,
            width: side,
            height: side,
            fit: BoxFit.contain,
            cacheWidth: cachePx,
            gaplessPlayback: true,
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
                    child: iconWidget,
                  ),
                ),
                SizedBox(height: Design.px(7)),
                Text(l10n(label),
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
          Text(l10n(field.display(decimals: 2)),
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
      final tagWidget = Text(l10n(tag),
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
                      child: Text(l10n(doors.statusLabel),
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
                Text(l10n(doors.hasData
                      ? (doors.tailgate == true
                          ? '尾门已开启'
                          : (doors.hood == true ? '机舱盖已开启' : '尾门与机舱盖正常'))
                      : '连接车辆后自动同步'),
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

class _CompactClockWeatherState extends State<_CompactClockWeather>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _tickersEnabled = true;
  bool _foreground = true;
  int _lastMinuteKey = -1;

  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_tickersEnabled != enabled || _timer == null) {
      _tickersEnabled = enabled;
      _syncTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    _foreground = visible;
    _syncTimer();
    if (_foreground && _tickersEnabled && mounted) _checkMinute();
  }

  void _checkMinute() {
    final now = DateTime.now();
    final key = now.hour * 60 + now.minute;
    if (key != _lastMinuteKey) {
      setState(() => _lastMinuteKey = key);
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_tickersEnabled || !_foreground) return;
    final now = DateTime.now();
    _lastMinuteKey = now.hour * 60 + now.minute;
    final msUntilNextMinute =
        (60 - now.second) * 1000 - now.millisecond + 50;
    _timer = Timer(Duration(milliseconds: msUntilNextMinute.clamp(50, 60100)),
        () {
      if (!mounted) return;
      _checkMinute();
      _syncTimer();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final weather = WeatherSnapshot.fromNative(widget.native);
    final now = DateTime.now();
    _lastMinuteKey = now.hour * 60 + now.minute;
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
              horizontal: Design.px(22), vertical: Design.px(12)),
          child: Row(children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n(time),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: Design.px(44),
                      height: 1.0,
                      fontWeight: FontWeight.w200,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: s.text,
                    ),
                  ),
                  SizedBox(height: Design.px(10)),
                  Text(l10n(date),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Design.px(17),
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: s.text.withValues(alpha: .78),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: Design.px(14)),
            Container(
              width: Design.px(1),
              height: Design.px(56),
              color: s.text.withValues(alpha: .12),
            ),
            SizedBox(width: Design.px(14)),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    WeatherIcon(
                        condition: weather.condition,
                        night: weather.night,
                        size: Design.px(42),
                        color: s.accent),
                    SizedBox(width: Design.px(8)),
                    Text(l10n(weather.available ? '${weather.temperature}°' : '—°'),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: Design.px(38),
                        height: 1.0,
                        fontWeight: FontWeight.w300,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: s.text,
                      ),
                    ),
                  ]),
                  SizedBox(height: Design.px(10)),
                  Text(l10n(weather.available
                        ? '${weather.city} · ${weather.description}'
                        : '天气暂未更新'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: Design.px(17),
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: s.text.withValues(alpha: .78),
                    ),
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

class _CompactVehicle extends StatelessWidget {
  final Map<String, dynamic> native;
  const _CompactVehicle({required this.native});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final demo = native['demo'] == true;
    final range = VehicleCardReading.fromNative(native, 'range');
    final electricRange =
        VehicleCardReading.fromNative(native, 'electricRange');
    final battery = VehicleCardReading.fromNative(native, 'batteryPercent');
    final fuel = VehicleCardReading.fromNative(native, 'fuelPercent');
    final odo = VehicleCardReading.fromNative(native, 'odometer');

    final hasBattery = battery.available || electricRange.available;
    final hasFuel = fuel.available;
    final isPhev = hasBattery && (hasFuel || demo);

    final double? totalRangeKm =
        range.available ? range.value : (demo ? 418.0 : null);
    final double? evRangeKm = electricRange.available
        ? electricRange.value
        : (demo && hasBattery
            ? 68.0
            : (hasBattery && !hasFuel ? totalRangeKm : null));
    final double? fuelRangeKm = (isPhev &&
            totalRangeKm != null &&
            evRangeKm != null &&
            totalRangeKm >= evRangeKm)
        ? (totalRangeKm - evRangeKm)
        : (hasFuel || !hasBattery ? totalRangeKm : null);

    final double? batteryPct =
        battery.available ? battery.value : (demo ? 76.0 : null);
    final double? fuelPct =
        fuel.available ? fuel.value : (demo ? 56.0 : null);

    final String evValueText = evRangeKm != null
        ? '${evRangeKm.round()} km'
        : (batteryPct != null ? '${batteryPct.round()}%' : '—');
    final String fuelValueText = fuelRangeKm != null
        ? '${fuelRangeKm.round()} km'
        : (fuelPct != null ? '${fuelPct.round()}%' : '—');

    const activeGreen = Color(0xFF22C55E);
    const lowWarnAmber = Color(0xFFF97316);
    final fuelBarColor =
        s.dark ? const Color(0xFFCBD5E1) : const Color(0xFF0EA5E9);

    Widget energyBar({
      required Key key,
      required IconData icon,
      required String label,
      required String valueText,
      required double? percent,
      required Color barColor,
    }) {
      final low = percent != null && percent <= 15.0;
      final fillColor = low ? lowWarnAmber : barColor;
      final fraction = ((percent ?? 0.0) / 100.0).clamp(0.0, 1.0);
      return Container(
        key: key,
        padding: EdgeInsets.symmetric(
            horizontal: Design.px(11), vertical: Design.px(8)),
        decoration: BoxDecoration(
          color: s.text.withValues(alpha: s.dark ? .055 : .045),
          borderRadius: BorderRadius.circular(Design.px(11)),
          border: Border.all(
            color: s.text.withValues(alpha: s.dark ? .10 : .09),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: Design.px(14), color: fillColor),
                SizedBox(width: Design.px(5)),
                Flexible(
                  child: Text(
                    l10n(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Design.px(12),
                      color: s.muted,
                    ),
                  ),
                ),
                SizedBox(width: Design.px(6)),
                Text(
                  l10n(valueText),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: Design.px(15.5),
                    height: 1.05,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: s.text,
                  ),
                ),
              ],
            ),
            SizedBox(height: Design.px(6)),
            SizedBox(
              height: Design.px(4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Design.px(2.5)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: s.text.withValues(alpha: .14)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fraction,
                      child: ColoredBox(color: fillColor),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final totalDisplay = totalRangeKm != null
        ? totalRangeKm.round().toString()
        : l10n(range.display);

    return Padding(
      key: const ValueKey('compact-vehicle-card'),
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(20), vertical: Design.px(14)),
      child: Row(children: [
        Expanded(
          flex: 10,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n('综合续航'),
                  style: TextStyle(fontSize: Design.px(12.5), color: s.muted)),
              SizedBox(height: Design.px(4)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      totalDisplay,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Design.px(34),
                        height: 1.05,
                        fontWeight: FontWeight.w300,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: s.text,
                      ),
                    ),
                  ),
                  SizedBox(width: Design.px(4)),
                  Text('km',
                      style:
                          TextStyle(fontSize: Design.px(13), color: s.muted)),
                ],
              ),
              SizedBox(height: Design.px(5)),
              Text(
                l10n('总里程 ${odo.available ? '${odo.display} km' : '—'}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: Design.px(12), color: s.muted),
              ),
            ],
          ),
        ),
        SizedBox(width: Design.px(12)),
        Container(
          width: Design.px(1),
          height: Design.px(88),
          color: s.text.withValues(alpha: .12),
        ),
        SizedBox(width: Design.px(14)),
        Expanded(
          flex: 12,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isPhev) ...[
                energyBar(
                  key: const ValueKey('compact-vehicle-ev'),
                  icon: Icons.bolt_rounded,
                  label: '纯电',
                  valueText: evValueText,
                  percent: batteryPct,
                  barColor: activeGreen,
                ),
                SizedBox(height: Design.px(8)),
                energyBar(
                  key: const ValueKey('compact-vehicle-fuel'),
                  icon: Icons.local_gas_station_rounded,
                  label: '燃油',
                  valueText: fuelValueText,
                  percent: fuelPct,
                  barColor: fuelBarColor,
                ),
              ] else if (hasBattery)
                energyBar(
                  key: const ValueKey('compact-vehicle-ev'),
                  icon: Icons.bolt_rounded,
                  label: '纯电',
                  valueText: evValueText,
                  percent: batteryPct,
                  barColor: activeGreen,
                )
              else
                energyBar(
                  key: const ValueKey('compact-vehicle-fuel'),
                  icon: Icons.local_gas_station_rounded,
                  label: '燃油',
                  valueText: fuelValueText,
                  percent: fuelPct,
                  barColor: activeGreen,
                ),
            ],
          ),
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
      !listEquals(old.warnWheels, warnWheels);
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
                Text(l10n(remainingSlots > 0
                      ? '四等分工整排布，还可添加 $remainingSlots 张紧凑卡片'
                      : '底部 4 个位置已满，请先移除一张卡片后再添加'),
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
                    Text(l10n(spec.label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Design.dz(16),
                        fontWeight: FontWeight.w500,
                        color: s.text,
                      ),
                    ),
                    SizedBox(height: Design.dz(4)),
                    Text(l10n(spec.description),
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
