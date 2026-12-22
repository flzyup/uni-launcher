import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../controller/launcher_controller.dart';
import '../l10n/uni_l10n.dart';
import '../model/cluster_layout.dart';
import '../model/screen_saver.dart';
import '../model/simulation_mode.dart';
import '../platform/native_gateway.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'analog_clock.dart';
import 'audio_spectrum.dart';
import 'card_content.dart' show GlobalMusicPlayer, mapOf;
import 'minus_one_page.dart';
import 'native_slice_builder.dart';
import 'scene_background.dart';
import 'spectrum_lyric_stage.dart';

/// Animated 3 -> 2 -> 1 countdown shown during the final 3 seconds before entering screensaver.
/// Touching anywhere immediately cancels the countdown and consumes the tap.
class ScreenSaverCountdownOverlay extends StatefulWidget {
  final int digit;
  final VoidCallback onCancel;

  const ScreenSaverCountdownOverlay({
    super.key,
    required this.digit,
    required this.onCancel,
  });

  @override
  State<ScreenSaverCountdownOverlay> createState() =>
      _ScreenSaverCountdownOverlayState();
}

class _ScreenSaverCountdownOverlayState
    extends State<ScreenSaverCountdownOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _tick = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 960),
  );

  @override
  void initState() {
    super.initState();
    _tick.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant ScreenSaverCountdownOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.digit != widget.digit) {
      _tick.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final accent = s.accent;
    final diameter = Design.px(250).clamp(132.0, 280.0);

    return GestureDetector(
      key: const ValueKey('screensaver-countdown'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onCancel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment.center,
            radius: 0.95,
            colors: [
              Colors.black.withValues(alpha: 0.48),
              Colors.black.withValues(alpha: 0.80),
            ],
          ),
        ),
        child: Center(
          child: AnimatedBuilder(
            animation: _tick,
            builder: (context, _) {
              final t = reducedMotion ? 0.5 : _tick.value;
              final double opacity;
              final double scale;
              final double dy;
              // Strong rhythmic inhale/exhale zoom so each digit visibly breathes.
              if (t < 0.18) {
                final u = Curves.easeOutCubic.transform(t / 0.18);
                opacity = u;
                scale = lerpDouble(1.86, 0.90, u)!;
                dy = lerpDouble(-26, 4, u)!;
              } else if (t < 0.38) {
                final u = Curves.easeInOutCubic.transform((t - 0.18) / 0.20);
                opacity = 1;
                scale = lerpDouble(0.90, 1.24, u)!;
                dy = lerpDouble(4, -2, u)!;
              } else if (t < 0.58) {
                final u = Curves.easeInOutCubic.transform((t - 0.38) / 0.20);
                opacity = 1;
                scale = lerpDouble(1.24, 0.94, u)!;
                dy = lerpDouble(-2, 1, u)!;
              } else if (t < 0.76) {
                final u = Curves.easeInOutCubic.transform((t - 0.58) / 0.18);
                opacity = 1;
                scale = lerpDouble(0.94, 1.12, u)!;
                dy = lerpDouble(1, 0, u)!;
              } else {
                final u = Curves.easeInCubic.transform((t - 0.76) / 0.24);
                opacity = 1 - u;
                scale = lerpDouble(1.12, 0.56, u)!;
                dy = lerpDouble(0, 18, u)!;
              }

              final ringProgress = ((widget.digit - t).clamp(0.0, 3.0)) / 3.0;
              final ringBreath =
                  reducedMotion ? 1.0 : 1.0 + math.sin(t * math.pi * 2) * 0.045;
              final rippleU = Curves.easeOutCubic.transform(t);
              final rippleScale = lerpDouble(0.82, 1.62, rippleU)!;
              final rippleOpacity = ((1 - rippleU) * 0.72).clamp(0.0, 1.0);

              final digitText = Text(
                '${widget.digit}',
                key: ValueKey('screensaver-countdown-digit-${widget.digit}'),
                style: TextStyle(
                  fontSize: Design.px(148).clamp(72.0, 168.0),
                  fontWeight: FontWeight.w200,
                  height: 1,
                  letterSpacing: -4,
                  color:
                      Colors.white.withValues(alpha: opacity.clamp(0.0, 1.0)),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              );

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: diameter,
                    height: diameter,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (!reducedMotion)
                          Transform.scale(
                            scale: rippleScale,
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color:
                                      accent.withValues(alpha: rippleOpacity),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        Transform.scale(
                          scale: ringBreath,
                          child: CustomPaint(
                            size: Size.square(diameter),
                            painter: _CountdownRingPainter(
                              progress: ringProgress,
                              color: accent,
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: opacity.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, dy),
                            child: Transform.scale(
                              scale: scale,
                              child: digitText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: Design.px(18)),
                  Text(
                    l10n('即将进入屏保，轻触取消'),
                    style: TextStyle(
                      fontSize: Design.px(16).clamp(11.0, 18.0),
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  const _CountdownRingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..color = Colors.white.withValues(alpha: 0.16);
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = color;
    final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    if (sweep > 0.001) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(rect, -math.pi / 2, sweep, false, arc);
    }
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// Full-screen screensaver surface supporting all visual modes, dim scrim,
/// gentle burn-in pixel shift, and safe tap-to-wake handling.
class ScreenSaverOverlay extends StatefulWidget {
  final LauncherController controller;
  final ScreenSaverConfig config;
  final VoidCallback onWake;
  /// Desktop screensaver sits on the live SceneBackground, so minus-one leaves
  /// the wallpaper unpainted. UNI特色屏 has no desktop underneath and must
  /// paint its own wallpaper.
  final bool paintBackground;
  /// Keep screensaver content inside the cluster top/bottom toolbar safe band.
  /// Wallpaper and other full-screen backdrops still paint edge to edge.
  final bool clusterSafeArea;

  const ScreenSaverOverlay({
    super.key,
    required this.controller,
    required this.config,
    required this.onWake,
    this.paintBackground = false,
    this.clusterSafeArea = false,
  });

  @override
  State<ScreenSaverOverlay> createState() => _ScreenSaverOverlayState();
}

class _ScreenSaverOverlayState extends State<ScreenSaverOverlay> {
  Timer? _clockTimer;
  Timer? _shiftTimer;
  DateTime _now = DateTime.now();
  int _shiftStep = 0;

  static const _shiftOffsets = <Offset>[
    Offset(0, 0),
    Offset(12, -8),
    Offset(-10, 10),
    Offset(8, 12),
    Offset(-12, -6),
  ];

  bool get _needsMinuteClock {
    final mode = widget.config.mode;
    return mode == ScreenSaverConfig.modeMinimalClock ||
        mode == ScreenSaverConfig.modePureBlack;
  }

  @override
  void initState() {
    super.initState();
    _scheduleClock();
    _scheduleShift();
  }

  @override
  void didUpdateWidget(covariant ScreenSaverOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.burnInShift != widget.config.burnInShift) {
      _scheduleShift();
    }
    if (oldWidget.config.mode != widget.config.mode) {
      _scheduleClock();
    }
  }

  void _scheduleClock() {
    _clockTimer?.cancel();
    if (!_needsMinuteClock) return;
    final now = DateTime.now();
    final waitMs =
        ((60 - now.second) * 1000 - now.millisecond + 80).clamp(100, 60200);
    _clockTimer = Timer(Duration(milliseconds: waitMs), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleClock();
    });
  }

  void _scheduleShift() {
    _shiftTimer?.cancel();
    if (!widget.config.burnInShift) return;
    _shiftTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted) return;
      setState(() => _shiftStep = (_shiftStep + 1) % _shiftOffsets.length);
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _shiftTimer?.cancel();
    super.dispose();
  }

  Offset _currentShift({double multiplier = 1.0}) {
    if (!widget.config.burnInShift) return Offset.zero;
    final base = _shiftOffsets[_shiftStep];
    return Offset(base.dx * multiplier, base.dy * multiplier);
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.config.mode;
    final dimOpacity = (widget.config.dimPercent / 100.0).clamp(0.0, 0.8);

    // Reuse the existing full-screen player. Screensaver hides the close
    // button and the top-right source picker; transport stays interactive.
    if (mode == ScreenSaverConfig.modeMusicPlayer) {
      return Stack(
        key: const ValueKey('screensaver-mode-musicPlayer'),
        fit: StackFit.expand,
        children: [
          GlobalMusicPlayer(
            controller: widget.controller,
            showCloseButton: false,
            fullScreenScreensaver: true,
            clusterSafeContent: widget.clusterSafeArea,
            onDismiss: widget.onWake,
          ),
          if (dimOpacity > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: dimOpacity),
                ),
              ),
            ),
        ],
      );
    }

    Widget content = switch (mode) {
      ScreenSaverConfig.modeMinusOne => _buildMinusOne(context),
      ScreenSaverConfig.modeWallpaperClock => _buildWallpaperClock(context),
      ScreenSaverConfig.modeSpectrumText => _buildSpectrumText(context),
      ScreenSaverConfig.modePureBlack => _buildPureBlack(context),
      _ => _buildMinimalClock(context),
    };

    return GestureDetector(
      key: ValueKey('screensaver-mode-$mode'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onWake,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AbsorbPointer(child: content),
          if (dimOpacity > 0 && mode != ScreenSaverConfig.modePureBlack)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: dimOpacity),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _clusterSafe(Widget child) {
    if (!widget.clusterSafeArea) return child;
    return ClusterLayout.insetFeatureContent(child);
  }

  Widget _buildMinusOne(BuildContext context) {
    // 壁纸由桌面 SceneBackground 持续播放；这里只叠负一屏内容，避免重开视频或冻住动态壁纸。
    return SceneBackground(
      appearance: widget.controller.appearance,
      paintBackground: widget.paintBackground,
      playVideoWallpaper: widget.paintBackground &&
          widget.controller.gateway is AndroidGateway,
      animateDynamicWallpaper: true,
      child: _clusterSafe(
        MinusOnePage(
          key: const ValueKey('screensaver-minus-one-content'),
          controller: widget.controller,
          screensaverContentOnly: true,
        ),
      ),
    );
  }

  String _timeString() {
    final h = _now.hour.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _dateString() {
    const weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final wd = l10n(weekdays[(_now.weekday - 1).clamp(0, 6)]);
    return l10n('${_now.month}月${_now.day}日 $wd');
  }

  Widget _buildNowPlayingPill(Map<String, dynamic> native, Color accent) {
    if (!widget.config.showMediaOnClock) return const SizedBox.shrink();
    final media = mapOf(native['media']);
    final demo = mediaIsDemo(native);
    final playing = media['playing'] == true || demo;
    final title = '${media['title'] ?? ''}'.trim();
    if (!playing || title.isEmpty) return const SizedBox.shrink();
    final artist = '${media['artist'] ?? ''}'.trim();
    final text = artist.isEmpty ? title : '$title · $artist';
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: Design.px(20), vertical: Design.px(9)),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.graphic_eq_rounded, size: Design.px(18), color: accent),
          SizedBox(width: Design.px(8)),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: Design.px(780)),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Design.px(18),
                color: Colors.white.withValues(alpha: 0.88),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClockFace({
    required Color textColor,
    required Color metaColor,
    required double timeSize,
    required double shiftMultiplier,
    String? extraMeta,
    bool shadow = false,
  }) {
    final shift = _currentShift(multiplier: shiftMultiplier);
    final shadows = shadow
        ? [
            Shadow(
              color: Colors.black.withValues(alpha: 0.48),
              blurRadius: 28,
              offset: const Offset(0, 6),
            )
          ]
        : null;
    return TweenAnimationBuilder<Offset>(
      duration: const Duration(milliseconds: 1200),
      curve: Curves.easeInOut,
      tween: Tween<Offset>(end: shift),
      builder: (context, animatedShift, child) =>
          Transform.translate(offset: animatedShift, child: child),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _timeString(),
            style: TextStyle(
              fontSize: timeSize,
              fontWeight: FontWeight.w200,
              height: 1.0,
              letterSpacing: -4,
              color: textColor,
              fontFeatures: const [FontFeature.tabularFigures()],
              shadows: shadows,
            ),
          ),
          SizedBox(height: Design.px(14)),
          Text(
            extraMeta == null || extraMeta.isEmpty
                ? _dateString()
                : '${_dateString()} · $extraMeta',
            style: TextStyle(
              fontSize: Design.px(24),
              letterSpacing: 0.6,
              color: metaColor,
              shadows: shadows,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMinimalClock(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final accent = s.accent;
    return _MinimalOrbBackdrop(
      accent: accent,
      child: NativeSliceBuilder(
        valueListenable: widget.controller.native,
        select: (n) => [n['media'], n['weather']],
        builder: (context, native) {
          final weather = mapOf(native['weather']);
          final temp = weather['temperature'];
          final desc = l10n('${weather['description'] ?? ''}'.trim());
          final extra = temp != null ? '$temp° $desc'.trim() : desc;
          return _clusterSafe(
            Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: _buildClockFace(
                    textColor: Colors.white.withValues(alpha: 0.94),
                    metaColor: Colors.white.withValues(alpha: 0.68),
                    timeSize: Design.px(176),
                    shiftMultiplier: 1.0,
                    extraMeta: extra,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: Design.px(64),
                  child: Center(child: _buildNowPlayingPill(native, accent)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildWallpaperClock(BuildContext context) {
    final accent = SurfaceStyle.of(context).accent;
    return SceneBackground(
      appearance: widget.controller.appearance,
      playVideoWallpaper: false,
      animateDynamicWallpaper: false,
      child: NativeSliceBuilder(
        valueListenable: widget.controller.native,
        select: (n) => [n['media']],
        builder: (context, native) {
          return _clusterSafe(
            Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Transform.translate(
                    offset: _currentShift(multiplier: 0.8),
                    child: AnalogClock3D(
                      size: analogClockSize(context),
                      style: widget.config.clockStyle,
                      palette: widget.config.clockPalette,
                      accent: accent,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: Design.px(64),
                  child: Center(child: _buildNowPlayingPill(native, accent)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSpectrumText(BuildContext context) {
    final accent = SurfaceStyle.of(context).accent;
    return SceneBackground(
      appearance: widget.controller.appearance,
      playVideoWallpaper: widget.controller.gateway is AndroidGateway,
      animateDynamicWallpaper: true,
      child: NativeSliceBuilder(
        valueListenable: widget.controller.native,
        select: (n) => [n['media']],
        builder: (context, native) {
          final media = mapOf(native['media']);
          final demo = mediaIsDemo(native);
          final playing = mediaSpectrumPlaying(media, demo: demo) || demo;
          return _clusterSafe(
            Transform.translate(
              offset: _currentShift(multiplier: 0.6),
              child: SpectrumLyricStage(
                media: media,
                customText: widget.config.spectrumText,
                useCustomText: widget.config.spectrumUsesCustomText,
                playing: playing,
                accent: accent,
                fillHeight: widget.clusterSafeArea,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPureBlack(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: _clusterSafe(
        Center(
          child: _buildClockFace(
            textColor: Colors.white.withValues(alpha: 0.44),
            metaColor: Colors.white.withValues(alpha: 0.32),
            timeSize: Design.px(164),
            shiftMultiplier: 1.5,
          ),
        ),
      ),
    );
  }
}

class _OrbSpec {
  final double baseX;
  final double baseY;
  final double ampX;
  final double ampY;
  final double freqX;
  final double freqY;
  final double baseR;
  final double ampR;
  final double freqR;
  final double phase;
  final double alpha;
  final bool ringed;
  final bool softWhite;

  const _OrbSpec({
    required this.baseX,
    required this.baseY,
    required this.ampX,
    required this.ampY,
    required this.freqX,
    required this.freqY,
    required this.baseR,
    required this.ampR,
    required this.freqR,
    required this.phase,
    required this.alpha,
    this.ringed = false,
    this.softWhite = false,
  });
}

const _minimalOrbs = <_OrbSpec>[
  // Huge slow ambient orb
  _OrbSpec(
    baseX: 0.22,
    baseY: 0.28,
    ampX: 0.19,
    ampY: 0.16,
    freqX: 0.28,
    freqY: 0.20,
    baseR: 0.44,
    ampR: 0.15,
    freqR: 0.34,
    phase: 0.4,
    alpha: 0.24,
  ),
  // Large secondary orb on opposite side
  _OrbSpec(
    baseX: 0.78,
    baseY: 0.70,
    ampX: 0.21,
    ampY: 0.17,
    freqX: 0.22,
    freqY: 0.31,
    baseR: 0.36,
    ampR: 0.14,
    freqR: 0.26,
    phase: 1.9,
    alpha: 0.20,
    softWhite: true,
  ),
  // Medium breathing orb with crisp hairline ring
  _OrbSpec(
    baseX: 0.68,
    baseY: 0.24,
    ampX: 0.24,
    ampY: 0.20,
    freqX: 0.38,
    freqY: 0.24,
    baseR: 0.23,
    ampR: 0.10,
    freqR: 0.44,
    phase: 3.1,
    alpha: 0.18,
    ringed: true,
  ),
  // Medium-small drifting orb
  _OrbSpec(
    baseX: 0.26,
    baseY: 0.78,
    ampX: 0.22,
    ampY: 0.18,
    freqX: 0.34,
    freqY: 0.42,
    baseR: 0.19,
    ampR: 0.085,
    freqR: 0.38,
    phase: 4.5,
    alpha: 0.17,
    ringed: true,
    softWhite: true,
  ),
  // Small crisp floating circle
  _OrbSpec(
    baseX: 0.50,
    baseY: 0.52,
    ampX: 0.32,
    ampY: 0.26,
    freqX: 0.48,
    freqY: 0.35,
    baseR: 0.11,
    ampR: 0.055,
    freqR: 0.54,
    phase: 5.2,
    alpha: 0.21,
    ringed: true,
  ),
  // Tiny accent bubble
  _OrbSpec(
    baseX: 0.86,
    baseY: 0.42,
    ampX: 0.18,
    ampY: 0.30,
    freqX: 0.52,
    freqY: 0.32,
    baseR: 0.075,
    ampR: 0.04,
    freqR: 0.60,
    phase: 2.6,
    alpha: 0.22,
  ),
];

/// Smoothly drifting, resizing theme-harmonious circles behind the minimal clock.
/// Uses radial gradients + thin outlines only (zero blurs or BackdropFilters).
class _MinimalOrbBackdrop extends StatefulWidget {
  final Color accent;
  final Widget child;

  const _MinimalOrbBackdrop({
    required this.accent,
    required this.child,
  });

  @override
  State<_MinimalOrbBackdrop> createState() => _MinimalOrbBackdropState();
}

class _MinimalOrbBackdropState extends State<_MinimalOrbBackdrop>
    with SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final AnimationController _clock = AnimationController(
    vsync: this,
    // Pure linear clock tick; each orb derives its own smooth organic wave.
    duration: const Duration(seconds: 600),
  );
  late final double _seedOffset = _rng.nextDouble() * 40.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    // Zero blurs or BackdropFilters here, so keep vsync-smooth motion even
    // when AdaptiveQuality turns on lowPower (which disables real-time blurs).
    if (!disableAnim && ticking) {
      if (!_clock.isAnimating) _clock.repeat();
    } else {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF06090D)),
        RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('screensaver-minimal-orbs'),
            painter: _MinimalOrbPainter(
              accent: widget.accent,
              animation: _clock,
              seedOffset: _seedOffset,
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _MinimalOrbPainter extends CustomPainter {
  final Color accent;
  final Animation<double> animation;
  final double seedOffset;

  // Pre-bake one unit-circle shader per orb so paint() allocates zero Shaders/Paints.
  late final List<Paint> _orbFills = [
    for (final orb in _minimalOrbs)
      Paint()
        ..style = PaintingStyle.fill
        ..shader = RadialGradient(
          colors: [
            _colorOf(orb).withValues(alpha: orb.alpha),
            _colorOf(orb).withValues(alpha: orb.alpha * 0.42),
            _colorOf(orb).withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.58, 1.0],
        ).createShader(const Rect.fromLTWH(-1, -1, 2, 2)),
  ];
  late final List<Color> _ringColors = [
    for (final orb in _minimalOrbs)
      _colorOf(orb).withValues(alpha: (orb.alpha * 1.25).clamp(0.0, 1.0)),
  ];
  final Paint _stroke = Paint()..style = PaintingStyle.stroke;

  Color _colorOf(_OrbSpec orb) {
    final softTint =
        Color.lerp(accent, const Color(0xFFEAF2F6), 0.50) ?? accent;
    return orb.softWhite ? softTint : accent;
  }

  _MinimalOrbPainter({
    required this.accent,
    required this.animation,
    required this.seedOffset,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final time = animation.value * 600.0 + seedOffset;

    for (var i = 0; i < _minimalOrbs.length; i++) {
      final orb = _minimalOrbs[i];
      final t = time + orb.phase * 4.0;
      final cx = size.width *
          (orb.baseX +
              math.sin(t * orb.freqX + orb.phase) * orb.ampX +
              math.cos(t * orb.freqX * 0.53 + orb.phase * 1.7) *
                  orb.ampX *
                  0.35);
      final cy = size.height *
          (orb.baseY +
              math.cos(t * orb.freqY + orb.phase * 1.3) * orb.ampY +
              math.sin(t * orb.freqY * 0.47 + orb.phase * 0.9) *
                  orb.ampY *
                  0.35);
      final radius = (unit *
              (orb.baseR +
                  math.sin(t * orb.freqR + orb.phase * 2.1) * orb.ampR))
          .clamp(12.0, unit * 0.72);

      canvas.save();
      canvas.translate(cx, cy);
      canvas.scale(radius, radius);
      canvas.drawCircle(Offset.zero, 1.0, _orbFills[i]);
      if (orb.ringed) {
        _stroke
          ..color = _ringColors[i]
          ..strokeWidth = 1.2 / radius;
        canvas.drawCircle(Offset.zero, 0.72, _stroke);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _MinimalOrbPainter old) =>
      old.accent != accent ||
      old.animation != animation ||
      old.seedOffset != seedOffset;
}
