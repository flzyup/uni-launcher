import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import '../model/appearance.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import '../theme/wallpaper_brightness.dart';
import 'border_beam.dart';
import 'dynamic_wallpaper.dart';
import 'liquid_material.dart';
import 'video_wallpaper.dart';

class SceneBackground extends StatefulWidget {
  /// [wallpaperCacheWidth] at or below this renders small thumbnails: built-in
  /// photos use pre-scaled 384 px assets and dynamic presets a cached raster,
  /// so a grid of previews never decodes 1920 px JPEGs or paints live scenes.
  static const int thumbnailMaxWidth = 480;

  final Widget child;
  final Appearance? appearance;
  final int wallpaperCacheWidth;
  final bool forceOverlay;
  final bool animateWallpaper;
  final bool? animateDynamicWallpaper;
  /// Overrides whether [LiquidOpticsScope.ambientPhase] ticks with
  /// [DecorationClock.shared]. Defaults to [animateDynamicWallpaper] or
  /// [animateWallpaper]. Used by [GlobalDockApp] to animate its liquid dock
  /// specular crest in phase with the desktop without spinning up a second
  /// dynamic-wallpaper shader pass.
  final bool? animateOptics;
  final bool measureBrightness;
  final bool paintBackground;
  /// Decode the wallpaper even while [paintBackground] is false, so a later
  /// paint does not flash an empty dock strip.
  final bool retainBackground;
  final bool playVideoWallpaper;
  final bool pauseVideoWallpaper;
  final ValueListenable<double>? pagePosition;
  const SceneBackground(
      {super.key,
      required this.child,
      this.appearance,
      this.wallpaperCacheWidth = 1920,
      this.forceOverlay = false,
      this.animateWallpaper = true,
      this.animateDynamicWallpaper,
      this.animateOptics,
      this.measureBrightness = true,
      this.paintBackground = true,
      this.retainBackground = false,
      this.playVideoWallpaper = false,
      this.pauseVideoWallpaper = false,
      this.pagePosition});
  @override
  State<SceneBackground> createState() => _SceneBackgroundState();
}

final Set<String> _existingPosters = <String>{};

/// `File.existsSync` used to run on every build of every video tile. Posters
/// never disappear while the launcher runs, so a positive answer is remembered;
/// a miss is re-checked (the poster may be written after import).
bool posterFileExists(String path) {
  if (path.isEmpty) return false;
  if (_existingPosters.contains(path)) return true;
  final exists = File(path).existsSync();
  if (exists) _existingPosters.add(path);
  return exists;
}

/// Pre-scaled 384×216 copy of a built-in wallpaper asset (`assets/wallpapers/thumbs/`).
String wallpaperThumbnailAsset(String asset) {
  final slash = asset.lastIndexOf('/');
  final file = asset.substring(slash + 1);
  final dot = file.lastIndexOf('.');
  final base = dot > 0 ? file.substring(0, dot) : file;
  return '${asset.substring(0, slash + 1)}thumbs/$base.jpg';
}

class _OpticsPhaseNotifier extends ValueNotifier<double> {
  final VoidCallback onSubscribersChanged;
  _OpticsPhaseNotifier(this.onSubscribersChanged) : super(0.0);

  bool get hasSubscribers => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    final had = hasListeners;
    super.addListener(listener);
    if (!had && hasListeners) onSubscribersChanged();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) onSubscribersChanged();
  }
}

