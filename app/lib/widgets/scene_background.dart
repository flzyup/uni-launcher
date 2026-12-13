import 'dart:io';
import 'package:flutter/material.dart';
import '../model/appearance.dart';
import '../theme/launcher_theme.dart';
import 'dock_background_contrast.dart';

class SceneBackground extends StatelessWidget {
  final Widget child;
  final Appearance? appearance;
  final int wallpaperCacheWidth;
  final bool forceOverlay;
  final bool protectText;
  final bool animateWallpaper;
  final bool sampleDockContrast;
  const SceneBackground(
      {super.key,
      required this.child,
      this.appearance,
      this.wallpaperCacheWidth = 1920,
      this.forceOverlay = false,
      this.protectText = false,
      this.sampleDockContrast = false,
      this.animateWallpaper = true});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final wallpaper = appearance;
    final activeWallpaper = wallpaper?.effectiveWallpaper(s.dark) ?? 'gradient';
    final hasWallpaper = wallpaper != null && activeWallpaper != 'gradient';
    // Keep the content at one stable parent/slot. Wrapping it in a new
    // decoration for settings (or switching wallpaper/theme) would dispose
    // the live map and release its display, bringing AMap onto the main screen.
    final showOverlay = !hasWallpaper ||
        wallpaper.wallpaperOverlay ||
        (forceOverlay && !s.liquidGlass);
    return DockBackgroundContrast(
      enabled: sampleDockContrast && wallpaper?.dockTransparent == true,
      background: Stack(fit: StackFit.expand, children: [
      if (s.technicalFrame || s.liquidGlass || s.nocturne)
        ColoredBox(color: s.background)
      else
        const SizedBox.expand(),
      if (wallpaper != null)
        WallpaperImage(
            appearance: wallpaper,
            cacheWidth: wallpaperCacheWidth,
            animateTransition: animateWallpaper)
      else
        const SizedBox.expand(),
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
      // Text outside cards (clock/status and settings heading) must remain
      // readable when a fixed light/dark mode is paired with the opposite photo.
      //
      // 暗夜不画这条（2026-11-18，用户要求）：它已经把整屏压过一层 40% 黑
      // （见 _nocturneBackdrop），再叠一条 96% 不透明的顶部黑带，壁纸基本就
      // 看不见了。暗夜要的是「看到后面的桌面」，不是一条黑边。
      // 液态玻璃本来就不画（走 WallpaperInk 的光晕）。
      //
      // 经典**深色**现在同样不画（2026-11-19，用户报「经典深色顶栏被一块黑
      // 遮挡」）：它压在照片上时也整屏铺了一层 70% 深蓝（见 _classicBackdrop
      // 的 0xB30A151C），白字本来就压得住，那条 96% 黑带只剩副作用——顶栏
      // 一整块发黑，跟暗夜当初一模一样。浅色保留：深色照片 + 深色字时那张
      // 浅色带仍然负担可读性，而它本身不刺眼。
      if (hasWallpaper &&
          !s.liquidGlass &&
          !s.nocturne &&
          !s.dark &&
          (protectText || forceOverlay))
        Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.sizeOf(context).width /
                1920 *
                (forceOverlay ? 220 : 96),
            child: IgnorePointer(
                child: DecoratedBox(
                    key: const ValueKey('scene-text-contrast-scrim'),
                    decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [
                          0,
                          .75,
                          1
                        ],
                            colors: [
                          s.background.withValues(alpha: .96),
                          s.background.withValues(alpha: .94),
                          s.background.withValues(alpha: 0)
                        ])))))
      else
        const SizedBox.expand(),
    ]),
      child: KeyedSubtree(key: const ValueKey('scene-content'), child: child),
    );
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
                    (s.dark ? const Color(0xFF79A2B7) : const Color(0xFF9FC0D5))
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
  const WallpaperImage(
      {super.key,
      required this.appearance,
      this.fit = BoxFit.cover,
      this.cacheWidth = 1920,
      this.animateTransition = true});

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

  ImageProvider? _providerFor(
      String id, String path, WallpaperPreset? preset) {
    if (preset?.asset != null) {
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
    final nextPath = widget.appearance.effectiveWallpaperPath(dark);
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
    if (preset?.asset != null) {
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
      String style, Key currentKey) {
    // Keep the outgoing wallpaper at full opacity underneath while the incoming
    // wallpaper animates cleanly on top — eliminates the 25% midpoint dark dip
    // and black background flashes during carousel switches.
    if (child.key != currentKey) return child;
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
    final currentKey = frame.key!;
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
          _buildTransition(child, animation, style, currentKey),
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
class WallpaperInk extends StatelessWidget {
  final Appearance appearance;
  final Widget child;
  const WallpaperInk(
      {super.key, required this.appearance, required this.child});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final activeId = appearance.effectiveWallpaper(s.dark);
    if (!s.liquidGlass || activeId == 'gradient') {
      return child;
    }
    final activePath = appearance.effectiveWallpaperPath(s.dark);
    final customUnavailable = activeId == 'custom' && activePath.isEmpty;
    final dark =
        customUnavailable ? s.dark : appearance.backgroundIsDark(s.dark);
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
                data: IconThemeData(color: ink.text), child: child)));
  }
}
