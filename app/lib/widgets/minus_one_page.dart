import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../controller/launcher_controller.dart';
import '../platform/audio_spectrum.dart';
import '../model/minus_one_layout.dart';
import '../model/simulation_mode.dart';
import '../theme/contrast.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'audio_spectrum.dart';
import 'car_showroom_page.dart';
import 'card_content.dart';
import 'compact_cards.dart';
import 'glass_surface.dart';
import 'minus_one_guide.dart';
import 'native_slice_builder.dart';
import 'spatial_lyrics_view.dart';
import 'uni_icon.dart';
import 'wallpaper_library_sheet.dart';
import '../l10n/uni_l10n.dart';

/// Wallpaper-first Negative-One screen (`logical page = -1`).
///
/// Leaves >= 65% unobstructed wallpaper space in the center hero stage (which
/// optionally shows frameless floating lyrics or a real-time audio spectrum),
/// paired with a single compact horizontal strip of user-selected widgets at
/// the bottom. Supports four-finger spread/pinch and double-tap on the
/// wallpaper to smoothly hide/restore the center, the 3D car, and the bottom
/// overlays. The showroom clock (time, weekday, and date) stays visible.
class MinusOnePage extends StatefulWidget {
  final LauncherController controller;
  final bool screensaverContentOnly;
  const MinusOnePage({
    super.key,
    required this.controller,
    this.screensaverContentOnly = false,
  });

  @override
  State<MinusOnePage> createState() => _MinusOnePageState();
}

class _MinusOnePageState extends State<MinusOnePage> {
  static const _stalePointerDuration = Duration(milliseconds: 1000);
  final Map<int, Offset> _activePointers = <int, Offset>{};
  final Map<int, Duration> _pointerTimes = <int, Duration>{};
  double? _fourFingerBaseSpread;
  bool _fourFingerTriggered = false;
  int _gestureEpoch = 0;
  Timer? _pointerWatchdog;
  Duration? _lastWatchdogArm;
  Object? _controllerSlice;

  Object _sliceOf(LauncherController c) => (
        c.editing,
        identityHashCode(c.minusOne),
        c.minusOneOverlaysHidden,
        c.minusOneGuideVisible,
        identityHashCode(c.sharedShortcutApps),
      );

  @override
  void initState() {
    super.initState();
    _controllerSlice = _sliceOf(widget.controller);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant MinusOnePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _controllerSlice = _sliceOf(widget.controller);
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final next = _sliceOf(widget.controller);
    if (next == _controllerSlice) return;
    setState(() => _controllerSlice = next);
  }

  void _pruneStalePointers(Duration now) {
    List<int>? stale;
    for (final entry in _pointerTimes.entries) {
      if (now - entry.value > _stalePointerDuration) {
        (stale ??= <int>[]).add(entry.key);
      }
    }
    if (stale != null) {
      for (final id in stale) {
        _pointerTimes.remove(id);
        _activePointers.remove(id);
      }
    }
    if (_activePointers.length < 4) {
      _fourFingerBaseSpread = null;
      _fourFingerTriggered = false;
    }
  }