class _SceneBackgroundState extends State<SceneBackground>
    with WidgetsBindingObserver {
  final GlobalKey _sceneKey = GlobalKey();
  WallpaperBrightness? _brightness;
  String _brightnessKey = '';
  Object? _brightnessRequest;
  late final _OpticsPhaseNotifier _opticsPhase =
      _OpticsPhaseNotifier(_updateOpticsRegistration);
  bool _opticsActive = false;
  bool _opticsRegistered = false;
  DecorationRate _opticsRate = DecorationRate.eco;
  bool _foreground = true;

  static double _sharedOpticsPhase() {
    const double periodSec = 2 * math.pi / 0.95;
    final sec = DateTime.now().microsecondsSinceEpoch / 1000000.0;
    return sec % periodSec;
  }

  late final void Function(Duration played, Duration dt) _onOpticsClock =
      (_, __) => _opticsPhase.value = _sharedOpticsPhase();

  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isLifecycleVisible(state);
    if (_foreground == visible) return;
    _foreground = visible;
    _syncOpticsClock(notify: true);
  }

  void _updateOpticsRegistration() {
    final shouldRegister =
        mounted && _opticsActive && _opticsPhase.hasSubscribers;
    if (shouldRegister != _opticsRegistered) {
      if (shouldRegister) {
        DecorationClock.shared.add(_onOpticsClock, rate: _opticsRate);
      } else {
        DecorationClock.shared.remove(_onOpticsClock);
      }
      _opticsRegistered = shouldRegister;
    } else if (_opticsRegistered) {
      DecorationClock.shared.setRate(_onOpticsClock, _opticsRate);
    }
  }

  void _syncOpticsClock({bool notify = false}) {
    if (!mounted) return;
    final s = SurfaceStyle.of(context);
    final preset = widget.appearance?.effectiveWallpaperPreset(s.dark);
    final isDynamic = preset?.dynamic == true;
    final animateOptics = widget.animateOptics ??
        widget.animateDynamicWallpaper ??
        widget.animateWallpaper;
    final holdInTest = !DynamicWallpaper.animateInWidgetTests &&
        WidgetsBinding.instance.runtimeType
            .toString()
            .contains('TestWidgetsFlutterBinding');
    final active = s.liquidGlass &&
        s.liquidOpticsMotion &&
        isDynamic &&
        animateOptics &&
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        !holdInTest;
    _opticsRate = s.lowPower ? DecorationRate.calm : DecorationRate.eco;
    if (_opticsActive != active) {
      _opticsActive = active;
      if (active) _opticsPhase.value = _sharedOpticsPhase();
      if (notify) setState(() {});
    }
    _updateOpticsRegistration();
  }

  /// Measures the displayed wallpaper once per change. The previous grid
  /// stays until the next one is decoded, so a carousel switch never flashes.
  void _syncBrightness() {
    if (!widget.measureBrightness) {
      _brightnessKey = '';
      _brightnessRequest = null;
      _brightness = null;
      return;
    }
    final wallpaper = widget.appearance;
    final dark = SurfaceStyle.of(context).dark;
    final id = wallpaper?.effectiveWallpaper(dark) ?? 'gradient';
    final preset = wallpaper?.effectiveWallpaperPreset(dark);
    if (preset?.dynamic == true) {
      final key = 'dynamic|${preset!.id}';
      if (key == _brightnessKey) return;
      _brightnessKey = key;
      _brightnessRequest = null;
      _brightness = dynamicWallpaperBrightness(preset.id);
      return;
    }
    final asset = preset?.asset;
    final file = id == 'custom'
        ? wallpaperPosterPath(wallpaper!.effectiveWallpaperPath(dark))
        : '';
    final key = '$asset|$file';
    if (key == _brightnessKey) return;
    _brightnessKey = key;
    if (asset == null && file.isEmpty) {
      _brightnessRequest = null;
      _brightness = null;
      return;
    }
    final request = Object();
    _brightnessRequest = request;
    loadWallpaperBrightness(asset: asset, path: file).then((value) {
      if (!mounted || !identical(_brightnessRequest, request)) return;
      setState(() => _brightness = value);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBrightness();
    _syncOpticsClock();
  }

  @override
  void didUpdateWidget(covariant SceneBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBrightness();
    _syncOpticsClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_opticsRegistered) {
      DecorationClock.shared.remove(_onOpticsClock);
      _opticsRegistered = false;
    }
    _opticsPhase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final wallpaper = widget.appearance;
    final activeWallpaper = wallpaper?.effectiveWallpaper(s.dark) ?? 'gradient';
    final activePath = activeWallpaper == 'custom'
        ? wallpaper!.effectiveWallpaperPath(s.dark)
        : '';
    final isVideo = isVideoWallpaper(activePath);
    final posterPath = wallpaperPosterPath(activePath);
    final hasWallpaper = wallpaper != null &&
        activeWallpaper != 'gradient' &&
        (!isVideo || (posterPath.isNotEmpty && posterFileExists(posterPath)));
    final activePreset = wallpaper?.effectiveWallpaperPreset(s.dark);
    final hasPhoto = hasWallpaper &&
        (activePreset?.asset != null ||
            (activePreset?.dynamic ?? false) ||
            (activeWallpaper == 'custom' &&
                wallpaper.effectiveWallpaperPath(s.dark).isNotEmpty));
    // Keep the content at one stable parent/slot. Wrapping it in a new
    // decoration for settings (or switching wallpaper/theme) would dispose
    // the live map and release its display, bringing AMap onto the main screen.
    final showOverlay = !hasWallpaper ||
        wallpaper.wallpaperOverlay ||
        (widget.forceOverlay && !s.liquidGlass);
    return Stack(key: _sceneKey, fit: StackFit.expand, children: [
      if (widget.paintBackground || widget.retainBackground) ...[
        if (widget.paintBackground)
          if (s.technicalFrame || s.liquidGlass || s.nocturne)
            ColoredBox(color: s.background)
          else
            const SizedBox.expand(),
        if (wallpaper != null)
          Opacity(
              opacity: widget.paintBackground ? 1 : 0,
              child: WallpaperImage(
                  appearance: wallpaper,
                  cacheWidth: widget.wallpaperCacheWidth,
                  animateTransition: widget.animateWallpaper,
                  animateDynamic:
                      widget.animateDynamicWallpaper ?? widget.animateWallpaper))
        else if (widget.paintBackground)
          const SizedBox.expand(),
        if (widget.paintBackground &&
            hasWallpaper &&
            isVideo &&
            widget.playVideoWallpaper &&
            !MediaQuery.disableAnimationsOf(context))
          VideoWallpaper(
              path: posterPath, playing: !widget.pauseVideoWallpaper),
        if (widget.paintBackground)
          if (s.nocturne)
            _nocturneBackdrop(s, hasWallpaper, showOverlay)
          else if ((s.technicalFrame || s.liquidGlass) && !hasWallpaper)
            _technicalGradient(s)
          else if ((s.technicalFrame || s.liquidGlass) && showOverlay)
            _technicalWallpaperOverlay(s)
          else if (s.technicalFrame || s.liquidGlass)
            const SizedBox.expand()
          else if (showOverlay)
            _classicBackdrop(s, hasWallpaper)
          else
            const SizedBox.expand(),
      ],
      // 顶栏不再铺对比色带。经典浅色曾经在照片上盖一条 96% 的白带，
      // 状态栏变成一整块白；深色那条黑带更早去掉了。时钟、状态和
      // 「桌面设置」改由 WallpaperInk 按壁纸明暗换字色。
      // Glass above the scene reads the wallpaper's brightness from here.
      LiquidOpticsScope(
          ambientPhase: _opticsActive ? _opticsPhase : null,
          pagePosition: s.liquidOpticsMotion ? widget.pagePosition : null,
          child: WallpaperBrightnessScope(
              brightness: _brightness,
              photo: hasPhoto,
              canvas: s.background,
              sceneKey: _sceneKey,
              darkOverlay: hasWallpaper && showOverlay && s.dark && s.nocturne,
              child: KeyedSubtree(
                  key: const ValueKey('scene-content'), child: widget.child))),
    ]);
  }

  /// 暗夜画布：纯黑铺底 + 左上强调色、右下暖色的两处环境光，
  /// 与 design/desktop-lynk05.html 的画板底一致。有壁纸时只做压暗。
  ///
  /// 画板上那层 80px 的淡网格**不再画**：1920 宽下一屏 24 根线，把留白切成
  /// 一格一格，卡片压上去像贴在作业本上；而且它和「无边界黑」的设计意图
  /// 相反。暗角已经够给出距离感。
  Widget _nocturneBackdrop(SurfaceStyle s, bool hasWallpaper, bool overlay) {
    // 浅色形态：一层压暗都不画。照片原样当底，任何黑色都会把「透明玻璃」
    // 变成「灰玻璃」，也违背「我要看到后面的桌面」这个诉求。
    if (!s.dark) return const SizedBox.shrink();
    if (hasWallpaper) {
      // 暗夜 + 壁纸：
      //  · 压暗从 60% 黑收到 40% —— 原来那层把照片吃得只剩一点灰影，选壁纸等于
      //    选了个黑底（用户 2026-11-13 实车截图就是这个观感）；
      //  · 「叠加主题渐变」这个开关以前在暗夜完全没读，拨了没反应。现在打开时在
      //    照片上再叠一层主题色渐变（左上亮、右下暗，跟 blueGlass 那条同一套做法），
      //    让照片跟主题同调；关掉就是纯照片 + 压暗。
      return Stack(fit: StackFit.expand, children: [
        const DecoratedBox(decoration: BoxDecoration(color: Nocturne.scrim)),
        if (overlay)
          DecoratedBox(
              key: const ValueKey('nocturne-wallpaper-overlay'),
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      stops: const [
                    0,
                    .58,
                    1
                  ],
                      colors: [
                    s.accent.withValues(alpha: .22),
                    s.accent.withValues(alpha: .04),
                    Nocturne.scrimDeep
                  ]))),
      ]);
    }
    return Stack(fit: StackFit.expand, children: [
      DecoratedBox(
          decoration: BoxDecoration(
              gradient: RadialGradient(
                  center: const Alignment(-.72, -.92),
                  radius: 1.1,
                  colors: [
            s.accent.withValues(alpha: .09),
            s.accent.withValues(alpha: 0)
          ]))),
      const DecoratedBox(
          decoration: BoxDecoration(
              gradient: RadialGradient(
                  center: Alignment(.9, 1),
                  radius: 1,
                  colors: [Color(0x17FFB057), Color(0x00FFB057)]))),
      const DecoratedBox(
          decoration: BoxDecoration(
              gradient: RadialGradient(
                  center: Alignment.center,
                  radius: .85,
                  stops: [.52, 1],
                  colors: [Color(0x00000000), Color(0x4D000000)]))),
    ]);
  }

  Widget _technicalGradient(SurfaceStyle s) => DecoratedBox(
      key: const ValueKey('technical-theme-gradient'),
      decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
            Color.lerp(s.background, s.seed, s.dark ? .22 : .12)!,
            s.background,
            Color.lerp(s.background, s.seed, s.dark ? .12 : .08)!,
          ])));

  Widget _technicalWallpaperOverlay(SurfaceStyle s) => DecoratedBox(
      key: const ValueKey('technical-wallpaper-overlay'),
      decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: const [
            0,
            .63,
            1
          ],
              colors: [
            Color.lerp(s.background, s.seed, s.dark ? .42 : .32)!
                .withValues(alpha: s.dark ? .52 : .38),
            s.background.withValues(alpha: s.dark ? .25 : .18),
            Color.lerp(s.background, s.seed, s.dark ? .28 : .22)!
                .withValues(alpha: s.dark ? .42 : .30),
          ])));

  Widget _classicBackdrop(SurfaceStyle s, bool hasWallpaper) => DecoratedBox(
      decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, .5, 1],
              colors: !hasWallpaper
                  ? (s.dark
                      ? const [
                          Color(0xFF0A1018),
                          Color(0xFF131F2C),
                          Color(0xFF0B121B)
                        ]
                      : const [
                          Color(0xFFEDF2F7),
                          Color(0xFFE3EAF2),
                          Color(0xFFF3F7FB)
                        ])
                  : (s.dark
                      ? const [
                          Color(0x4D080E16),
                          Color(0x1E080E16),
                          Color(0x5C080E16)
                        ]
                      : const [
                          Color(0x38EEF3F8),
                          Color(0x1CEEF3F8),
                          Color(0x42EEF3F8)
                        ]))),
      child: hasWallpaper
          ? const SizedBox.expand()
          : DecoratedBox(
              decoration: BoxDecoration(
                  gradient: RadialGradient(
                      center: s.dark
                          ? const Alignment(-.76, -.92)
                          : const Alignment(-.84, -.64),
                      radius: .9,
                      colors: [
                    s.seed.withValues(alpha: s.dark ? .16 : .12),
                    s.seed.withValues(alpha: 0)
                  ])),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      gradient: RadialGradient(
                          center: const Alignment(.7, .36),
                          radius: .8,
                          colors: [
                        (s.dark
                                ? const Color(0xFF79A2B7)
                                : const Color(0xFF9FC0D5))
                            .withValues(alpha: s.dark ? .24 : .42),
                        const Color(0x0079A2B7)
                      ])),
                  child: const SizedBox.expand())));
}

class WallpaperImage extends StatefulWidget {
  final Appearance appearance;
  final BoxFit fit;
  final int cacheWidth;
  final bool animateTransition;
  final bool? animateDynamic;
  const WallpaperImage(
      {super.key,
      required this.appearance,
      this.fit = BoxFit.cover,
      this.cacheWidth = 1920,
      this.animateTransition = true,
      this.animateDynamic});

  @override
  State<WallpaperImage> createState() => _WallpaperImageState();
}

class _WallpaperImageState extends State<WallpaperImage> {
  String _displayedId = '';
  String _displayedPath = '';
  WallpaperPreset? _displayedPreset;
  String _pendingKey = '';
  int _precacheGeneration = 0;
  bool _initialized = false;

  String _frameKeyFor(String id, String path) => '$id|$path';

  bool get _thumbnail =>
      widget.cacheWidth <= SceneBackground.thumbnailMaxWidth;

  ImageProvider? _providerFor(String id, String path, WallpaperPreset? preset) {
    if (preset?.asset != null) {
      if (_thumbnail) return AssetImage(wallpaperThumbnailAsset(preset!.asset!));
      return ResizeImage(
        AssetImage(preset!.asset!),
        width: widget.cacheWidth,
      );
    }
    if (id == 'custom' && path.isNotEmpty) {
      return ResizeImage(
        FileImage(File(path)),
        width: widget.cacheWidth,
      );
    }
    return null;
  }