  void _armPointerWatchdog({Duration? eventTime}) {
    if (_activePointers.isEmpty) {
      _pointerWatchdog?.cancel();
      _pointerWatchdog = null;
      _lastWatchdogArm = null;
      return;
    }
    // Coalesce watchdog re-arming during 60-120 Hz pointer moves.
    if (eventTime != null &&
        _pointerWatchdog != null &&
        _lastWatchdogArm != null &&
        eventTime - _lastWatchdogArm! < const Duration(milliseconds: 400)) {
      return;
    }
    _lastWatchdogArm = eventTime;
    _pointerWatchdog?.cancel();
    _pointerWatchdog = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      final hadLeaked = _activePointers.isNotEmpty;
      _activePointers.clear();
      _pointerTimes.clear();
      _fourFingerBaseSpread = null;
      _fourFingerTriggered = false;
      _pointerWatchdog = null;
      _lastWatchdogArm = null;
      if (hadLeaked) {
        // Recreate the surface GestureDetector so any dropped multi-touch
        // pointer cannot permanently poison DoubleTapGestureRecognizer.
        setState(() => _gestureEpoch++);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _pointerWatchdog?.cancel();
    super.dispose();
  }

  double _meanSpread() {
    if (_activePointers.isEmpty) return 0;
    var sumX = 0.0;
    var sumY = 0.0;
    for (final pos in _activePointers.values) {
      sumX += pos.dx;
      sumY += pos.dy;
    }
    final cx = sumX / _activePointers.length;
    final cy = sumY / _activePointers.length;
    final centroid = Offset(cx, cy);
    var dist = 0.0;
    for (final pos in _activePointers.values) {
      dist += (pos - centroid).distance;
    }
    return dist / _activePointers.length;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pruneStalePointers(event.timeStamp);
    _activePointers[event.pointer] = event.position;
    _pointerTimes[event.pointer] = event.timeStamp;
    if (_activePointers.length >= 4 && _fourFingerBaseSpread == null) {
      _fourFingerBaseSpread = _meanSpread();
      _fourFingerTriggered = false;
    }
    _armPointerWatchdog();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _pruneStalePointers(event.timeStamp);
    if (!_activePointers.containsKey(event.pointer)) return;
    _activePointers[event.pointer] = event.position;
    _pointerTimes[event.pointer] = event.timeStamp;
    _armPointerWatchdog(eventTime: event.timeStamp);
    final c = widget.controller;
    if (c.editing || c.minusOneGuideVisible) return;
    if (_activePointers.length < 4 || _fourFingerTriggered) return;
    final base = _fourFingerBaseSpread;
    if (base == null) {
      _fourFingerBaseSpread = _meanSpread();
      return;
    }
    final spread = _meanSpread();
    final delta = spread - base;
    final ratio = spread / math.max(base, 1.0);
    final strongDelta = Design.px(36);
    final ratioDelta = Design.px(20);
    if (delta >= strongDelta || (ratio >= 1.18 && delta >= ratioDelta)) {
      _fourFingerTriggered = true;
      c.setMinusOneOverlaysHidden(true);
    } else if (delta <= -strongDelta ||
        (ratio <= 0.84 && delta <= -ratioDelta)) {
      _fourFingerTriggered = true;
      c.setMinusOneOverlaysHidden(false);
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
    _pointerTimes.remove(event.pointer);
    _pruneStalePointers(event.timeStamp);
    _armPointerWatchdog();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    _controllerSlice = _sliceOf(c);
    final editing = widget.screensaverContentOnly ? false : c.editing;
    final config = c.minusOne;
    final showroom = config.centerMode == MinusOneCenterMode.showroom;
    final showStrip =
        !widget.screensaverContentOnly && (config.items.isNotEmpty || editing);
    final s = SurfaceStyle.of(context);
    // 紧凑卡片占掉的高度。车模纹理要画到卡片后面，配置浮层仍停在卡片上方。
    // 零界外缘和条间距都是 0，车模只让出卡片本身的高度。
    final cardChromeInset = showroom && showStrip
        ? Design.px(158) + (s.zeroEdge ? 0 : Design.px(12) + Design.px(12))
        : 0.0;
    final hidden = widget.screensaverContentOnly
        ? false
        : (!editing && c.minusOneOverlaysHidden);
    final parentTicker = TickerMode.valuesOf(context).enabled;
    final guideAnchors = MinusOneGuideScope.maybeOf(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final slideDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 340);
    final opacityDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 260);
    final motionCurve = hidden ? Curves.easeInCubic : Curves.easeOutCubic;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 3D 模式把车模铺满整页，紧凑卡片叠在上面并透出车身。
          // 其它模式仍挂着展厅，只为车辆信息浮层保留 GL 纹理。
          Positioned.fill(
            child: Offstage(
              offstage: !showroom,
              child: CarShowroomPage(
                controller: c,
                chromeBottomInset: cardChromeInset,
                modelHidden: hidden,
              ),
            ),
          ),
          // Wallpaper backdrop gesture layer sits behind interactive cards
          // so double-tap & long-press on empty wallpaper work seamlessly
          // without adding double-tap disambiguation delay to buttons.
          // 3D 车模自己接收拖动、缩放和长按，不能再被这层不透明手势挡住。
          if (!showroom)
            Positioned.fill(
              child: KeyedSubtree(
                key: ValueKey('minus1-surface-epoch-$_gestureEpoch'),
                child: GestureDetector(
                  key: const ValueKey('minus1-surface'),
                  behavior: HitTestBehavior.opaque,
                  onLongPress: editing ? null : c.beginEdit,
                  onDoubleTap: editing || c.minusOneGuideVisible
                      ? null
                      : c.toggleMinusOneOverlays,
                ),
              ),
            ),
          Padding(
            padding: s.zeroEdge
                ? EdgeInsets.zero
                : EdgeInsets.fromLTRB(
                    Design.px(32),
                    Design.px(8),
                    Design.px(32),
                    Design.px(12),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: hidden,
                          child: AnimatedSlide(
                            key: const ValueKey('minus1-center-visibility'),
                            duration: slideDuration,
                            curve: motionCurve,
                            offset:
                                hidden ? const Offset(0, -0.06) : Offset.zero,
                            child: AnimatedScale(
                              duration: slideDuration,
                              curve: motionCurve,
                              scale: hidden ? 0.90 : 1.0,
                              child: AnimatedOpacity(
                                duration: opacityDuration,
                                curve: Curves.easeOutCubic,
                                opacity: hidden ? 0.0 : 1.0,
                                child: TickerMode(
                                  enabled: parentTicker && !hidden,
                                  child: _CenterHeroStage(
                                    key: guideAnchors?.heroStageKey,
                                    controller: c,
                                    mode: config.centerMode,
                                    lyricStyle: config.lyricStyle,
                                    lyricSpectrumBackdrop:
                                        config.lyricSpectrumBackdrop,
                                    editing: editing,
                                    modeSwitcherKey:
                                        guideAnchors?.modeSwitcherKey,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showStrip) ...[
                  SizedBox(height: s.zeroEdge ? 0 : Design.px(12)),
                  IgnorePointer(
                    ignoring: hidden,
                    child: AnimatedSlide(
                      key: const ValueKey('minus1-strip-visibility'),
                      duration: slideDuration,
                      curve: motionCurve,
                      offset: hidden ? const Offset(0, 0.42) : Offset.zero,
                      child: AnimatedScale(
                        duration: slideDuration,
                        curve: motionCurve,
                        scale: hidden ? 0.94 : 1.0,
                        alignment: Alignment.bottomCenter,
                        child: AnimatedOpacity(
                          duration: opacityDuration,
                          curve: Curves.easeOutCubic,
                          opacity: hidden ? 0.0 : 1.0,
                          child: TickerMode(
                            enabled: parentTicker && !hidden,
                            child: SizedBox(
                              key: guideAnchors?.compactStripKey,
                              height: Design.px(158),
                              child: _CompactStrip(
                                controller: c,
                                config: config,
                                editing: editing,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CenterHeroStage extends StatelessWidget {
  final LauncherController controller;
  final MinusOneCenterMode mode;
  final MinusOneLyricStyle lyricStyle;
  final bool lyricSpectrumBackdrop;
  final bool editing;
  final GlobalKey? modeSwitcherKey;
  const _CenterHeroStage({
    super.key,
    required this.controller,
    required this.mode,
    required this.lyricStyle,
    required this.lyricSpectrumBackdrop,
    required this.editing,
    this.modeSwitcherKey,
  });

  static bool _isPlaying(Map<String, dynamic> native) {
    final m = native['media'];
    return (m is Map &&
            m['playing'] == true &&
            '${m['title'] ?? ''}'.trim().isNotEmpty) ||
        mediaIsDemo(native);
  }

  @override
  Widget build(BuildContext context) {
    final spectrumOn = mode == MinusOneCenterMode.spectrum ||
        (mode == MinusOneCenterMode.lyrics && lyricSpectrumBackdrop);
    return Stack(
      alignment: Alignment.center,
      children: [
        if (spectrumOn) const _SpectrumPermissionGate(),
        if (mode == MinusOneCenterMode.spectrum)
          NativeSliceBuilder(
            valueListenable: controller.native,
            select: _isPlaying,
            builder: (context, native) => _HeroSpectrum(
              controller: controller,
              playing: _isPlaying(native),
              editing: editing,
            ),
          )
        else if (mode == MinusOneCenterMode.lyrics)
          Positioned.fill(
            child: Stack(
              fit: StackFit.expand,
              alignment: Alignment.center,
              children: [
                if (lyricSpectrumBackdrop)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: NativeSliceBuilder(
                      valueListenable: controller.native,
                      select: _isPlaying,
                      builder: (context, native) {
                        final playing = _isPlaying(native);
                        if (!playing && !editing) {
                          return const SizedBox.shrink();
                        }
                        return _WeakSpectrumBackdrop(playing: playing);
                      },
                    ),
                  ),
                NativeSliceBuilder(
                  valueListenable: controller.native,
                  select: (native) {
                    final m = native['media'];
                    final map = m is Map ? m : null;
                    return [
                      native['mediaDemo'],
                      map?['playing'],
                      map?['source'],
                      map?['title'],
                      map?['artist'],
                      map?['lyrics'],
                      map?['lyricsSource'],
                      map?['lyricLine'],
                      map?['lyricPrevious'],
                      map?['lyricNext'],
                      map?['lyricTimeline'],
                      map?['lyricTimelineLabel'],
                      map?['lyricTimelineWords'],
                      map?['positionMs'],
                      map?['durationMs'],
                      map?['positionKnown'],
                      map?['positionUpdatedAtMs'],
                      map?['sampledAtMs'],
                      map?['speed'],
                      map?['playbackRate'],
                    ];
                  },
                  builder: (context, native) {
                    final media = mapOf(native['media']);
                    final playing = _isPlaying(native);
                    return _HeroLyrics(
                      controller: controller,
                      media: media,
                      lyricStyle: lyricStyle,
                      playing: playing,
                      editing: editing,
                    );
                  },
                ),
              ],
            ),
          ),
        if (editing)
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: Design.px(10)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KeyedSubtree(
                        key: modeSwitcherKey,
                        child: _CenterModeSwitcher(
                          mode: mode,
                          onSelect: controller.setMinusOneCenterMode,
                        ),
                      ),
                      SizedBox(width: Design.px(12)),
                      _WallpaperLibraryPill(
                        onTap: () => showWallpaperLibrary(context, controller),
                      ),
                    ],
                  ),
                  if (mode == MinusOneCenterMode.lyrics) ...[
                    SizedBox(height: Design.px(8)),
                    _LyricOptionsPill(
                      style: lyricStyle,
                      spectrumBackdrop: lyricSpectrumBackdrop,
                      onSelectStyle: controller.setMinusOneLyricStyle,
                      onToggleSpectrum: () =>
                          controller.setMinusOneLyricSpectrumBackdrop(
                        !lyricSpectrumBackdrop,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _HeroLyrics extends StatefulWidget {
  final LauncherController controller;
  final Map<String, dynamic> media;
  final MinusOneLyricStyle lyricStyle;
  final bool playing;
  final bool editing;
  const _HeroLyrics({
    required this.controller,
    required this.media,
    required this.lyricStyle,
    required this.playing,
    required this.editing,
  });

  @override
  State<_HeroLyrics> createState() => _HeroLyricsState();
}

class _HeroLyricsState extends State<_HeroLyrics> {
  static const Duration _pauseHideGrace = Duration(milliseconds: 1200);
  bool _visible = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _visible = widget.playing || widget.editing;
  }

  @override
  void didUpdateWidget(covariant _HeroLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackChanged = widget.media['title'] != oldWidget.media['title'] ||
        widget.media['artist'] != oldWidget.media['artist'] ||
        widget.media['source'] != oldWidget.media['source'];
    if (widget.playing || widget.editing) {
      _hideTimer?.cancel();
      _hideTimer = null;
      _visible = true;
    } else if (trackChanged) {
      _hideTimer?.cancel();
      _hideTimer = null;
      _visible = false;
    } else if (_visible && _hideTimer == null) {
      _hideTimer = Timer(_pauseHideGrace, () {
        if (!mounted) return;
        setState(() {
          _visible = false;
          _hideTimer = null;
        });
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  bool _hasLyrics() {
    final raw = widget.media['lyrics']?.toString().trim() ?? '';
    final live = widget.media['lyricLine']?.toString().trim() ?? '';
    final timeline = widget.media['lyricTimeline'];
    final hasTimeline = timeline is Map &&
        timeline['lines'] is List &&
        (timeline['lines'] as List).isNotEmpty;
    return raw.isNotEmpty || live.isNotEmpty || hasTimeline;
  }

  @override
  Widget build(BuildContext context) {
    final hasLyrics = _hasLyrics();

    if (!_visible && !widget.editing) return const SizedBox.shrink();

    if (!hasLyrics) {
      // Do not display a song-info capsule when a track has no lyrics. In edit
      // mode, show only the neutral layout guide pill centered in the stage.
      if (!widget.editing) return const SizedBox.shrink();
      return const Center(
        child: _HeroSongPill(
          title: '悬浮歌词区域',
          artist: '播放有歌词歌曲时将自动呈现',
          onTap: null,
        ),
      );
    }

    return RepaintBoundary(
      child: SizedBox.expand(
        child: SpatialLyricsView(
          key: ValueKey('minus1-hero-${l10n(widget.lyricStyle.name)}'),
          media: widget.media,
          style: widget.lyricStyle,
          editing: widget.editing,
          onTapLyric: widget.editing
              ? null
              : () => showMusicPlayer(context, widget.controller),
        ),
      ),
    );
  }
}

/// 频谱模式或歌词背景频谱出现时申请录音权限，不要求再点「启用频谱」。
class _SpectrumPermissionGate extends StatefulWidget {
  const _SpectrumPermissionGate();

  @override
  State<_SpectrumPermissionGate> createState() =>
      _SpectrumPermissionGateState();
}

class _SpectrumPermissionGateState extends State<_SpectrumPermissionGate> {
  AudioSpectrumService get _service => AudioSpectrumService.shared;
  bool _tickerEnabled = false;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    _service.addListener(_ask);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  void dispose() {
    _active = false;
    _service.removeListener(_ask);
    _service.rearmAutoPermissionPrompt();
    super.dispose();
  }

  void _ask() {
    if (!mounted || !_active || !_tickerEnabled) return;
    unawaited(_service.requestPermissionIfNeeded());
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

class _HeroSpectrum extends StatelessWidget {
  final LauncherController controller;
  final bool playing;
  final bool editing;
  const _HeroSpectrum({
    required this.controller,
    required this.playing,
    required this.editing,
  });

  @override
  Widget build(BuildContext context) {
    if (!playing && !editing) return const SizedBox.shrink();
    final s = SurfaceStyle.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: Design.px(1080)),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: editing ? null : () => showMusicPlayer(context, controller),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  // Soft atmospheric bloom tying the spectrum into the wallpaper
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              radius: .78,
                              colors: [
                                s.accent.withValues(alpha: .15),
                                s.accent.withValues(alpha: .04),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.52, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  KeyedSubtree(
                    key: const ValueKey('minus1-hero-spectrum-fade'),
                    child: AudioSpectrum(
                      key: const ValueKey('minus1-hero-spectrum'),
                      playing: playing,
                      height: 172,
                      autoBars: true,
                      ambientHero: true,
                      fadeX: 0.14,
                    ),
                  ),
                ],
              ),
              if (!playing && editing) ...[
                SizedBox(height: Design.px(12)),
                _HeroSongPill(
                  title: '实时音频频谱',
                  artist: '播放音乐时自动律动',
                  onTap: null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroSongPill extends StatelessWidget {
  final String title;
  final String artist;
  final VoidCallback? onTap;
  const _HeroSongPill({
    required this.title,
    required this.artist,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return GlassSurface(
      radius: Design.px(999),
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(20), vertical: Design.px(8)),
      child: GestureDetector(
        onTap: onTap,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.music_note_rounded, size: Design.px(16), color: s.accent),
          SizedBox(width: Design.px(8)),
          Flexible(
            child: Text(
              artist.isNotEmpty
                  ? '${l10n(title)} · ${l10n(artist)}'
                  : l10n(title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Design.px(14.5),
                color: s.text.withValues(alpha: .88),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _WallpaperLibraryPill extends StatelessWidget {
  final VoidCallback onTap;
  const _WallpaperLibraryPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final outerRadius = s.controlRadius;
    final innerRadius = (outerRadius - Design.px(3)).clamp(0.0, outerRadius);
    return GlassSurface(
      radius: outerRadius,
      padding: EdgeInsets.all(Design.px(4)),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(innerRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('minus1-wallpaper-button'),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: Design.px(18), vertical: Design.px(13)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.wallpaper_rounded,
                    size: Design.px(20), color: s.accent),
                SizedBox(width: Design.px(8)),
                Text(
                  l10n('壁纸库'),
                  style: TextStyle(
                    fontSize: Design.px(18),
                    fontWeight: FontWeight.w500,
                    color: s.text,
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

class _CenterModeSwitcher extends StatelessWidget {
  final MinusOneCenterMode mode;
  final ValueChanged<MinusOneCenterMode> onSelect;
  const _CenterModeSwitcher({required this.mode, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final outerRadius = s.controlRadius;
    final innerRadius = (outerRadius - Design.px(3)).clamp(0.0, outerRadius);
    const options = [
      (MinusOneCenterMode.none, '纯壁纸'),
      (MinusOneCenterMode.showroom, '3D车模'),
      (MinusOneCenterMode.lyrics, '悬浮歌词'),
      (MinusOneCenterMode.spectrum, '实时频谱'),
    ];
    return GlassSurface(
      key: const ValueKey('minus1-mode-switcher'),
      radius: outerRadius,
      padding: EdgeInsets.all(Design.px(4)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (value, label) in options)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: Design.px(2)),
            child: Material(
              color: mode == value ? s.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(innerRadius),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('minus1-mode-${l10n(value.name)}'),
                onTap: () => onSelect(value),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: Design.px(20), vertical: Design.px(13)),
                  child: Text(
                    l10n(label),
                    style: TextStyle(
                      fontSize: Design.px(18),
                      fontWeight:
                          mode == value ? FontWeight.w600 : FontWeight.w400,
                      color: mode == value ? foregroundOn(s.accent) : s.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// 悬浮歌词样式（标准居中 / 整句 3D / 逐字 3D / 粒子聚散）与弱化背景频谱切换胶囊。
class _LyricOptionsPill extends StatelessWidget {
  final MinusOneLyricStyle style;
  final bool spectrumBackdrop;
  final ValueChanged<MinusOneLyricStyle> onSelectStyle;
  final VoidCallback onToggleSpectrum;
  const _LyricOptionsPill({
    required this.style,
    required this.spectrumBackdrop,
    required this.onSelectStyle,
    required this.onToggleSpectrum,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final outerRadius = s.controlRadius;
    final innerRadius = (outerRadius - Design.px(3)).clamp(0.0, outerRadius);
    return GlassSurface(
      key: const ValueKey('minus1-lyric-options-pill'),
      radius: outerRadius,
      padding: EdgeInsets.all(Design.px(4)),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final value in MinusOneLyricStyle.values)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: Design.px(2)),
              child: Material(
                color: style == value ? s.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(innerRadius),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('minus1-lyric-style-${l10n(value.name)}'),
                  onTap: () => onSelectStyle(value),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: Design.px(18), vertical: Design.px(10)),
                    child: Text(
                      l10n(value.label),
                      style: TextStyle(
                        fontSize: Design.px(16),
                        fontWeight:
                            style == value ? FontWeight.w600 : FontWeight.w400,
                        color: style == value ? foregroundOn(s.accent) : s.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Container(
            width: 1,
            height: Design.px(22),
            margin: EdgeInsets.symmetric(horizontal: Design.px(6)),
            color: s.text.withValues(alpha: .16),
          ),
          Material(
            color: spectrumBackdrop
                ? s.accent.withValues(alpha: s.dark ? .24 : .18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(innerRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('minus1-lyric-spectrum-toggle'),
              onTap: onToggleSpectrum,
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: Design.px(18), vertical: Design.px(10)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: Design.px(18),
                    color: spectrumBackdrop ? s.tintedText : s.muted,
                  ),
                  SizedBox(width: Design.px(6)),
                  Text(
                    l10n('背景频谱'),
                    style: TextStyle(
                      fontSize: Design.px(16),
                      fontWeight:
                          spectrumBackdrop ? FontWeight.w600 : FontWeight.w400,
                      color: spectrumBackdrop ? s.tintedText : s.text,
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// 内容区底部、紧凑卡片上方的弱化频谱。不占歌词中心，上沿淡入壁纸，左右两端收掉。
class _WeakSpectrumBackdrop extends StatelessWidget {
  final bool playing;
  const _WeakSpectrumBackdrop({required this.playing});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final bandH = Design.px(148);
    // 浅色壁纸会把频谱吃掉，亮色要比暗色更实。
    final alpha = s.dark ? .58 : .88;
    return IgnorePointer(
      child: SizedBox(
        height: bandH,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Static atmospheric radial glow sits in its own RepaintBoundary so
            // 20 Hz spectrum frames never re-rasterize it or allocate saveLayers.
            Positioned.fill(
              child: RepaintBoundary(
                child: Opacity(
                  key: const ValueKey('minus1-lyric-weak-spectrum'),
                  opacity: alpha,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.center,
                        radius: .9,
                        colors: [
                          s.accent.withValues(alpha: .22),
                          s.accent.withValues(alpha: .06),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            AudioSpectrum(
              key: const ValueKey('minus1-lyric-spectrum-bars'),
              playing: playing,
              height: 148,
              autoBars: true,
              ambientHero: true,
              opacity: alpha,
              fadeTop: 0.12,
              fadeX: 0.08,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactStrip extends StatefulWidget {
  final LauncherController controller;
  final MinusOneConfig config;
  final bool editing;
  const _CompactStrip({
    required this.controller,
    required this.config,
    required this.editing,
  });

  @override
  State<_CompactStrip> createState() => _CompactStripState();
}

class _CompactStripState extends State<_CompactStrip> {
  final _stripKey = GlobalKey();
  final _pointers = <int, Offset>{};
  final _pointerStarts = <int, Offset>{};
  int? _dragPointer;
  String? _dragId;
  int _dragStartIndex = -1;
  int _hoverIndex = -1;
  double _dragOriginLeft = 0;
  double _dragStartLocalX = 0;
  final ValueNotifier<double> _dragDeltaX = ValueNotifier<double>(0);
  double _slotW = 0;
  double _gap = 0;
  double _startX = 0;

  @override
  void didUpdateWidget(covariant _CompactStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.editing && _dragId != null) {
      _cancelDrag();
    }
  }

  @override
  void dispose() {
    if (_dragId != null) {
      widget.controller.setCompactDragging(false);
    }
    _dragDeltaX.dispose();
    super.dispose();
  }

  double _localX(Offset global) {
    final box = _stripKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return global.dx;
    return box.globalToLocal(global).dx;
  }

  void _pointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    _pointerStarts[e.pointer] = e.position;
  }

  void _pointerMove(PointerMoveEvent e) {
    _pointers[e.pointer] = e.position;
    if (_dragPointer == e.pointer) {
      _movePointer(e.position);
    }
  }

  void _pointerUp(PointerUpEvent e) {
    if (_dragPointer == e.pointer) {
      _endDrag();
    }
    _pointers.remove(e.pointer);
    _pointerStarts.remove(e.pointer);
  }

  void _pointerCancel(PointerCancelEvent e) {
    if (_dragPointer == e.pointer) {
      _cancelDrag();
    }
    _pointers.remove(e.pointer);
    _pointerStarts.remove(e.pointer);
  }

  void _requestDragStart(CompactWidgetItem item, Offset globalPosition) {
    if (!widget.editing) {
      widget.controller.beginEdit();
      // Entering edit mode can shift a <4-item strip from centered to left-aligned;
      // bind the active pointer after the first edit-mode layout pass.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.editing) {
          _beginDrag(item.id, globalPosition);
        }
      });
    } else {
      _beginDrag(item.id, globalPosition);
    }
  }

  void _beginDrag(String itemId, Offset globalPosition) {
    if (_dragId != null || _pointers.isEmpty || _slotW <= 0) return;
    final items = widget.config.items;
    final index = items.indexWhere((e) => e.id == itemId);
    if (index < 0) return;
    final item = items[index];
    final pointer = _pointers.entries
        .reduce((a, b) => (a.value - globalPosition).distanceSquared <
                (b.value - globalPosition).distanceSquared
            ? a
            : b)
        .key;
    final step = _slotW + _gap;
    final originLeft = _startX + item.slot * step;
    final startGlobal = _pointerStarts[pointer] ?? globalPosition;
    widget.controller.setCompactDragging(true);
    _dragDeltaX.value = 0;
    setState(() {
      _dragPointer = pointer;
      _dragId = itemId;
      _dragStartIndex = item.slot;
      _hoverIndex = item.slot;
      _dragOriginLeft = originLeft;
      _dragStartLocalX = _localX(startGlobal);
    });
    final current = _pointers[pointer];
    if (current != null) _movePointer(current);
  }

  void _movePointer(Offset globalPosition) {
    if (_dragId == null || _slotW <= 0) return;
    final nextDelta = _localX(globalPosition) - _dragStartLocalX;
    final step = _slotW + _gap;
    final centerX = _dragOriginLeft + nextDelta + _slotW / 2;
    final target = ((centerX - _startX) / step)
        .floor()
        .clamp(0, MinusOneConfig.maxItems - 1);
    _dragDeltaX.value = nextDelta;
    if (target != _hoverIndex) {
      setState(() => _hoverIndex = target);
    }
  }

  void _endDrag() {
    if (_dragId == null) return;
    final dragId = _dragId!;
    final fromSlot = _dragStartIndex;
    final toSlot = _hoverIndex;
    widget.controller.setCompactDragging(false);
    _dragDeltaX.value = 0;
    setState(() {
      _dragPointer = null;
      _dragId = null;
      _dragStartIndex = -1;
      _hoverIndex = -1;
    });
    if (fromSlot >= 0 && toSlot >= 0 && fromSlot != toSlot) {
      widget.controller.moveCompactWidgetToSlot(dragId, toSlot);
    }
  }

  void _cancelDrag() {
    if (_dragId == null) return;
    widget.controller.setCompactDragging(false);
    _dragDeltaX.value = 0;
    setState(() {
      _dragPointer = null;
      _dragId = null;
      _dragStartIndex = -1;
      _hoverIndex = -1;
    });
  }

  int _previewSlotFor(CompactWidgetItem item) {
    if (_dragId == null || _dragStartIndex < 0 || _hoverIndex < 0) {
      return item.slot;
    }
    if (item.id == _dragId) return _hoverIndex;
    if (item.slot == _hoverIndex) return _dragStartIndex;
    return item.slot;
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final items = widget.config.items;
    final editing = widget.editing;
    final showAddSlot = editing && items.length < MinusOneConfig.maxItems;
    final gap = s.compactStripGap;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    return Listener(
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerUp,
      onPointerCancel: _pointerCancel,
      child: LayoutBuilder(
        key: _stripKey,
        builder: (context, box) {
          final slotW = (box.maxWidth - gap * (MinusOneConfig.maxItems - 1)) /
              MinusOneConfig.maxItems;
          final step = slotW + gap;
          // Fixed 4-slot layout: deleted slots remain empty in-place without
          // shifting or re-centering remaining cards.
          const startX = 0.0;
          _slotW = slotW;
          _gap = gap;
          _startX = startX;

          final draggingIndex = _dragId == null
              ? -1
              : items.indexWhere((element) => element.id == _dragId);

          final children = <Widget>[];

          // Per-empty-slot "+ 添加" targets in edit mode
          if (showAddSlot) {
            final occupiedSlots = {for (final item in items) item.slot};
            var firstEmptyAssigned = false;
            for (var slot = 0; slot < MinusOneConfig.maxItems; slot++) {
              if (occupiedSlots.contains(slot)) continue;
              final isPrimaryAddKey = !firstEmptyAssigned;
              firstEmptyAssigned = true;
              children.add(Positioned(
                key: ValueKey('minus1-empty-slot-$slot'),
                left: startX + slot * step,
                top: 0,
                width: slotW,
                height: box.maxHeight,
                child: _AddCompactSlot(
                  buttonKey: isPrimaryAddKey
                      ? const ValueKey('minus1-add-widget')
                      : ValueKey('minus1-add-slot-$slot'),
                  onTap: () => showCompactWidgetLibrary(
                    context,
                    widget.controller,
                    targetSlot: slot,
                  ),
                ),
              ));
            }
          }

          // Drop-target preview highlight (mirrors card-drop-preview on regular pages)
          if (draggingIndex >= 0 && _hoverIndex >= 0) {
            children.add(Positioned(
              left: startX + _hoverIndex * step,
              top: 0,
              width: slotW,
              height: box.maxHeight,
              child: IgnorePointer(
                child: Container(
                  key: const ValueKey('minus1-drop-preview'),
                  decoration: BoxDecoration(
                    color: s.accent.withValues(alpha: .10),
                    borderRadius: s.zeroEdge
                        ? BorderRadius.zero
                        : BorderRadius.circular(s.radius),
                    border: Border.all(width: 2, color: s.accent),
                  ),
                ),
              ),
            ));
          }

          Widget buildSlot(int i, {required bool lifted}) {
            final item = items[i];
            final targetSlot = _previewSlotFor(item);
            final restLeft = startX + targetSlot * step;
            final slotChild = RepaintBoundary(
              child: _EditableCompactSlot(
                key: ValueKey('minus1-item-${item.id}'),
                item: item,
                controller: widget.controller,
                editing: editing,
                lifted: lifted,
                onDragStart: (globalPos) => _requestDragStart(item, globalPos),
              ),
            );
            if (lifted) {
              return Positioned(
                key: ValueKey('minus1-pos-${item.id}'),
                left: 0,
                top: 0,
                width: slotW,
                height: box.maxHeight,
                child: ValueListenableBuilder<double>(
                  valueListenable: _dragDeltaX,
                  child: slotChild,
                  builder: (context, delta, child) {
                    final clamped = (_dragOriginLeft + delta)
                        .clamp(-slotW * .25, box.maxWidth - slotW * .75)
                        .toDouble();
                    return Transform.translate(
                      offset: Offset(clamped, 0),
                      child: child,
                    );
                  },
                ),
              );
            }
            return AnimatedPositioned(
              key: ValueKey('minus1-pos-${item.id}'),
              duration: !editing || reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              left: restLeft,
              top: 0,
              width: slotW,
              height: box.maxHeight,
              child: slotChild,
            );
          }

          // Non-dragged compact cards stay anchored in their fixed slots
          for (var i = 0; i < items.length; i++) {
            if (i == draggingIndex) continue;
            children.add(buildSlot(i, lifted: false));
          }

          // Lifted dragged card renders last (on top), tracking pointer movement
          if (draggingIndex >= 0 && draggingIndex < items.length) {
            children.add(buildSlot(draggingIndex, lifted: true));
          }

          return Stack(clipBehavior: Clip.none, children: children);
        },
      ),
    );
  }
}

class _EditableCompactSlot extends StatelessWidget {
  final CompactWidgetItem item;
  final LauncherController controller;
  final bool editing;
  final bool lifted;
  final ValueChanged<Offset> onDragStart;
  const _EditableCompactSlot({
    super.key,
    required this.item,
    required this.controller,
    required this.editing,
    required this.lifted,
    required this.onDragStart,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final card = CompactWidgetCard(
      item: item,
      controller: controller,
      editing: editing,
      seeThrough: controller.minusOne.centerMode == MinusOneCenterMode.showroom,
    );

    final content = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: card),
        if (editing) ...[
          // Top-left floating remove badge (identical to EditableCard)
          Positioned(
            top: Design.px(8),
            left: Design.px(8),
            child: _FloatingCircleBadge(
              key: ValueKey('minus1-delete-${item.id}'),
              icon: Icons.remove_rounded,
              label: '移除${compactSpecFor(item.type)?.label ?? '紧凑卡片'}',
              color: const Color(0xFFE05252),
              iconColor: Colors.white,
              onTap: () => controller.removeCompactWidget(item.id),
            ),
          ),
          // Top-center floating drag pill (matches move-<id> on regular cards)
          Positioned(
            top: Design.px(8),
            left: Design.px(52),
            right: Design.px(52),
            child: Center(
              child: GestureDetector(
                key: ValueKey('minus1-move-${item.id}'),
                behavior: HitTestBehavior.opaque,
                // Use horizontal drag (same kTouchSlop=18 as DesktopStaticLayers'
                // page pager) so incremental touchscreen drags on the handle
                // deterministically win the gesture arena over page swiping.
                onHorizontalDragStart: (d) => onDragStart(d.globalPosition),
                onHorizontalDragUpdate: (_) {},
                child: Container(
                  height: Design.px(32),
                  padding: EdgeInsets.symmetric(horizontal: Design.px(12)),
                  decoration: BoxDecoration(
                    color: s.strong.withValues(alpha: .84),
                    borderRadius: BorderRadius.circular(s.controlRadius),
                    border: Border.all(
                      color: lifted ? s.accent : s.edge.withValues(alpha: .85),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      UniIcon('move', color: s.accent, size: Design.px(16)),
                      SizedBox(width: Design.px(5)),
                      Text(
                        l10n('拖动'),
                        style: TextStyle(
                          fontSize: Design.px(12.5),
                          fontWeight: FontWeight.w500,
                          color: s.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Top-right floating edit button for customizable shortcuts card
          if (item.type == 'shortcuts')
            Positioned(
              top: Design.px(8),
              right: Design.px(8),
              child: _FloatingCircleBadge(
                key: ValueKey('minus1-edit-${item.id}'),
                icon: Icons.edit_outlined,
                label: '编辑快捷应用',
                color: s.strong.withValues(alpha: .86),
                iconColor: s.text,
                size: 32,
                onTap: () =>
                    showCompactShortcutPicker(context, controller, item),
              ),
            ),
        ],
      ],
    );

    // Long-press anywhere on the card enters edit mode and starts dragging,
    // matching EditableCard's long-press drag gesture while keeping normal
    // horizontal swipes free to switch pages.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPressStart: (d) => onDragStart(d.globalPosition),
      child: AnimatedScale(
        scale: lifted ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: s.zeroEdge
                ? BorderRadius.zero
                : BorderRadius.circular(s.radius),
            border: s.zeroEdge && lifted
                ? Border.all(color: s.accent, width: 2)
                : null,
            boxShadow: lifted
                ? [
                    BoxShadow(
                      color: s.accent.withValues(alpha: .24),
                      blurRadius: s.zeroEdge ? 0 : 24,
                      spreadRadius: s.zeroEdge ? 0 : -2,
                    ),
                    BoxShadow(
                      color: s.zeroEdge
                          ? const Color(0x7A000000)
                          : s.shadow.withValues(alpha: .42),
                      blurRadius: s.zeroEdge ? 28 : 24,
                      offset: Offset(0, s.zeroEdge ? 14 : 10),
                    ),
                  ]
                : const [],
          ),
          child: content,
        ),
      ),
    );
  }
}

class _FloatingCircleBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final double size;
  final VoidCallback onTap;
  const _FloatingCircleBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.iconColor,
    this.size = 32,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final dim = Design.px(size);
    return Semantics(
      button: true,
      label: l10n(label),
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(s.controlRadius),
          side: BorderSide(color: s.edge.withValues(alpha: .7)),
        ),
        elevation: 3,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: dim,
            child: Icon(icon, size: dim * .58, color: iconColor),
          ),
        ),
      ),
    );
  }
}

class _AddCompactSlot extends StatelessWidget {
  final VoidCallback onTap;
  final Key? buttonKey;
  const _AddCompactSlot({required this.onTap, this.buttonKey});

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Material(
      color: s.surface.withValues(alpha: .35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(s.radius),
        side: BorderSide(
          color: s.accent.withValues(alpha: .48),
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: buttonKey ?? const ValueKey('minus1-add-widget'),
        onTap: onTap,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              UniIcon('plus', size: Design.px(22), color: s.accent),
              SizedBox(width: Design.px(8)),
              Text(
                l10n('添加紧凑卡片'),
                style: TextStyle(
                  fontSize: Design.px(16),
                  fontWeight: FontWeight.w500,
                  color: s.text.withValues(alpha: .88),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