  void _syncWallpaper({required bool allowAsyncPrecache}) {
    final dark = SurfaceStyle.of(context).dark;
    final nextId = widget.appearance.effectiveWallpaper(dark);
    final nextPath =
        wallpaperPosterPath(widget.appearance.effectiveWallpaperPath(dark));
    final nextPreset = widget.appearance.effectiveWallpaperPreset(dark);
    final nextKey = _frameKeyFor(nextId, nextPath);

    if (!_initialized) {
      _initialized = true;
      _displayedId = nextId;
      _displayedPath = nextPath;
      _displayedPreset = nextPreset;
      _pendingKey = nextKey;
      return;
    }

    if (nextKey == _frameKeyFor(_displayedId, _displayedPath)) {
      _pendingKey = nextKey;
      return;
    }
    if (nextKey == _pendingKey) return;
    _pendingKey = nextKey;

    final provider = _providerFor(nextId, nextPath, nextPreset);
    if (!allowAsyncPrecache || provider == null) {
      _displayedId = nextId;
      _displayedPath = nextPath;
      _displayedPreset = nextPreset;
      return;
    }

    // Pre-decode the incoming wallpaper offscreen before switching AnimatedSwitcher
    // so 30s carousel transitions never flash a blank/black frame on 820A while
    // decoding a 1920x1080 JPEG.
    final gen = ++_precacheGeneration;
    precacheImage(provider, context, onError: (_, __) {}).whenComplete(() {
      if (!mounted || gen != _precacheGeneration) return;
      if (_pendingKey != nextKey) return;
      setState(() {
        _displayedId = nextId;
        _displayedPath = nextPath;
        _displayedPreset = nextPreset;
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncWallpaper(allowAsyncPrecache: _initialized);
  }

  @override
  void didUpdateWidget(covariant WallpaperImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncWallpaper(allowAsyncPrecache: true);
  }

  Widget _buildImage(
      String activeId, String activePath, WallpaperPreset? preset) {
    final key = ValueKey('wallpaper-frame-$activeId|$activePath');
    if (preset?.dynamic == true) {
      final animate = widget.animateDynamic ?? widget.animateTransition;
      if (!animate && _thumbnail) {
        return DynamicWallpaperThumbnail(key: key, presetId: preset!.id);
      }
      return DynamicWallpaper(
        key: key,
        presetId: preset!.id,
        animate: animate,
      );
    }
    if (preset?.asset != null) {
      if (_thumbnail) {
        return Image.asset(wallpaperThumbnailAsset(preset!.asset!),
            key: key,
            fit: widget.fit,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low);
      }
      // cacheWidth already matches the panel width, so this is a 1:1 blit: mipmaps
      // cost VRAM and upload time without changing a single pixel.
      return Image.asset(preset!.asset!,
          key: key,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low);
    }
    if (activeId == 'custom' && activePath.isNotEmpty) {
      return Image.file(File(activePath),
          key: key,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => SizedBox.expand(key: key));
    }
    return SizedBox.expand(key: key);
  }

  Widget _buildTransition(Widget child, Animation<double> animation,
      String style, Widget currentFrame) {
    // Keep the outgoing wallpaper at full opacity underneath while the incoming
    // wallpaper animates cleanly on top — eliminates the 25% midpoint dark dip
    // and black background flashes during carousel switches. Freeze outgoing
    // dynamic wallpapers via TickerMode so 820A never repaints two full-screen
    // CustomPainters concurrently during a transition (using widget identity
    // also handles rapid A -> B -> A switches within the 700ms window).
    if (!identical(child, currentFrame)) {
      return TickerMode(enabled: false, child: child);
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    switch (style) {
      case 'zoom':
        return ClipRect(
          child: FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.08, end: 1.0).animate(curved),
              child: child,
            ),
          ),
        );
      case 'slide':
        return ClipRect(
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.18, 0),
              end: Offset.zero,
            ).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
          ),
        );
      case 'reveal':
        return AnimatedBuilder(
          animation: curved,
          builder: (context, inner) => ClipRect(
            clipper: _WallpaperRevealClipper(curved.value),
            child: Opacity(
              opacity: (curved.value * 1.4).clamp(0.0, 1.0),
              child: inner,
            ),
          ),
          child: child,
        );
      case 'fade':
      default:
        return FadeTransition(opacity: curved, child: child);
    }
  }

  @override
  Widget build(BuildContext context) {
    final frame = _buildImage(_displayedId, _displayedPath, _displayedPreset);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (!widget.animateTransition || reducedMotion) return frame;
    final style = widget.appearance.wallpaperTransition;
    return AnimatedSwitcher(
      key: const ValueKey('wallpaper-animated-switcher'),
      duration: const Duration(milliseconds: 700),
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, animation) =>
          _buildTransition(child, animation, style, frame),
      child: frame,
    );
  }
}

class _WallpaperRevealClipper extends CustomClipper<Rect> {
  final double progress;
  const _WallpaperRevealClipper(this.progress);

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * progress.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(covariant _WallpaperRevealClipper oldClipper) =>
      oldClipper.progress != progress;
}

/// Bare header text adapts to the wallpaper, independently of card light/dark
/// mode. A small glyph halo handles photo detail without painting a full-width
/// white/dark band over the wallpaper.
///
/// 三套皮肤都走这条：浅色模式配深色壁纸时，顶栏和设置标题如果仍用深色字，
/// 会消失在照片里；反过来用一条不透明色带兜可读性，又会把壁纸盖成白块或黑块。
///
/// 墨色按**这块控件自己底下**的壁纸亮度选，不用整张照片的一个标记。雪山晴岚
/// 整图是亮的（天空、雪），底栏左侧却压在暗色岸石上；按整图标记走深色字，
/// 返回和主页图标会消失在石头里。
class WallpaperInk extends StatefulWidget {
  final Appearance appearance;
  final Widget child;
  const WallpaperInk(
      {super.key, required this.appearance, required this.child});

  @override
  State<WallpaperInk> createState() => _WallpaperInkState();
}

class _WallpaperInkState extends State<WallpaperInk> {
  /// Median luma of the wallpaper under this widget. Null until the grid
  /// has been decoded and this box has a size.
  double? _level;
  Size? _sampledSize;
  WallpaperBrightness? _sampledGrid;

  void _sample() {
    if (!mounted) return;
    final scope = WallpaperBrightnessScope.of(context);
    final grid = scope?.brightness;
    final box = context.findRenderObject();
    if (scope == null ||
        grid == null ||
        box is! RenderBox ||
        !box.hasSize ||
        !box.attached) {
      return;
    }
    if (identical(grid, _sampledGrid) &&
        box.size == _sampledSize &&
        _level != null) {
      return;
    }
    final next = scope.levelBehind(box, lightInk: false, percentile: .5);
    _sampledGrid = grid;
    _sampledSize = box.size;
    if (_level != null && (next - _level!).abs() < .02) return;
    setState(() => _level = next);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = widget.appearance;
    final s = SurfaceStyle.of(context);
    final scope = WallpaperBrightnessScope.of(context);
    final activeId = appearance.effectiveWallpaper(s.dark);
    final darkOverlay = scope?.darkOverlay ?? false;
    if (activeId != 'gradient' && scope?.brightness != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sample());
    }
    if (activeId == 'gradient') {
      return widget.child;
    }
    final activePath = appearance.effectiveWallpaperPath(s.dark);
    final customUnavailable = activeId == 'custom' && activePath.isEmpty;
    final dark = darkOverlay
        ? true
        : _level != null
            ? _level! <= WallpaperBrightnessScope.darkBackdropLuma
            : (customUnavailable
                ? s.dark
                : appearance.backgroundIsDark(s.dark));
    final ink = SurfaceStyle.from(
        appearance.copyWith(mode: dark ? 'dark' : 'light'), dark,
        lowPower: s.lowPower);
    return Theme(
        data: launcherTheme(ink),
        child: DefaultTextStyle.merge(
            style: TextStyle(
              color: ink.text,
              // 仅在深底浅字时加轻微锐利投影；浅底深字不加白色发虚光晕，避免标题模糊。
              shadows: dark
                  ? [
                      Shadow(
                        color: Colors.black.withValues(alpha: .42),
                        blurRadius: 2,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : const [],
            ),
            child: IconTheme.merge(
                data: IconThemeData(color: ink.text), child: widget.child)));
  }
}
