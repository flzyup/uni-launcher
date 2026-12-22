import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../controller/launcher_controller.dart';
import '../l10n/uni_l10n.dart';
import '../model/feature_screen.dart';
import '../model/lyric_timeline.dart';
import '../model/lyrics.dart';
import '../model/traffic_light.dart';
import '../platform/native_gateway.dart';
import '../theme/launcher_theme.dart';
import 'audio_spectrum.dart';
import 'native_slice_builder.dart';
import 'scene_background.dart';

/// Renders UNI特色屏's classic round instrument modes:
/// - [FeatureScreenConfig.modeTwinDial] (双炮筒 / Plan A): frames the OEM
///   left speed/ACC block as the left dial core + center fusion stage + right
///   RPM/Trip dial.
/// - [FeatureScreenConfig.modeMegaDial] (大炮筒 / Plan B): concentric dual-ring
///   mega-dial (outer speedometer/mileage ring, inner battery/fuel + throttle
///   segmented arcs) + customizable right wing.
///
/// Built with zero real-time [BackdropFilter] blurs so Snapdragon 820A stays smooth.
class FeatureClusterStage extends StatelessWidget {
  final LauncherController controller;
  final FeatureScreenConfig config;
  final bool previewMode;

  const FeatureClusterStage({
    super.key,
    required this.controller,
    required this.config,
    this.previewMode = false,
  });

  String _currentLyric(Map<String, dynamic> media) {
    for (final key in ['lyricLine', 'lyric', 'currentLyric']) {
      final live = '${media[key] ?? ''}'.trim();
      if (live.isNotEmpty) return live;
    }
    final timeline = LyricTimeline.parse(media['lyricTimeline']);
    final lyrics = timeline.lines.isEmpty
        ? Lyrics.parse(media['lyrics'])
        : Lyrics.fromTimeline(timeline);
    if (lyrics.lines.isEmpty) return '';
    final clock = MediaTimeline.fromJson(media);
    final pos =
        clock.known ? clock.at(DateTime.now().millisecondsSinceEpoch) : 0;
    var index = clock.known ? lyrics.activeAt(pos) : -1;
    if (index < 0) index = 0;
    return lyrics.lines[index.clamp(0, lyrics.lines.length - 1)].text.trim();
  }

  @override
  Widget build(BuildContext context) {
    final useDesktopWallpaper =
        config.wallpaper == FeatureScreenConfig.wallpaperDesktop &&
            (previewMode ||
                config.navFusionMode != FeatureScreenConfig.navBackdrop);
    final needsLyrics = config.showIntegratedLyrics ||
        config.mode == FeatureScreenConfig.modeMinimalGt ||
        (config.mode == FeatureScreenConfig.modeTwinDial &&
            config.centerSlot == FeatureScreenConfig.centerLyrics) ||
        (config.mode == FeatureScreenConfig.modeMegaDial &&
            config.rightSlot == FeatureScreenConfig.rightLyrics);
    // Keep desktop dynamic wallpaper crisp at low-power 15 Hz on the secondary
    // cluster display (zero blur loss; needles stay full vsync 60 fps).
    final bgChild = NativeSliceBuilder(
      valueListenable: controller.native,
      select: (n) => [
        n['vehicle'],
        if (needsLyrics || config.spectrumStyle != FeatureScreenConfig.spectrumOff)
          n['media'],
        n['trafficLights'],
        n['navigation'],
        n['dark'],
        n['demo'],
      ],
      builder: (context, native) {
        final media = (needsLyrics ||
                    config.spectrumStyle != FeatureScreenConfig.spectrumOff) &&
                native['media'] is Map
            ? Map<String, dynamic>.from(native['media'] as Map)
            : const <String, dynamic>{};
        final data = FeatureClusterData.fromNative(
          native,
          lyricLine: needsLyrics ? _currentLyric(media) : '',
        );
        final palette =
            FeatureDialPalette.resolve(config.theme, data.driveMode);
        final dark = native['dark'] != false;
        return _ClusterCanvas(
          config: config,
          data: data,
          palette: palette,
          nightDim: dark,
          previewMode: previewMode,
        );
      },
    );
    final scene = SceneBackground(
      appearance: controller.appearance,
      wallpaperCacheWidth: 1920,
      measureBrightness: false,
      paintBackground: useDesktopWallpaper,
      playVideoWallpaper: useDesktopWallpaper,
      animateWallpaper: useDesktopWallpaper,
      animateDynamicWallpaper: useDesktopWallpaper,
      child: bgChild,
    );
    final dark = controller.native.value['dark'] != false;
    return RepaintBoundary(
      key: ValueKey('feature-mode-${config.mode}'),
      child: useDesktopWallpaper
          ? Theme(
              data: launcherTheme(SurfaceStyle.from(
                controller.appearance,
                dark,
                adaptToWallpaper: true,
                lowPower: true,
              )),
              child: scene,
            )
          : scene,
    );
  }
}

/// Lightweight preview widget for the settings screen right-hand card.
class FeatureClusterMiniPreview extends StatelessWidget {
  final FeatureScreenConfig config;
  final FeatureClusterData? data;

  const FeatureClusterMiniPreview({
    super.key,
    required this.config,
    this.data,
  });

  @override
  Widget build(BuildContext context) {
    final sample = data ??
        const FeatureClusterData(
          demo: true,
          connected: true,
          speedKmh: 82,
          rpm: 2450,
          batteryPercent: 76,
          fuelPercent: 72,
          throttlePercent: 42,
          odometerKm: 38512,
          rangeKm: 468,
          tripKm: 42.6,
          avgFuel: 6.4,
          oilTempC: 91,
          coolantTempC: 89,
          gear: 'D4',
          driveMode: 'COMFORT',
          energyFlow: 'HYBRID',
          flPressure: 2.4,
          frPressure: 2.4,
          rlPressure: 2.3,
          rrPressure: 2.3,
          trafficLights: [
            TrafficSignal(direction: 'left', lamp: 'red', countdownSeconds: 21),
            TrafficSignal(
                direction: 'straight', lamp: 'green', countdownSeconds: 14),
          ],
          trackTitle: '夜曲',
          trackArtist: '周杰伦',
          lyricLine: '风吹过蔚蓝海岸 穿过霓虹的夜',
          playing: true,
        );
    final palette = FeatureDialPalette.resolve(config.theme, sample.driveMode);
    return _ClusterCanvas(
      config: config,
      data: sample,
      palette: palette,
      nightDim: true,
      previewMode: true,
    );
  }
}

/// Frame-rate-independent exponential gauge damping modeled after
/// [AnalogClock3D]: repaints only the [CustomPaint] layer via [Listenable]
/// (zero widget rebuilds per frame) and stops the ticker automatically once
/// every needle/arc converges to its target (0% CPU when parked/steady).
class ClusterGaugeMotion extends ChangeNotifier {
  static const double _tauSpeed = 0.16;
  static const double _tauRpm = 0.11;
  static const double _tauRange = 0.30;
  static const double _tauEnergy = 0.30;
  static const double _tauRightArc = 0.14;

  bool _initialized = false;
  double? speedKmh;
  double? rpm;
  double? rangeKm;
  double? energyPercent;
  double? throttlePercent;
  double rightArcRatio = 0.0;
  double spectrumPhase = 0.0;
  bool _spectrumActive = false;

  double? _tSpeed;
  double? _tRpm;
  double? _tRange;
  double? _tEnergy;
  double? _tThrottle;
  double _tRightArc = 0.0;

  void setSpectrumActive(bool active) {
    _spectrumActive = active;
  }

  static double targetRightArcRatio(FeatureClusterData data) {
    final throttlePct = data.throttlePercent;
    if (throttlePct != null) return (throttlePct / 100.0).clamp(0.0, 1.0);
    return switch (data.energyFlowKind) {
      'regen' => 0.62,
      'discharge' => 0.55,
      'engine' => 0.35,
      _ => 0.0,
    };
  }

  /// Updates targets from live data. Returns `true` if any value still needs
  /// vsync interpolation ticks.
  bool updateTarget(FeatureClusterData data, {required bool immediate}) {
    final nextRightArc = targetRightArcRatio(data);
    final nextEnergy = data.primaryEnergyPercent;

    _tSpeed = data.speedKmh?.clamp(0.0, 260.0);
    _tRpm = data.rpm?.clamp(0.0, 8000.0);
    _tRange = data.rangeKm?.clamp(0.0, 600.0);
    _tEnergy = nextEnergy?.clamp(0.0, 100.0);
    _tThrottle = data.throttlePercent?.clamp(0.0, 100.0);
    _tRightArc = nextRightArc;

    if (!_initialized || immediate) {
      _initialized = true;
      speedKmh = _tSpeed;
      rpm = _tRpm;
      rangeKm = _tRange;
      energyPercent = _tEnergy;
      throttlePercent = _tThrottle;
      rightArcRatio = _tRightArc;
      notifyListeners();
      return false;
    }

    // Seed newly available nullable values from 0 so they sweep in gracefully.
    if (speedKmh == null && _tSpeed != null) speedKmh = 0.0;
    if (_tSpeed == null) speedKmh = null;
    if (rpm == null && _tRpm != null) rpm = 0.0;
    if (_tRpm == null) rpm = null;
    if (rangeKm == null && _tRange != null) rangeKm = _tRange;
    if (_tRange == null) rangeKm = null;
    if (energyPercent == null && _tEnergy != null) energyPercent = _tEnergy;
    if (_tEnergy == null) energyPercent = null;
    if (throttlePercent == null && _tThrottle != null) throttlePercent = 0.0;
    if (_tThrottle == null) throttlePercent = null;

    return hasPending;
  }

  bool get hasPending =>
      _spectrumActive ||
      _differs(speedKmh, _tSpeed, 0.05) ||
      _differs(rpm, _tRpm, 2.0) ||
      _differs(rangeKm, _tRange, 0.2) ||
      _differs(energyPercent, _tEnergy, 0.05) ||
      _differs(throttlePercent, _tThrottle, 0.05) ||
      (rightArcRatio - _tRightArc).abs() > 0.002;

  static bool _differs(double? cur, double? target, double eps) =>
      cur != null && target != null && (cur - target).abs() > eps;

  static double? _damp(
    double? cur,
    double? target,
    double dt,
    double tau,
    double eps,
  ) {
    if (target == null) return null;
    if (cur == null) return target;
    final delta = target - cur;
    if (delta.abs() <= eps) return target;
    final alpha = 1.0 - math.exp(-dt / tau);
    return cur + delta * alpha;
  }

  /// Advances interpolation by [dtSeconds] (clamped to <=50ms against stalls).
  /// Returns `true` if more ticks are needed.
  bool step(double dtSeconds) {
    final dt = dtSeconds.clamp(0.0, 0.05);
    speedKmh = _damp(speedKmh, _tSpeed, dt, _tauSpeed, 0.05);
    rpm = _damp(rpm, _tRpm, dt, _tauRpm, 2.0);
    rangeKm = _damp(rangeKm, _tRange, dt, _tauRange, 0.2);
    energyPercent = _damp(energyPercent, _tEnergy, dt, _tauEnergy, 0.05);
    throttlePercent = _damp(throttlePercent, _tThrottle, dt, _tauRightArc, 0.05);
    rightArcRatio =
        _damp(rightArcRatio, _tRightArc, dt, _tauRightArc, 0.002) ?? 0.0;
    if (_spectrumActive) {
      spectrumPhase = (spectrumPhase + dt * 2.8) % (math.pi * 200.0);
    }
    notifyListeners();
    return hasPending;
  }
}

class _ClusterCanvas extends StatefulWidget {
  final FeatureScreenConfig config;
  final FeatureClusterData data;
  final FeatureDialPalette palette;
  final bool nightDim;
  final bool previewMode;

  const _ClusterCanvas({
    required this.config,
    required this.data,
    required this.palette,
    required this.nightDim,
    required this.previewMode,
  });

  @override
  State<_ClusterCanvas> createState() => _ClusterCanvasState();
}

class _ClusterCanvasState extends State<_ClusterCanvas>
    with SingleTickerProviderStateMixin {
  final ClusterGaugeMotion _motion = ClusterGaugeMotion();
  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastElapsed = Duration.zero;
  bool _smooth = true;
  bool _armed = false;
  int? _navTextureId;
  double _navTexW = 512;
  double _navTexH = 320;
  bool _navAttachInFlight = false;
  Timer? _navRetryTimer;

  bool get _wantsNavMirror =>
      !widget.previewMode &&
      widget.config.navFusionMode == FeatureScreenConfig.navInset;

  void _syncNavMirror() {
    _navRetryTimer?.cancel();
    _navRetryTimer = null;
    if (!_wantsNavMirror) {
      if (_navTextureId != null) {
        setState(() => _navTextureId = null);
      }
      unawaited(AndroidGateway.methods
          .invokeMethod<void>('detachNavMirror')
          .onError<PlatformException>((_, __) {})
          .onError<MissingPluginException>((_, __) {}));
      return;
    }
    if (_navTextureId != null || _navAttachInFlight) return;
    _navAttachInFlight = true;
    final isBackdrop =
        widget.config.navFusionMode == FeatureScreenConfig.navBackdrop;
    // Keep secondary map buffer compact (512x320 for inset, 960x540 for dimmed
    // backdrop) so Adreno 530 stays smooth on both desktop and cluster.
    final args = {
      'maxWidth': isBackdrop ? 960 : 512,
      'maxHeight': isBackdrop ? 540 : 320,
    };
    unawaited(AndroidGateway.methods
        .invokeMapMethod<String, dynamic>('attachNavMirror', args)
        .then((res) {
          if (!mounted) return;
          _navAttachInFlight = false;
          final id = res?['id'];
          if (_wantsNavMirror && id is num) {
            final rw = res?['width'];
            final rh = res?['height'];
            setState(() {
              _navTextureId = id.toInt();
              if (rw is num && rw > 0) _navTexW = rw.toDouble();
              if (rh is num && rh > 0) _navTexH = rh.toDouble();
            });
          } else if (_wantsNavMirror && _navTextureId == null) {
            // LiveNavigationHost may still be creating its VirtualDisplay after
            // cold boot; retry cleanly until primary is bound.
            _navRetryTimer?.cancel();
            _navRetryTimer = Timer(const Duration(seconds: 2), () {
              if (mounted && _wantsNavMirror && _navTextureId == null) {
                _syncNavMirror();
              }
            });
          }
        })
        .onError<PlatformException>((_, __) {
          _navAttachInFlight = false;
        })
        .onError<MissingPluginException>((_, __) {
          _navAttachInFlight = false;
        }));
  }

  Widget _buildInsetMapTexture(int texId) {
    // Cover-fit preserving true map aspect ratio and gently crop out AmapAuto's
    // light-gray top padding strip so live road geometry fills the card cleanly.
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: const Alignment(0, 0.35),
        child: Transform.scale(
          scale: 1.18,
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: _navTexW,
            height: _navTexH,
            child: Texture(textureId: texId),
          ),
        ),
      ),
    );
  }

  void _onTick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 1 / 60.0
        : (elapsed - _lastElapsed).inMicroseconds / 1e6;
    _lastElapsed = elapsed;
    final more = _motion.step(dt);
    if (!more && _ticker.isActive) {
      _ticker.stop();
      _lastElapsed = Duration.zero;
    }
  }

  void _syncMotion({required bool immediate}) {
    final hasCenterLyricsBars =
        widget.config.mode == FeatureScreenConfig.modeTwinDial &&
            widget.config.centerSlot == FeatureScreenConfig.centerLyrics;
    final hasLyricCardBars = widget.config.showIntegratedLyrics &&
        (widget.config.mode == FeatureScreenConfig.modeTwinDial ||
            widget.config.mode == FeatureScreenConfig.modeMegaDial ||
            widget.config.mode == FeatureScreenConfig.modeMinimalGt);
    final isMinimalGt = widget.config.mode == FeatureScreenConfig.modeMinimalGt;
    final specActive = !widget.previewMode &&
        _smooth &&
        widget.data.playing &&
        (widget.config.spectrumStyle != FeatureScreenConfig.spectrumOff ||
            hasCenterLyricsBars ||
            hasLyricCardBars ||
            isMinimalGt);
    _motion.setSpectrumActive(specActive);
    final needsTicks = _motion.updateTarget(widget.data, immediate: immediate);
    if ((needsTicks || specActive) && _smooth && !widget.previewMode) {
      if (!_ticker.isActive) {
        _lastElapsed = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
      _lastElapsed = Duration.zero;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ticking = TickerMode.valuesOf(context).enabled;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final nextSmooth = ticking && !disableAnim && !widget.previewMode;
    if (!_armed) {
      _armed = true;
      _smooth = nextSmooth;
      _syncMotion(immediate: true);
      _syncNavMirror();
      return;
    }
    if (nextSmooth != _smooth) {
      _smooth = nextSmooth;
      _syncMotion(immediate: !nextSmooth);
    }
  }

  @override
  void didUpdateWidget(covariant _ClusterCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.previewMode != widget.previewMode ||
        oldWidget.config.mode != widget.config.mode ||
        oldWidget.config.centerSlot != widget.config.centerSlot ||
        oldWidget.config.spectrumStyle != widget.config.spectrumStyle) {
      final snap = !_smooth ||
          widget.previewMode ||
          oldWidget.config.mode != widget.config.mode;
      _syncMotion(immediate: snap);
    }
    if (oldWidget.config.navFusionMode != widget.config.navFusionMode ||
        oldWidget.previewMode != widget.previewMode) {
      _syncNavMirror();
    }
  }

  @override
  void dispose() {
    _navRetryTimer?.cancel();
    _navRetryTimer = null;
    if (_navTextureId != null) {
      unawaited(AndroidGateway.methods
          .invokeMethod<void>('detachNavMirror')
          .onError<PlatformException>((_, __) {})
          .onError<MissingPluginException>((_, __) {}));
    }
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final useNativeBackdropMap = !widget.previewMode &&
        widget.config.navFusionMode == FeatureScreenConfig.navBackdrop;
    final useDesktop =
        widget.config.wallpaper == FeatureScreenConfig.wallpaperDesktop &&
            !useNativeBackdropMap;
    final texId = _navTextureId;
    final showBackdropMap = useNativeBackdropMap;
    final showInsetMap = texId != null &&
        widget.config.navFusionMode == FeatureScreenConfig.navInset;
    final isMega = widget.config.mode == FeatureScreenConfig.modeMegaDial;
    final isGt = widget.config.mode == FeatureScreenConfig.modeMinimalGt;
    final showGuidanceHud = widget.config.navFusionMode !=
            FeatureScreenConfig.navOff &&
        widget.data.guidance != null;
    final showTwinCarPhoto = !isMega &&
        !isGt &&
        widget.config.centerSlot == FeatureScreenConfig.centerCar &&
        !showInsetMap &&
        !showGuidanceHud;
    final showGtCarPhoto = isGt;
    final showMegaTopCarPhoto = isMega &&
        widget.config.rightSlot == FeatureScreenConfig.rightTpms &&
        !showInsetMap &&
        !showGuidanceHud;
    final showTwinTopCarPhoto = !isMega &&
        !isGt &&
        widget.config.rightSlot == FeatureScreenConfig.rightTpms;
    final showRealHorizonSpectrum = !isGt &&
        !widget.previewMode &&
        widget.config.spectrumStyle == FeatureScreenConfig.spectrumHorizon;
    final showRealGtSpectrum = isGt &&
        !widget.previewMode &&
        widget.config.spectrumStyle != FeatureScreenConfig.spectrumOff;

    final customPaint = CustomPaint(
      painter: isGt
          ? _MinimalGtPainter(
              config: widget.config,
              data: widget.data,
              motion: _motion,
              palette: widget.palette,
              nightDim: widget.nightDim,
              previewMode: widget.previewMode,
              hasNavBackdrop: showBackdropMap,
              hasRealSpectrum: showRealGtSpectrum,
            )
          : isMega
              ? _MegaDialPainter(
                  config: widget.config,
                  data: widget.data,
                  motion: _motion,
                  palette: widget.palette,
                  nightDim: widget.nightDim,
                  previewMode: widget.previewMode,
                  hasNavBackdrop: showBackdropMap,
                  hasNavInset: showInsetMap,
                  hasRealSpectrum: showRealHorizonSpectrum,
                )
              : _TwinDialPainter(
                  config: widget.config,
                  data: widget.data,
                  motion: _motion,
                  palette: widget.palette,
                  nightDim: widget.nightDim,
                  previewMode: widget.previewMode,
                  hasNavBackdrop: showBackdropMap,
                  hasNavInset: showInsetMap,
                  hasRealSpectrum: showRealHorizonSpectrum,
                ),
      child: const SizedBox.expand(),
    );

    final needsOverlayLayout = showInsetMap ||
        showTwinCarPhoto ||
        showGtCarPhoto ||
        showMegaTopCarPhoto ||
        showTwinTopCarPhoto ||
        showRealHorizonSpectrum ||
        showRealGtSpectrum;

    Widget content;
    if (needsOverlayLayout) {
      content = LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;
          final size = Size(w, h);
          final children = <Widget>[];
          if (showInsetMap) {
            if (!useDesktop) {
              children.add(
                Positioned.fill(
                  child: CustomPaint(
                    painter: _BackdropOnlyPainter(
                      config: widget.config,
                      palette: widget.palette,
                      data: widget.data,
                      motion: _motion,
                    ),
                  ),
                ),
              );
            }
            if (isMega) {
              final rwR = math
                  .min(w * 0.095, h * 0.215)
                  .clamp(24.0, math.min(w * 0.155, h * 0.318) * 0.74);
              final cx = w * (0.785 + widget.config.rightAlignX);
              final cy = h * 0.625;
              children.add(
                Positioned(
                  left: cx - rwR,
                  top: cy - rwR,
                  width: rwR * 2,
                  height: rwR * 2,
                  child: ClipOval(child: _buildInsetMapTexture(texId)),
                ),
              );
            } else {
              final rect = _twinInsetMapRect(size, widget.config);
              children.add(
                Positioned(
                  left: rect.left,
                  top: rect.top,
                  width: rect.width,
                  height: rect.height,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: _buildInsetMapTexture(texId),
                  ),
                ),
              );
            }
          }
          children.add(customPaint);

          if (showTwinCarPhoto || showGtCarPhoto) {
            final carRect = showGtCarPhoto
                ? _minimalGtCarRect(size)
                : _twinCenterCarRect(size, widget.config);
            if (carRect.width > 40 && carRect.height > 28) {
              final asset = FeatureScreenConfig.frontCarAsset(
                carModel: widget.config.carModel,
                carStyle: widget.config.carStyle,
                theme: widget.config.theme,
                energyFlowKind: widget.data.energyFlowKind,
                driveMode: widget.data.driveMode,
              );
              final img = Image.asset(
                asset,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              );
              children.add(
                Positioned.fromRect(
                  rect: carRect,
                  child: IgnorePointer(
                    child: showGtCarPhoto
                        ? Transform.flip(flipX: true, child: img)
                        : img,
                  ),
                ),
              );
            }
          }

          if (showMegaTopCarPhoto || showTwinTopCarPhoto) {
            final topRect = showMegaTopCarPhoto
                ? _megaTopCarRect(size, widget.config)
                : _twinTopCarRect(size, widget.config);
            final asset = FeatureScreenConfig.topCarAsset(
              carModel: widget.config.carModel,
              theme: widget.config.theme,
            );
            children.add(
              Positioned.fromRect(
                rect: topRect,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.92,
                    child: Image.asset(
                      asset,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            );
          }

          if (showRealHorizonSpectrum) {
            children.add(
              Positioned(
                left: w * 0.04,
                right: w * 0.04,
                bottom: h * 0.148,
                height: (h * 0.145).clamp(16.0, 96.0),
                child: IgnorePointer(
                  child: AudioSpectrum(
                    playing: widget.data.playing,
                    height: (h * 0.145).clamp(16.0, 96.0),
                    spread: true,
                    ambientHero: true,
                    fadeX: 0.08,
                    fadeTop: 0.14,
                    opacity: 0.85,
                  ),
                ),
              ),
            );
          }

          if (showRealGtSpectrum) {
            children.add(
              Positioned(
                left: w * 0.492,
                top: h * 0.520,
                width: w * 0.186,
                height: h * 0.096,
                child: IgnorePointer(
                  child: AudioSpectrum(
                    playing: widget.data.playing,
                    height: h * 0.096,
                    autoBars: true,
                    fadeX: 0.06,
                    opacity: 0.94,
                  ),
                ),
              ),
            );
          }

          return Stack(fit: StackFit.expand, children: children);
        },
      );
    } else {
      content = customPaint;
    }

    return DecoratedBox(
      decoration: useDesktop || showBackdropMap || showInsetMap
          ? const BoxDecoration(color: Colors.transparent)
          : BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.05),
                radius: 0.92,
                colors: [widget.palette.bgCenter, widget.palette.bgEdge],
              ),
            ),
      child: content,
    );
  }
}

// ---------------------------------------------------------------------------
// Shared polar & typography helpers
// ---------------------------------------------------------------------------

Offset _polar(Offset center, double r, double deg) {
  final rad = (deg - 90) * math.pi / 180.0;
  return Offset(center.dx + r * math.cos(rad), center.dy + r * math.sin(rad));
}

void _drawArc(
  Canvas canvas,
  Offset center,
  double r,
  double startDeg,
  double endDeg,
  Paint paint,
) {
  if ((endDeg - startDeg).abs() < 0.2 || r <= 0) return;
  final rect = Rect.fromCircle(center: center, radius: r);
  final startRad = (startDeg - 90) * math.pi / 180.0;
  final sweepRad = (endDeg - startDeg) * math.pi / 180.0;
  canvas.drawArc(rect, startRad, sweepRad, false, paint);
}

void _drawText(
  Canvas canvas,
  String text,
  Offset center, {
  required double fontSize,
  Color color = Colors.white,
  FontWeight fontWeight = FontWeight.w600,
  FontStyle fontStyle = FontStyle.normal,
  double? maxWidth,
  double letterSpacing = 0,
}) {
  if (text.isEmpty) return;
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        letterSpacing: letterSpacing,
        height: 1.08,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    maxLines: 1,
    ellipsis: maxWidth != null ? '…' : null,
  )..layout(maxWidth: maxWidth ?? double.infinity);
  tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
}

void _drawTicks(
  Canvas canvas,
  Offset center,
  double rOut,
  double rIn,
  double startDeg,
  double endDeg,
  int count,
  int majorEvery, {
  List<String>? labels,
  double? labelR,
  int? redFromIdx,
  double fontSize = 14,
  FontStyle labelStyle = FontStyle.normal,
}) {
  final majorPaint = Paint()
    ..color = const Color(0xFFF1F5F9)
    ..strokeWidth = (rOut * 0.015).clamp(1.2, 2.8)
    ..strokeCap = StrokeCap.round;
  final minorPaint = Paint()
    ..color = const Color(0x66CBD5E1)
    ..strokeWidth = (rOut * 0.007).clamp(0.7, 1.4)
    ..strokeCap = StrokeCap.round;
  final redPaint = Paint()
    ..color = const Color(0xFFEF4444)
    ..strokeWidth = (rOut * 0.015).clamp(1.2, 2.8)
    ..strokeCap = StrokeCap.round;

  for (var i = 0; i <= count; i++) {
    final frac = i / count;
    final deg = startDeg + (endDeg - startDeg) * frac;
    final isMajor = i % majorEvery == 0;
    final isRed = redFromIdx != null && i >= redFromIdx;
    final inner = isMajor ? rIn : (rOut - (rOut - rIn) * 0.5);
    canvas.drawLine(
      _polar(center, rOut, deg),
      _polar(center, inner, deg),
      isRed ? redPaint : (isMajor ? majorPaint : minorPaint),
    );
    if (isMajor && labels != null && labelR != null) {
      final idx = i ~/ majorEvery;
      if (idx >= 0 && idx < labels.length) {
        _drawText(
          canvas,
          labels[idx],
          _polar(center, labelR, deg),
          fontSize: fontSize,
          color: isRed ? const Color(0xFFF87171) : const Color(0xFFE2E8F0),
          fontWeight: FontWeight.w700,
          fontStyle: labelStyle,
        );
      }
    }
  }
}

void _drawSegmentedArc(
  Canvas canvas,
  Offset center,
  double r,
  double a0,
  double a1,
  int segments,
  double activeRatio, {
  required Color activeColor,
  Color? highColor,
  required double strokeWidth,
  bool reverse = false,
}) {
  final total = a1 - a0;
  final step = total / segments;
  final gap = (step.abs() * 0.22).clamp(1.2, 3.0);
  final litCount = (segments * activeRatio.clamp(0.0, 1.0)).round();
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.butt;

  for (var i = 0; i < segments; i++) {
    final idx = reverse ? (segments - 1 - i) : i;
    final s0 = a0 + idx * step + (step >= 0 ? gap / 2 : -gap / 2);
    final s1 = a0 + (idx + 1) * step - (step >= 0 ? gap / 2 : -gap / 2);
    final lit = i < litCount;
    if (!lit) {
      paint.color = const Color(0x22FFFFFF);
    } else if (highColor != null && i / segments >= 0.75) {
      paint.color = highColor;
    } else {
      paint.color = activeColor;
    }
    _drawArc(canvas, center, r, s0, s1, paint);
  }
}

Paint _metalRingPaint(Offset center, double r, FeatureDialPalette pal,
    double width) {
  final rect = Rect.fromCircle(center: center, radius: r);
  return Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [pal.ringLight, pal.ringDark, pal.ringLight],
    ).createShader(rect);
}

// Cached static backdrop picture (carbon/grid/metal/black) so animated
// needles and spectrum replay one GPU display list instead of redrawing lines.
String _backdropCacheKey = '';
ui.Picture? _backdropCachePic;

void _drawClusterBackdrop(
  Canvas canvas,
  Size size,
  FeatureScreenConfig config,
  FeatureDialPalette pal,
  FeatureClusterData data,
  double phase, {
  bool hasNavBackdrop = false,
  bool hasNavInset = false,
}) {
  if (hasNavBackdrop) {
    // Translucent dark scrim so AMap Auto's native 1920x720 3D pure map
    // shines cleanly behind crisp gauges (zero SharedNavMirror overhead!).
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0x7404080C));
    return;
  }
  if (hasNavInset) {
    // Keep canvas transparent so the clipped live mini-map window shows cleanly.
    return;
  }
  final wp = config.wallpaper;
  if (wp == FeatureScreenConfig.wallpaperDesktop) {
    // Let SceneBackground (static / dynamic / shared video / carousel) show
    // behind with a readability scrim so dial ticks stay sharp.
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0x94040706));
    return;
  }
  if (wp == FeatureScreenConfig.wallpaperAurora) {
    _paintBackdropRaw(canvas, size, wp, pal, data, phase);
    return;
  }
  final key =
      '$wp|${size.width.round()}x${size.height.round()}|${pal.ringLight.toARGB32()}|${pal.ringDark.toARGB32()}|${pal.bgCenter.toARGB32()}';
  if (_backdropCachePic == null || _backdropCacheKey != key) {
    final recorder = ui.PictureRecorder();
    _paintBackdropRaw(Canvas(recorder, Offset.zero & size), size, wp, pal, data, 0.0);
    final next = recorder.endRecording();
    _backdropCachePic?.dispose();
    _backdropCachePic = next;
    _backdropCacheKey = key;
  }
  canvas.drawPicture(_backdropCachePic!);
}

void _paintBackdropRaw(
  Canvas canvas,
  Size size,
  String wp,
  FeatureDialPalette pal,
  FeatureClusterData data,
  double phase,
) {
  final w = size.width;
  final h = size.height;
  if (wp == FeatureScreenConfig.wallpaperBlack) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF030404));
    return;
  }
  if (wp == FeatureScreenConfig.wallpaperGrid) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF050708),
            pal.bgCenter.withValues(alpha: 0.92),
            pal.ringDark.withValues(alpha: 0.65),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(Offset.zero & size),
    );
    final hy = h * 0.50;
    final gridPaint = Paint()
      ..color = pal.ringLight.withValues(alpha: 0.16)
      ..strokeWidth = 1.2;
    for (var i = -10; i <= 10; i++) {
      canvas.drawLine(
        Offset(w * 0.5 + i * (w * 0.02), hy),
        Offset(w * 0.5 + i * (w * 0.105), h),
        gridPaint,
      );
    }
    for (var k = 1; k <= 7; k++) {
      final t = k / 7.0;
      final y = hy + (t * t) * (h - hy);
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }
    canvas.drawRect(
      Rect.fromLTWH(0, hy - 22, w, 44),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            pal.ringLight.withValues(alpha: 0.14),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, hy - 22, w, 44)),
    );
    return;
  }
  if (wp == FeatureScreenConfig.wallpaperAurora) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF040707));
    final drift = math.sin(phase * 0.35) * w * 0.04;
    final isRegen = data.energyFlowKind == 'regen';
    final leftColor = isRegen ? const Color(0x3810E8A0) : pal.energy.withValues(alpha: 0.20);
    final rightColor = pal.ringLight.withValues(alpha: 0.18);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(-0.42 + drift / w, -0.05),
          radius: 0.72,
          colors: [leftColor, Colors.transparent],
        ).createShader(Offset.zero & size),
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(0.45 - drift / w, -0.10),
          radius: 0.68,
          colors: [rightColor, Colors.transparent],
        ).createShader(Offset.zero & size),
    );
    return;
  }
  if (wp == FeatureScreenConfig.wallpaperMetal) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [const Color(0xFF1D2421), pal.bgEdge, const Color(0xFF060807)],
        ).createShader(Offset.zero & size),
    );
    final sheen = Paint()
      ..color = Colors.white.withValues(alpha: 0.025)
      ..strokeWidth = 1.0;
    for (var y = 0.0; y < h; y += 6.0) {
      canvas.drawLine(Offset(0, y), Offset(w, y), sheen);
    }
    return;
  }
  // Default: carbonWeave (zero blur, crisp diagonal carbon hatch)
  final step = (math.min(w, h) * 0.032).clamp(10.0, 26.0);
  final p1 = Paint()
    ..color = Colors.white.withValues(alpha: 0.026)
    ..strokeWidth = 1.2;
  final p2 = Paint()
    ..color = pal.ringLight.withValues(alpha: 0.018)
    ..strokeWidth = 1.0;
  for (var x = -h; x < w + h; x += step) {
    canvas.drawLine(Offset(x, 0), Offset(x + h * 0.55, h), p1);
    if (((x ~/ step) & 1) == 0) {
      canvas.drawLine(Offset(x + step * 0.45, 0), Offset(x - h * 0.45, h), p2);
    }
  }
}

double _spectrumAmp(int i, int count, double phase, bool playing) {
  if (!playing) return 0.08;
  final t = phase;
  final base = 0.24 + 0.54 * math.pow(math.sin(i * 0.42 + t * 1.4).abs(), 1.6);
  final wave = 0.20 * math.cos(i * 0.85 - t * 2.1).abs();
  final env = math.sin((i / math.max(1, count - 1)) * math.pi);
  return ((base + wave) * (0.45 + 0.55 * env)).clamp(0.08, 1.0);
}

void _drawRadialSpectrum(
  Canvas canvas,
  Offset center,
  double rBase,
  double startDeg,
  double endDeg,
  int count,
  double maxLen,
  FeatureDialPalette pal,
  double phase,
  bool playing,
) {
  final pMain = Paint()
    ..strokeWidth = (maxLen * 0.13).clamp(2.0, 4.4)
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < count; i++) {
    final deg = startDeg + (endDeg - startDeg) * (i / math.max(1, count - 1));
    final a = _spectrumAmp(i, count, phase, playing);
    pMain.color = i % 3 == 0
        ? pal.ringLight.withValues(alpha: playing ? 0.78 : 0.22)
        : pal.energy.withValues(alpha: playing ? 0.48 : 0.15);
    canvas.drawLine(
      _polar(center, rBase, deg),
      _polar(center, rBase + 3.0 + maxLen * a, deg),
      pMain,
    );
  }
}

void _drawHorizonSpectrum(
  Canvas canvas,
  double x0,
  double x1,
  double baseY,
  int count,
  double maxH,
  FeatureDialPalette pal,
  double phase,
  bool playing,
) {
  final step = (x1 - x0) / count;
  for (var i = 0; i < count; i++) {
    final a = _spectrumAmp(i, count, phase, playing);
    final bh = 3.0 + maxH * a;
    final bw = (step * 0.56).clamp(2.2, 10.0);
    final x = x0 + i * step + (step - bw) / 2;
    final rect = Rect.fromLTWH(x, baseY - bh, bw, bh);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(bw / 2)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            pal.ringLight.withValues(alpha: playing ? 0.85 : 0.24),
            pal.energy.withValues(alpha: playing ? 0.20 : 0.08),
          ],
        ).createShader(rect),
    );
  }
}

void _drawLyricRibbon(
  Canvas canvas,
  Offset center,
  double w,
  double h,
  FeatureClusterData data,
  FeatureDialPalette pal, {
  bool multiline = false,
  double spectrumPhase = 0.0,
}) {
  final line = data.lyricLine.isNotEmpty ? data.lyricLine : data.trackTitle;
  if (line.isEmpty) return;
  final sub = data.lyricLine.isNotEmpty && data.trackTitle.isNotEmpty
      ? (data.trackArtist.isNotEmpty
          ? '${data.trackTitle} · ${data.trackArtist}'
          : data.trackTitle)
      : data.trackArtist;
  final rect = Rect.fromCenter(center: center, width: w, height: h);
  final radius = multiline ? (h * 0.19).clamp(10.0, 22.0) : (h * 0.28).clamp(12.0, 24.0);
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
  canvas.drawRRect(rr, Paint()..color = const Color(0xD8080E0C));
  canvas.drawRRect(
    rr,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = pal.ringLight.withValues(alpha: 0.48),
  );

  if (multiline) {
    final mainFontSize = (h * 0.235).clamp(9.5, 25.0);
    final tp = TextPainter(
      text: TextSpan(
        text: line,
        style: TextStyle(
          fontSize: mainFontSize,
          color: const Color(0xFFF8FAFC),
          fontWeight: FontWeight.w700,
          height: 1.24,
        ),
      ),
      textAlign: TextAlign.left,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: w - (h * 0.28).clamp(14.0, 32.0));
    final hasSub = sub.isNotEmpty;
    final subFontSize = (h * 0.14).clamp(6.8, 15.0);
    final blockH = tp.height + (hasSub ? subFontSize * 1.45 : 0);
    final topY = center.dy - blockH / 2;
    final padX = (h * 0.14).clamp(7.0, 16.0);
    tp.paint(canvas, Offset(rect.left + padX, topY));
    if (hasSub) {
      final subY = topY + tp.height + subFontSize * 0.72;
      final barX = rect.left + padX;
      final barPaint = Paint()..color = pal.ringLight.withValues(alpha: 0.85);
      for (var i = 0; i < 3; i++) {
        final amp = _spectrumAmp(i, 3, spectrumPhase, data.playing);
        final bh = (subFontSize * 1.05 * amp).clamp(3.0, subFontSize * 1.1);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(barX + i * 5.0, subY - bh / 2, 3.2, bh),
            const Radius.circular(1.5),
          ),
          barPaint,
        );
      }
      final subTp = TextPainter(
        text: TextSpan(
          text: sub,
          style: TextStyle(
            fontSize: subFontSize,
            color: const Color(0xFFCBD5E1),
            fontWeight: FontWeight.w600,
          ),
        ),
        textAlign: TextAlign.left,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: (w - padX * 2 - 20.0).clamp(24.0, w));
      subTp.paint(canvas, Offset(rect.left + padX + 20.0, subY - subTp.height / 2));
    }
    return;
  }

  // Enlarged single-row horizontal ribbon with left 5-bar EQ indicator
  final eqPad = (h * 0.18).clamp(8.0, 16.0);
  final eqSlotW = (h * 0.56).clamp(22.0, 44.0);
  final barW = (eqSlotW / 7.5).clamp(2.2, 4.4);
  final eqMaxH = (h * 0.42).clamp(10.0, 32.0);
  final barPaint = Paint()..color = pal.ringLight.withValues(alpha: 0.88);
  for (var i = 0; i < 5; i++) {
    final amp = _spectrumAmp(i, 5, spectrumPhase, data.playing);
    final bh = (eqMaxH * amp).clamp(4.0, eqMaxH);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          rect.left + eqPad + i * (barW * 1.55),
          center.dy - bh / 2,
          barW,
          bh,
        ),
        Radius.circular(barW / 2),
      ),
      barPaint,
    );
  }
  final textCenterX = rect.left + eqPad + eqSlotW + (w - eqPad * 2 - eqSlotW) / 2;
  final textMaxW = (w - eqPad * 2 - eqSlotW).clamp(40.0, w);
  _drawText(
    canvas,
    line,
    Offset(textCenterX, center.dy - (sub.isNotEmpty ? h * 0.14 : 0)),
    fontSize: (h * 0.34).clamp(9.5, 28.0),
    color: const Color(0xFFF8FAFC),
    fontWeight: FontWeight.w700,
    maxWidth: textMaxW,
  );
  if (sub.isNotEmpty) {
    _drawText(
      canvas,
      sub,
      Offset(textCenterX, center.dy + h * 0.24),
      fontSize: (h * 0.19).clamp(6.8, 15.5),
      color: pal.ringLight.withValues(alpha: 0.80),
      fontWeight: FontWeight.w600,
      maxWidth: textMaxW,
    );
  }
}

void _draw05PlusBadge(
  Canvas canvas,
  Offset center,
  double width,
  double height,
  String label,
  FeatureDialPalette pal,
) {
  final rect = Rect.fromCenter(center: center, width: width, height: height);
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(height / 2));
  canvas.drawRRect(rr, Paint()..color = pal.ringLight.withValues(alpha: 0.14));
  canvas.drawRRect(
    rr,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = pal.ringLight.withValues(alpha: 0.65),
  );
  _drawText(
    canvas,
    label,
    center,
    fontSize: (height * 0.48).clamp(5.5, 13.5),
    color: pal.ringLight,
    fontWeight: FontWeight.w800,
    letterSpacing: 0.8,
  );
}

void _drawTurnArrow(
  Canvas canvas,
  Offset center,
  double size,
  int icon,
  Color color,
) {
  final stroke = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = (size * 0.17).clamp(2.0, 12.0)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final fill = Paint()..color = color;

  void head(Offset tip, double angleRad) {
    final l = size * 0.28;
    final p = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - l * math.cos(angleRad - 0.55),
          tip.dy - l * math.sin(angleRad - 0.55))
      ..lineTo(tip.dx - l * math.cos(angleRad + 0.55),
          tip.dy - l * math.sin(angleRad + 0.55))
      ..close();
    canvas.drawPath(p, fill);
  }

  final s = size;
  switch (icon) {
    case 2: // Left
    case 6: // Left back
      final path = Path()
        ..moveTo(center.dx + s * 0.16, center.dy + s * 0.36)
        ..lineTo(center.dx + s * 0.16, center.dy - s * 0.06)
        ..lineTo(center.dx - s * 0.18, center.dy - s * 0.06);
      canvas.drawPath(path, stroke);
      head(Offset(center.dx - s * 0.36, center.dy - s * 0.06), math.pi);
      return;
    case 3: // Right
    case 7: // Right back
      final path = Path()
        ..moveTo(center.dx - s * 0.16, center.dy + s * 0.36)
        ..lineTo(center.dx - s * 0.16, center.dy - s * 0.06)
        ..lineTo(center.dx + s * 0.18, center.dy - s * 0.06);
      canvas.drawPath(path, stroke);
      head(Offset(center.dx + s * 0.36, center.dy - s * 0.06), 0);
      return;
    case 4: // Left front
      canvas.drawLine(
        Offset(center.dx + s * 0.14, center.dy + s * 0.34),
        Offset(center.dx - s * 0.18, center.dy - s * 0.16),
        stroke,
      );
      head(Offset(center.dx - s * 0.28, center.dy - s * 0.32), -2.15);
      return;
    case 5: // Right front
      canvas.drawLine(
        Offset(center.dx - s * 0.14, center.dy + s * 0.34),
        Offset(center.dx + s * 0.18, center.dy - s * 0.16),
        stroke,
      );
      head(Offset(center.dx + s * 0.28, center.dy - s * 0.32), -0.99);
      return;
    case 8: // U-turn
      final path = Path()
        ..moveTo(center.dx + s * 0.18, center.dy + s * 0.32)
        ..lineTo(center.dx + s * 0.18, center.dy - s * 0.10)
        ..arcToPoint(
          Offset(center.dx - s * 0.18, center.dy - s * 0.10),
          radius: Radius.circular(s * 0.18),
          clockwise: false,
        )
        ..lineTo(center.dx - s * 0.18, center.dy + s * 0.16);
      canvas.drawPath(path, stroke);
      head(Offset(center.dx - s * 0.18, center.dy + s * 0.34), math.pi / 2);
      return;
    case 15: // Arrive destination
      canvas.drawCircle(center, s * 0.22, stroke);
      canvas.drawCircle(center, s * 0.09, fill);
      return;
    default: // Straight / other
      canvas.drawLine(
        Offset(center.dx, center.dy + s * 0.36),
        Offset(center.dx, center.dy - s * 0.16),
        stroke,
      );
      head(Offset(center.dx, center.dy - s * 0.36), -math.pi / 2);
  }
}

void _drawGuidanceCard(
  Canvas canvas,
  Rect rect,
  NavGuidance g,
  FeatureDialPalette pal,
) {
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(rect.height * 0.22));
  canvas.drawRRect(rr, Paint()..color = const Color(0xDC080E0A));
  canvas.drawRRect(
    rr,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = pal.ringLight.withValues(alpha: 0.48),
  );
  final arrowSize = (rect.height * 0.62).clamp(22.0, 74.0);
  _drawTurnArrow(
    canvas,
    Offset(rect.left + arrowSize * 0.72, rect.center.dy),
    arrowSize,
    g.icon,
    pal.ringLight,
  );
  final textX = rect.left + arrowSize * 1.32 + (rect.right - (rect.left + arrowSize * 1.32)) / 2;
  final textMax = (rect.right - (rect.left + arrowSize * 1.32) - 12).clamp(32.0, rect.width);
  final dist = g.formattedSegDistance;
  _drawText(
    canvas,
    dist.isNotEmpty ? dist : g.turnActionLabel,
    Offset(textX, rect.top + rect.height * 0.30),
    fontSize: (rect.height * 0.30).clamp(11.0, 42.0),
    color: Colors.white,
    fontWeight: FontWeight.w800,
    fontStyle: FontStyle.italic,
    maxWidth: textMax,
  );
  final roadLine = g.nextRoadName.isNotEmpty
      ? '${g.turnActionLabel} · ${g.nextRoadName}'
      : g.turnActionLabel;
  _drawText(
    canvas,
    roadLine,
    Offset(textX, rect.top + rect.height * 0.62),
    fontSize: (rect.height * 0.16).clamp(8.0, 22.0),
    color: pal.ringLight,
    fontWeight: FontWeight.w700,
    maxWidth: textMax,
  );
  final sum = g.formattedRouteSummary;
  if (sum.isNotEmpty) {
    _drawText(
      canvas,
      sum,
      Offset(textX, rect.top + rect.height * 0.84),
      fontSize: (rect.height * 0.12).clamp(6.5, 15.0),
      color: const Color(0xFF94A3B8),
      fontWeight: FontWeight.w600,
      maxWidth: textMax,
    );
  }
}

void _drawTrafficPill(
  Canvas canvas,
  Offset center,
  double scale,
  List<TrafficSignal> lights, {
  bool alwaysShow = false,
  Color? borderTint,
}) {
  final standby = lights.isEmpty;
  if (standby && !alwaysShow) return;
  const rank = {'left': 0, 'straight': 1, 'right': 2, 'uturn': 3};
  final unique = <String, TrafficSignal>{};
  if (!standby) {
    for (final s in lights) {
      unique.putIfAbsent(s.direction, () => s);
    }
  }
  final shown = standby
      ? const [
          TrafficSignal(direction: 'left', lamp: 'off'),
          TrafficSignal(direction: 'straight', lamp: 'off'),
          TrafficSignal(direction: 'right', lamp: 'off'),
        ]
      : (unique.values.toList(growable: false)
        ..sort((a, b) =>
            (rank[a.direction] ?? 9).compareTo(rank[b.direction] ?? 9)))
        .take(3)
        .toList(growable: false);

  // Desktop TrafficLightCard style scaled 2x for instant cluster glanceability:
  // hollow glowing ring (10% fill, 88% border) + white vector arrow + large
  // light-weight tabular countdown + hairline 1px vertical dividers.
  final ringD = 50.0 * scale;
  final h = 76.0 * scale;
  final itemW = 122.0 * scale;
  final w = shown.length * itemW + 24.0 * scale;
  final rect = Rect.fromCenter(center: center, width: w, height: h);
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(20.0 * scale));
  canvas.drawRRect(
    rr,
    Paint()..color = standby ? const Color(0xA6080D0C) : const Color(0xD2080E0D),
  );
  canvas.drawRRect(
    rr,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (1.3 * scale).clamp(0.9, 1.8)
      ..color = standby
          ? const Color(0x28FFFFFF)
          : (borderTint ?? Colors.white).withValues(alpha: 0.30),
  );

  final startX = rect.left + 12.0 * scale;
  for (var i = 0; i < shown.length; i++) {
    final s = shown[i];
    final lamp = s.lampAt(0);
    // Exact dark-theme colors from desktop TrafficLightCard._lampColor
    final col = standby
        ? const Color(0xFF64748B)
        : switch (lamp) {
            'red' => const Color(0xFFFF8C7F),
            'amber' => const Color(0xFFFFD17D),
            _ => const Color(0xFF71E4B4),
          };
    final cellLeft = startX + i * itemW;
    if (i > 0) {
      canvas.drawLine(
        Offset(cellLeft, center.dy - h * 0.28),
        Offset(cellLeft, center.dy + h * 0.28),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.14)
          ..strokeWidth = 1.0,
      );
    }
    final ringC = Offset(cellLeft + 34.0 * scale, center.dy);
    final ringR = ringD / 2;
    // Soft outer glow + uniform 10% tinted fill + 88% crisp stroke
    if (!standby) {
      canvas.drawCircle(
        ringC,
        ringR + 3.0 * scale,
        Paint()
          ..color = col.withValues(alpha: 0.16)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7.0 * scale),
      );
    }
    canvas.drawCircle(
      ringC,
      ringR,
      Paint()..color = col.withValues(alpha: standby ? 0.06 : 0.11),
    );
    canvas.drawCircle(
      ringC,
      ringR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (4.2 * scale).clamp(2.2, 5.2)
        ..color = col.withValues(alpha: standby ? 0.45 : 0.88),
    );
    final arrowIcon = switch (s.direction) {
      'left' => 2,
      'right' => 3,
      'uturn' => 8,
      _ => 9,
    };
    _drawTurnArrow(
      canvas,
      ringC,
      ringD * 0.56,
      arrowIcon,
      standby ? const Color(0x99E2E8F0) : Colors.white,
    );

    final sec = standby ? null : s.countdownSeconds;
    _drawText(
      canvas,
      sec != null ? '$sec' : '—',
      Offset(cellLeft + 88.0 * scale, center.dy + 1.0 * scale),
      fontSize: (sec != null ? 40.0 : 28.0) * scale,
      color: sec == null
          ? (lamp == 'amber' ? col : const Color(0xFF94A3B8))
          : col,
      fontWeight: FontWeight.w400,
    );
  }
}

void _drawTpmsCore(
  Canvas canvas,
  Offset center,
  double r,
  FeatureClusterData data,
  FeatureDialPalette pal, {
  bool hasPhotoBackdrop = false,
}) {
  if (!hasPhotoBackdrop) {
    final bodyW = r * 0.42;
    final bodyH = r * 0.80;
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: bodyW, height: bodyH),
      Radius.circular(r * 0.14),
    );
    canvas.drawRRect(bodyRect, Paint()..color = const Color(0x14FFFFFF));
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (r * 0.018).clamp(1.0, 2.2)
        ..color = pal.ringLight.withValues(alpha: 0.45),
    );
  }

  void wheel(Offset pos, String label, double? v) {
    final text = v == null ? '—' : v.toStringAsFixed(2);
    final low = v != null && v < 2.0;
    final warn = v != null && v >= 2.0 && v < 2.15;
    final color = v == null
        ? const Color(0xFF94A3B8)
        : (low
            ? const Color(0xFFFF4D4F)
            : (warn ? const Color(0xFFFBBF24) : const Color(0xFF6EE7B7)));
    _drawText(
      canvas,
      text,
      Offset(pos.dx, pos.dy - r * 0.03),
      fontSize: (r * 0.175).clamp(9.0, 23.0),
      color: color,
      fontWeight: FontWeight.w800,
    );
    _drawText(
      canvas,
      low ? '$label 偏低' : label,
      Offset(pos.dx, pos.dy + r * 0.11),
      fontSize: (r * 0.088).clamp(5.5, 11.5),
      color: low ? const Color(0xFFFCA5A5) : const Color(0xFF94A3B8),
      fontWeight: FontWeight.w600,
    );
  }

  _drawText(
    canvas,
    l10n('安全态 · 四轮胎压'),
    Offset(center.dx, center.dy - r * 0.62),
    fontSize: (r * 0.11).clamp(7.0, 14.0),
    color: pal.ringLight,
    fontWeight: FontWeight.w700,
  );
  wheel(Offset(center.dx - r * 0.50, center.dy - r * 0.22), 'FL', data.flPressure);
  wheel(Offset(center.dx + r * 0.50, center.dy - r * 0.22), 'FR', data.frPressure);
  wheel(Offset(center.dx - r * 0.50, center.dy + r * 0.22), 'RL', data.rlPressure);
  wheel(Offset(center.dx + r * 0.50, center.dy + r * 0.22), 'RR', data.rrPressure);

  // Show verified 2147/2148 coolant & oil-level indicators in concise Chinese
  final chips = <String>[];
  final cool = FeatureClusterData.coolantIndicatorLabel(data.coolantIndicator);
  if (cool.isNotEmpty) {
    chips.add('冷却$cool');
  }
  final oil = FeatureClusterData.oilLevelLabel(data.oilLevelStatus);
  if (oil.isNotEmpty) {
    chips.add('机油$oil');
  }
  if (data.engineHoursToService != null) {
    chips.add('保养${data.engineHoursToService}h');
  }
  if (chips.isNotEmpty) {
    final coolWarn = cool.isNotEmpty && cool != '正常';
    final oilWarn = oil.isNotEmpty && oil != '正常';
    _drawText(
      canvas,
      chips.join(' · '),
      Offset(center.dx, center.dy + r * 0.61),
      fontSize: (r * 0.080).clamp(5.6, 11.2),
      color: (coolWarn || oilWarn)
          ? const Color(0xFFFBBF24)
          : const Color(0xFF93E2B8),
      fontWeight: FontWeight.w600,
      maxWidth: r * 1.38,
    );
  }
}

Rect _twinCenterCarRect(Size size, FeatureScreenConfig config) {
  final w = size.width;
  final h = size.height;
  final r = (math.min(w * 0.138, h * 0.320) * config.dialScale)
      .clamp(32.0, math.min(w, h) * 0.45);
  final lCx = w * (0.172 + config.leftAlignX);
  final rCx = w * (0.768 + config.rightAlignX);
  final stageRect = Rect.fromLTRB(
    lCx + r * 0.96,
    h * 0.24,
    rCx - r * 0.96,
    h * 0.84,
  );
  final scale = (stageRect.height / 360.0).clamp(0.32, 1.3);
  // Car sits cleanly between the enlarged 2x traffic-light bar at top and the
  // lyric card moved to the bottom (no HYBRID · 待机 pill).
  final top = stageRect.top + 86 * scale;
  final bottom = stageRect.bottom - (config.showIntegratedLyrics ? 86 * scale : 18 * scale);
  final carW = (stageRect.width * 0.88).clamp(72.0, 520.0);
  final carH = (bottom - top).clamp(42.0, 250.0);
  return Rect.fromCenter(
    center: Offset(stageRect.center.dx, top + carH / 2),
    width: carW,
    height: carH,
  );
}

Rect _megaTopCarRect(Size size, FeatureScreenConfig config) {
  final w = size.width;
  final h = size.height;
  final rOut = (math.min(w * 0.155, h * 0.318) * config.dialScale)
      .clamp(36.0, math.min(w, h) * 0.46);
  final rwR = math.min(w * 0.095, h * 0.215).clamp(24.0, rOut * 0.74);
  final cx = w * (0.785 + config.rightAlignX);
  final cy = h * 0.625;
  return Rect.fromCenter(
    center: Offset(cx, cy - rwR * 0.02),
    width: rwR * 0.56,
    height: rwR * 1.04,
  );
}

Rect _twinTopCarRect(Size size, FeatureScreenConfig config) {
  final w = size.width;
  final h = size.height;
  final r = (math.min(w * 0.138, h * 0.320) * config.dialScale)
      .clamp(32.0, math.min(w, h) * 0.45);
  final cx = w * (0.768 + config.rightAlignX);
  final cy = h * 0.535;
  final innerR = r * 0.64;
  return Rect.fromCenter(
    center: Offset(cx, cy - innerR * 0.02),
    width: innerR * 0.56,
    height: innerR * 1.04,
  );
}

// Shared inset mini-map window rect for TwinDial so Texture clipping and
// painted border stay aligned across resolutions and dial offsets.
Rect _twinInsetMapRect(Size size, FeatureScreenConfig config) {
  final w = size.width;
  final h = size.height;
  final r = (math.min(w * 0.138, h * 0.320) * config.dialScale)
      .clamp(32.0, math.min(w, h) * 0.45);
  final lCx = w * (0.172 + config.leftAlignX);
  final rCx = w * (0.768 + config.rightAlignX);
  final stageRect = Rect.fromLTRB(
    lCx + r * 0.96,
    h * 0.24,
    rCx - r * 0.96,
    h * 0.84,
  );
  final scale = (stageRect.height / 360.0).clamp(0.32, 1.3);
  final mw = (stageRect.width * 0.96).clamp(120.0, 440.0);
  // Start cleanly below the top traffic-light pill (bottom ~42*scale).
  final top = stageRect.top + 56 * scale;
  final mh = (stageRect.bottom - top - 6 * scale).clamp(88.0, 336.0);
  return Rect.fromLTWH(
    stageRect.center.dx - mw / 2,
    top,
    mw,
    mh,
  );
}

class _BackdropOnlyPainter extends CustomPainter {
  final FeatureScreenConfig config;
  final FeatureDialPalette palette;
  final FeatureClusterData data;
  final ClusterGaugeMotion motion;

  _BackdropOnlyPainter({
    required this.config,
    required this.palette,
    required this.data,
    required this.motion,
  }) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.05),
          radius: 0.92,
          colors: [palette.bgCenter, palette.bgEdge],
        ).createShader(Offset.zero & size),
    );
    _drawClusterBackdrop(
      canvas,
      size,
      config,
      palette,
      data,
      motion.spectrumPhase,
    );
  }

  @override
  bool shouldRepaint(covariant _BackdropOnlyPainter old) =>
      old.config != config ||
      old.palette != palette ||
      old.data != data ||
      old.motion != motion;
}

// ---------------------------------------------------------------------------
// PLAN A: Classic Twin-Dial (双炮筒 · 左圆借壳镶嵌原厂车速 + 中央舞台 + 右圆转速/里程)
// ---------------------------------------------------------------------------

class _TwinDialPainter extends CustomPainter {
  final FeatureScreenConfig config;
  final FeatureClusterData data;
  final ClusterGaugeMotion motion;
  final FeatureDialPalette palette;
  final bool nightDim;
  final bool previewMode;
  final bool hasNavBackdrop;
  final bool hasNavInset;
  final bool hasRealSpectrum;

  _TwinDialPainter({
    required this.config,
    required this.data,
    required this.motion,
    required this.palette,
    required this.nightDim,
    required this.previewMode,
    this.hasNavBackdrop = false,
    this.hasNavInset = false,
    this.hasRealSpectrum = false,
  }) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    _drawClusterBackdrop(
      canvas,
      size,
      config,
      palette,
      data,
      motion.spectrumPhase,
      hasNavBackdrop: hasNavBackdrop,
      hasNavInset: hasNavInset,
    );
    if (!hasRealSpectrum &&
        config.spectrumStyle == FeatureScreenConfig.spectrumHorizon) {
      // Full-width horizon equalizer laid across the bottom floor behind dials.
      _drawHorizonSpectrum(
        canvas,
        w * 0.04,
        w * 0.96,
        h * 0.852,
        64,
        (h * 0.145).clamp(16.0, 96.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
    }
    final r = (math.min(w * 0.138, h * 0.320) * config.dialScale)
        .clamp(32.0, math.min(w, h) * 0.45);
    final cy = h * 0.535;
    // Calibrated against straight-on IP753 cluster photo (car-sim-2142.jpg):
    // QNX left block spans x=9.0%..25.8% (cx=17.4%), y=25.0%..82.0% (cy=53.5%);
    // QNX bottom fuel/EV bar seam starts at y=87.0%; right 5-icon bar starts at x=90.0%.
    final lCx = w * (0.172 + config.leftAlignX);
    final lCy = cy + h * config.leftAlignY;
    final rCx = w * (0.768 + config.rightAlignX);
    final lCenter = Offset(lCx, lCy);
    final rCenter = Offset(rCx, cy);

    final speed = (motion.speedKmh ?? data.speedKmh ?? 0).clamp(0.0, 260.0);
    final speedDeg = -135.0 + (speed / 260.0) * 270.0;

    // 1. Left Dial (transparent interior so OEM hardware speed sits inside!)
    if (previewMode) {
      canvas.drawCircle(
        lCenter,
        r,
        Paint()..color = const Color(0x40070A10),
      );
      _drawText(
        canvas,
        data.speedKmh != null ? '${data.speedKmh!.round()}' : '—',
        Offset(lCenter.dx, lCenter.dy - r * 0.08),
        fontSize: r * 0.36,
        color: Colors.white,
        fontWeight: FontWeight.w300,
      );
      _drawText(
        canvas,
        l10n('原厂左区借壳'),
        Offset(lCenter.dx, lCenter.dy + r * 0.24),
        fontSize: (r * 0.11).clamp(7.0, 14.0),
        color: const Color(0x99CBD5E1),
      );
    } else {
      // Subtle outer vignette only — keeps center transparent for QNX speed.
      canvas.drawCircle(
        lCenter,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.transparent,
              const Color(0x2806080E),
              const Color(0xB006080E),
            ],
            stops: const [0.62, 0.80, 1.0],
          ).createShader(Rect.fromCircle(center: lCenter, radius: r)),
      );
    }
    _drawArc(
      canvas,
      lCenter,
      r * 0.92,
      -135,
      speedDeg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.055
        ..strokeCap = StrokeCap.round
        ..color = palette.trail,
    );
    _drawTicks(
      canvas,
      lCenter,
      r * 0.96,
      r * 0.88,
      -135,
      135,
      52,
      4,
      labels: const [
        '0', '20', '40', '60', '80', '100', '120',
        '140', '160', '180', '200', '220', '240', '260'
      ],
      labelR: r * 0.76,
      fontSize: (r * 0.085).clamp(6.0, 15.0),
    );
    canvas.drawLine(
      _polar(lCenter, r * 0.99, speedDeg),
      _polar(lCenter, r * 0.86, speedDeg),
      Paint()
        ..color = palette.needle
        ..strokeWidth = (r * 0.026).clamp(1.6, 4.6)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      lCenter,
      r,
      _metalRingPaint(lCenter, r, palette, (r * 0.028).clamp(1.8, 5.5)),
    );

    // 2. Center Fusion Stage
    final stageRect = Rect.fromLTRB(
      lCx + r * 0.96,
      h * 0.24,
      rCx - r * 0.96,
      h * 0.84,
    );
    if (stageRect.width > 60) {
      _drawCenterStage(canvas, size, stageRect, r);
    }

    // 3. Right Dial (Plan A redesign: zero fake RPM — real SOC%, Fuel%,
    //    PFI live directional energy-flow ring, PHEV combined DTE & dual avg)
    canvas.drawCircle(
      rCenter,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xF2121D24), Color(0xFA06090D)],
        ).createShader(Rect.fromCircle(center: rCenter, radius: r)),
    );
    final socPct = ((data.primaryEnergyIsBattery ? motion.energyPercent : null) ??
            data.batteryPercent)
        ?.clamp(0.0, 100.0);
    final fuelPct = data.fuelPercent?.clamp(0.0, 100.0);
    final arcR = r * 0.91;
    final arcStroke = (r * 0.048).clamp(4.0, 11.0);
    // Left outer arc: HV Battery SOC % (cyan, bottom-left -> top)
    _drawArc(
      canvas,
      rCenter,
      arcR,
      -138,
      -16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = arcStroke
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x2E38BDF8),
    );
    if (socPct != null && socPct > 0) {
      _drawArc(
        canvas,
        rCenter,
        arcR,
        -138,
        -138 + (socPct / 100.0) * 122,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = arcStroke
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFF38BDF8),
      );
    }
    // Right outer arc: Fuel level % (amber, bottom-right -> top)
    _drawArc(
      canvas,
      rCenter,
      arcR,
      16,
      138,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = arcStroke
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x2EF59E0B),
    );
    if (fuelPct != null && fuelPct > 0) {
      _drawArc(
        canvas,
        rCenter,
        arcR,
        138 - (fuelPct / 100.0) * 122,
        138,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = arcStroke
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFF59E0B),
      );
    }
    // Inner directional segmented ring driven strictly by live PFI_PowerFlowIndic
    final flowKind = data.energyFlowKind;
    final flowColor = switch (flowKind) {
      'regen' => const Color(0xFF34D399),
      'discharge' => const Color(0xFF38BDF8),
      'engine' => const Color(0xFFF59E0B),
      _ => palette.ringLight.withValues(alpha: 0.40),
    };
    final segCount = 26;
    final activeCount = switch (flowKind) {
      'regen' => 14,
      'discharge' => 18,
      'engine' => 12,
      _ => 0,
    };
    final segInner = r * 0.72;
    final segOuter = r * 0.785;
    for (var i = 0; i < segCount; i++) {
      final deg = -126.0 + (i / (segCount - 1)) * 252.0;
      final on = flowKind == 'regen'
          ? i >= segCount - activeCount
          : i < activeCount;
      canvas.drawLine(
        _polar(rCenter, segInner, deg),
        _polar(rCenter, segOuter, deg),
        Paint()
          ..color = on ? flowColor : const Color(0x1EFFFFFF)
          ..strokeWidth = (r * 0.017).clamp(1.6, 3.8)
          ..strokeCap = StrokeCap.round,
      );
    }
    // Endpoint micro badges placed cleanly in the open bottom gap between
    // the cyan/amber arc tips (±138° -> ±0.61*r, +0.68*r) so nothing overlaps.
    _drawText(
      canvas,
      socPct != null ? '⚡${socPct.round()}%' : '⚡—',
      Offset(rCenter.dx - r * 0.34, rCenter.dy + r * 0.78),
      fontSize: (r * 0.072).clamp(5.8, 14.0),
      color: const Color(0xFF38BDF8),
      fontWeight: FontWeight.w800,
    );
    _drawText(
      canvas,
      fuelPct != null ? '⛽${fuelPct.round()}%' : '⛽—',
      Offset(rCenter.dx + r * 0.34, rCenter.dy + r * 0.78),
      fontSize: (r * 0.072).clamp(5.8, 14.0),
      color: const Color(0xFFF59E0B),
      fontWeight: FontWeight.w800,
    );
    canvas.drawCircle(
      rCenter,
      r * 0.66,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (r * 0.010).clamp(0.8, 1.8)
        ..color = Colors.white.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      rCenter,
      r,
      _metalRingPaint(rCenter, r, palette, (r * 0.028).clamp(1.8, 5.5)),
    );

    _drawRightDialCore(canvas, rCenter, r * 0.64);

    if (config.spectrumStyle == FeatureScreenConfig.spectrumRadial) {
      _drawRadialSpectrum(
        canvas,
        rCenter,
        r + (r * 0.020).clamp(3.0, 6.0),
        -135,
        135,
        30,
        (r * 0.065).clamp(5.0, 15.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
    }

    if (nightDim) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x18000000),
      );
    }
  }

  void _drawCenterStage(Canvas canvas, Size fullSize, Rect rect, double dialR) {
    final cx = rect.center.dx;
    final topY = rect.top;
    final scale = (rect.height / 360.0).clamp(0.32, 1.3);

    // 2x desktop-style traffic light card floating at top of center stage
    _drawTrafficPill(
      canvas,
      Offset(cx, topY + 34 * scale),
      scale * 0.96,
      data.trafficLights,
      alwaysShow: config.alwaysShowTrafficLight,
      borderTint: palette.ringLight,
    );

    final navMode = config.navFusionMode;
    final g = data.guidance;
    if (hasNavInset && navMode == FeatureScreenConfig.navInset) {
      final win = _twinInsetMapRect(fullSize, config);
      final mapRect = RRect.fromRectAndRadius(win, const Radius.circular(20));
      canvas.drawRRect(
        mapRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = palette.ringLight.withValues(alpha: 0.55),
      );
      if (g != null) {
        _drawGuidanceCard(
          canvas,
          Rect.fromCenter(
            center: Offset(win.center.dx, win.top + 44 * scale),
            width: win.width * 0.88,
            height: (62 * scale).clamp(28.0, 68.0),
          ),
          g,
          palette,
        );
      }
      return;
    }

    final showGuidanceHud = navMode != FeatureScreenConfig.navOff && g != null;
    if (showGuidanceHud) {
      final cardH = (132 * scale).clamp(50.0, 140.0);
      _drawGuidanceCard(
        canvas,
        Rect.fromCenter(
          center: Offset(cx, rect.top + 86 * scale + cardH / 2),
          width: (rect.width * 0.90).clamp(110.0, 430.0),
          height: cardH,
        ),
        g,
        palette,
      );
    }

    if (config.centerSlot == FeatureScreenConfig.centerLyrics) {
      if (showGuidanceHud) {
        // Keep lyrics cleanly tucked below the guidance card instead of overlapping.
        _drawLyricRibbon(
          canvas,
          Offset(cx, rect.bottom - 44 * scale),
          (rect.width * 0.90).clamp(96.0, 430.0),
          (54 * scale).clamp(24.0, 62.0),
          data,
          palette,
        );
        return;
      }
      final line = data.lyricLine.isNotEmpty
          ? data.lyricLine
          : (data.trackTitle.isNotEmpty ? data.trackTitle : l10n('等待播放'));
      _drawText(
        canvas,
        line,
        Offset(cx, rect.center.dy - 10 * scale),
        fontSize: (26 * scale).clamp(9.0, 34.0),
        color: Colors.white,
        fontWeight: FontWeight.w700,
        maxWidth: rect.width * 0.92,
      );
      if (data.trackTitle.isNotEmpty) {
        final sub = data.trackArtist.isEmpty
            ? data.trackTitle
            : '${data.trackTitle} · ${data.trackArtist}';
        _drawText(
          canvas,
          sub,
          Offset(cx, rect.center.dy + 26 * scale),
          fontSize: (14 * scale).clamp(7.0, 18.0),
          color: palette.ringLight.withValues(alpha: 0.85),
          maxWidth: rect.width * 0.86,
        );
      }
      // Live animated equalizer bars synced to playback phase
      final bars = 18;
      final barW = (rect.width * 0.72) / bars;
      final startX = cx - (bars * barW) / 2;
      final barPaint = Paint()..color = palette.ringLight.withValues(alpha: 0.58);
      for (var i = 0; i < bars; i++) {
        final amp = _spectrumAmp(i, bars, motion.spectrumPhase, data.playing);
        final bh = (rect.height * 0.22 * amp).clamp(4.0, rect.height * 0.24);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              startX + i * barW + barW * 0.2,
              rect.bottom - bh - 6 * scale,
              barW * 0.6,
              bh,
            ),
            Radius.circular(3 * scale),
          ),
          barPaint,
        );
      }
      return;
    }

    if (config.centerSlot == FeatureScreenConfig.centerNav) {
      if (showGuidanceHud) return;
      final rr = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, rect.center.dy + 12 * scale),
          width: rect.width * 0.84,
          height: rect.height * 0.58,
        ),
        Radius.circular(18 * scale),
      );
      canvas.drawRRect(rr, Paint()..color = const Color(0x800F172A));
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * scale
          ..color = palette.ringLight.withValues(alpha: 0.30),
      );
      _drawText(
        canvas,
        data.navigating ? l10n('导航引导中') : l10n('巡航模式'),
        Offset(cx, rect.center.dy - 8 * scale),
        fontSize: (22 * scale).clamp(9.0, 28.0),
        color: data.navigating ? palette.energy : Colors.white,
        fontWeight: FontWeight.w700,
      );
      _drawText(
        canvas,
        data.trafficLights.isNotEmpty
            ? l10n('已同步前方路口信号')
            : l10n('无导航转向信息时自动留白'),
        Offset(cx, rect.center.dy + 28 * scale),
        fontSize: (13 * scale).clamp(6.5, 16.0),
        color: const Color(0xB8CBD5E1),
        maxWidth: rect.width * 0.76,
      );
      return;
    }

    // Default: 2x desktop traffic-light at top + real OEM car + lyric card at bottom
    // (HYBRID · 待机 bar removed as requested!).
    final horizonY = rect.top + rect.height * 0.30;
    final roadBottom = rect.bottom - (config.showIntegratedLyrics ? 82 * scale : 18 * scale);
    final roadLeftTop = Offset(cx - rect.width * 0.19, horizonY);
    final roadRightTop = Offset(cx + rect.width * 0.19, horizonY);
    final roadLeftBot = Offset(rect.left + rect.width * 0.04, roadBottom);
    final roadRightBot = Offset(rect.right - rect.width * 0.04, roadBottom);

    // Subtle road surface gradient
    final roadSurface = Path()
      ..moveTo(roadLeftTop.dx, roadLeftTop.dy)
      ..lineTo(roadRightTop.dx, roadRightTop.dy)
      ..lineTo(roadRightBot.dx, roadRightBot.dy)
      ..lineTo(roadLeftBot.dx, roadLeftBot.dy)
      ..close();
    canvas.drawPath(
      roadSurface,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            palette.ringLight.withValues(alpha: 0.05),
            palette.ringLight.withValues(alpha: 0.11),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromLTRB(rect.left, horizonY, rect.right, roadBottom)),
    );
    // Perspective lane rails fading smoothly into the horizon
    final railShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        palette.ringLight.withValues(alpha: 0.0),
        palette.ringLight.withValues(alpha: 0.34),
        palette.ringLight.withValues(alpha: 0.62),
      ],
      stops: const [0.0, 0.45, 1.0],
    ).createShader(Rect.fromLTRB(rect.left, horizonY, rect.right, roadBottom));
    final roadPaint = Paint()
      ..shader = railShader
      ..strokeWidth = (2.2 * scale).clamp(1.0, 3.0)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(roadLeftTop, roadLeftBot, roadPaint);
    canvas.drawLine(roadRightTop, roadRightBot, roadPaint);

    // Ambient power-flow halo under the real extracted OEM car photo
    final flowHaloColor = switch (data.energyFlowKind) {
      'regen' => const Color(0xFF34D399),
      'discharge' => const Color(0xFF38BDF8),
      'engine' => const Color(0xFFF59E0B),
      _ => palette.ringLight,
    };
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, roadBottom - 16 * scale),
        width: rect.width * 0.64,
        height: (48 * scale).clamp(16.0, 56.0),
      ),
      Paint()
        ..color = flowHaloColor.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );

    if (!showGuidanceHud) {
      if (config.showIntegratedLyrics) {
        _drawLyricRibbon(
          canvas,
          Offset(cx, rect.bottom - 38 * scale),
          (rect.width * 0.94).clamp(112.0, 490.0),
          (72 * scale).clamp(30.0, 84.0),
          data,
          palette,
          spectrumPhase: motion.spectrumPhase,
        );
      } else if (config.theme == FeatureScreenConfig.themeGreen) {
        _draw05PlusBadge(
          canvas,
          Offset(cx, rect.bottom - 20 * scale),
          (172 * scale).clamp(64.0, 186.0),
          (28 * scale).clamp(12.0, 30.0),
          '05+ PERFORMANCE',
          palette,
        );
      }
    }
  }

  void _drawRightDialCore(Canvas canvas, Offset c, double r) {
    final slot = config.rightSlot;
    if (slot == FeatureScreenConfig.rightMusic) {
      final vr = r * 0.44;
      final vc = Offset(c.dx, c.dy - r * 0.16);
      canvas.drawCircle(vc, vr, Paint()..color = const Color(0xFF1E1B4B));
      canvas.drawCircle(
        vc,
        vr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (r * 0.025).clamp(1.0, 3.0)
          ..color = palette.ringLight.withValues(alpha: 0.75),
      );
      canvas.drawCircle(vc, vr * 0.26, Paint()..color = palette.accent);
      _drawText(
        canvas,
        data.trackTitle.isNotEmpty ? data.trackTitle : l10n('等待播放'),
        Offset(c.dx, c.dy + r * 0.42),
        fontSize: (r * 0.18).clamp(7.5, 22.0),
        color: Colors.white,
        fontWeight: FontWeight.w700,
        maxWidth: r * 1.55,
      );
      if (data.trackArtist.isNotEmpty) {
        _drawText(
          canvas,
          data.trackArtist,
          Offset(c.dx, c.dy + r * 0.65),
          fontSize: (r * 0.13).clamp(6.5, 15.0),
          color: const Color(0xFF94A3B8),
          maxWidth: r * 1.4,
        );
      }
      return;
    }
    if (slot == FeatureScreenConfig.rightTpms) {
      _drawTpmsCore(canvas, c, r, data, palette, hasPhotoBackdrop: true);
      return;
    }
    // Plan A default: PHEV Combined Range + dual avg consumption + TRIP/ODO (zero fake RPM)
    _drawText(
      canvas,
      l10n('PHEV 综合续航'),
      Offset(c.dx, c.dy - r * 0.56),
      fontSize: (r * 0.125).clamp(6.5, 15.0),
      color: palette.ringLight,
      fontWeight: FontWeight.w700,
      maxWidth: r * 1.45,
    );
    final totalDte = data.totalDteKm;
    _drawText(
      canvas,
      totalDte != null ? '${totalDte.round()}' : '—',
      Offset(c.dx, c.dy - r * 0.16),
      fontSize: (r * 0.44).clamp(13.0, 62.0),
      color: Colors.white,
      fontWeight: FontWeight.w800,
    );
    final fuelOnly = data.fuelOnlyDteKm;
    final dteSplit = (fuelOnly != null && data.dteEvPa != null)
        ? 'km (油 $fuelOnly + 电 ${data.dteEvPa})'
        : 'km';
    _drawText(
      canvas,
      dteSplit,
      Offset(c.dx, c.dy + r * 0.14),
      fontSize: (r * 0.105).clamp(5.8, 13.5),
      color: const Color(0xFF94A3B8),
      maxWidth: r * 1.48,
    );
    canvas.drawLine(
      Offset(c.dx - r * 0.54, c.dy + r * 0.27),
      Offset(c.dx + r * 0.54, c.dy + r * 0.27),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..strokeWidth = 1.0,
    );
    _drawText(
      canvas,
      data.avgFuel != null ? data.avgFuel!.toStringAsFixed(1) : '—',
      Offset(c.dx - r * 0.30, c.dy + r * 0.44),
      fontSize: (r * 0.18).clamp(7.5, 23.0),
      color: const Color(0xFFF59E0B),
      fontWeight: FontWeight.w800,
    );
    _drawText(
      canvas,
      'L/100',
      Offset(c.dx - r * 0.30, c.dy + r * 0.59),
      fontSize: (r * 0.088).clamp(5.2, 11.0),
      color: const Color(0xFF94A3B8),
    );
    _drawText(
      canvas,
      data.avgEle != null ? data.avgEle!.toStringAsFixed(1) : '—',
      Offset(c.dx + r * 0.30, c.dy + r * 0.44),
      fontSize: (r * 0.18).clamp(7.5, 23.0),
      color: const Color(0xFF38BDF8),
      fontWeight: FontWeight.w800,
    );
    _drawText(
      canvas,
      'kWh/100',
      Offset(c.dx + r * 0.30, c.dy + r * 0.59),
      fontSize: (r * 0.088).clamp(5.2, 11.0),
      color: const Color(0xFF94A3B8),
    );
    final tripStr = data.tripKm != null
        ? 'TRIP ${data.tripKm!.toStringAsFixed(1)}'
        : 'TRIP —';
    final odoStr = data.odometerKm != null ? 'ODO ${data.odometerKm!.round()}' : '';
    final tripLine = odoStr.isNotEmpty ? '$tripStr · $odoStr' : tripStr;
    _drawText(
      canvas,
      tripLine,
      Offset(c.dx, c.dy + r * 0.78),
      fontSize: (r * 0.095).clamp(5.5, 12.0),
      color: const Color(0xFFE2E8F0),
      fontWeight: FontWeight.w700,
      maxWidth: r * 1.48,
    );
  }

  @override
  bool shouldRepaint(covariant _TwinDialPainter old) =>
      old.config != config ||
      old.data != data ||
      old.motion != motion ||
      old.palette != palette ||
      old.nightDim != nightDim ||
      old.previewMode != previewMode ||
      old.hasNavBackdrop != hasNavBackdrop ||
      old.hasNavInset != hasNavInset ||
      old.hasRealSpectrum != hasRealSpectrum;
}

// ---------------------------------------------------------------------------
// PLAN B OPTIMIZED: Concentric Dual-Ring Mega-Dial (大炮筒)
// Outer ring = Speedometer (0–260 km/h) or Range/Mileage (0–600 km)
// Inner ring = Left Battery/Fuel % sector + Right Throttle/Power % sector
// ---------------------------------------------------------------------------

class _MegaDialPainter extends CustomPainter {
  final FeatureScreenConfig config;
  final FeatureClusterData data;
  final ClusterGaugeMotion motion;
  final FeatureDialPalette palette;
  final bool nightDim;
  final bool previewMode;
  final bool hasNavBackdrop;
  final bool hasNavInset;
  final bool hasRealSpectrum;

  _MegaDialPainter({
    required this.config,
    required this.data,
    required this.motion,
    required this.palette,
    required this.nightDim,
    required this.previewMode,
    this.hasNavBackdrop = false,
    this.hasNavInset = false,
    this.hasRealSpectrum = false,
  }) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    _drawClusterBackdrop(
      canvas,
      size,
      config,
      palette,
      data,
      motion.spectrumPhase,
      hasNavBackdrop: hasNavBackdrop,
      hasNavInset: hasNavInset,
    );
    if (!hasRealSpectrum &&
        config.spectrumStyle == FeatureScreenConfig.spectrumHorizon) {
      // Full-width horizon equalizer laid across the bottom floor behind dials.
      _drawHorizonSpectrum(
        canvas,
        w * 0.04,
        w * 0.96,
        h * 0.852,
        64,
        (h * 0.145).clamp(16.0, 96.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
    }
    final center = Offset(w * 0.50, h * 0.538);
    final rOut =
        math.min(w * 0.155, h * 0.318).clamp(36.0, math.min(w, h) * 0.41);
    final rIn = rOut * 0.585;

    if (config.spectrumStyle == FeatureScreenConfig.spectrumRadial) {
      _drawRadialSpectrum(
        canvas,
        center,
        rOut + (rOut * 0.045).clamp(4.0, 12.0),
        -135,
        -42,
        16,
        (rOut * 0.13).clamp(8.0, 32.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
      _drawRadialSpectrum(
        canvas,
        center,
        rOut + (rOut * 0.045).clamp(4.0, 12.0),
        42,
        135,
        16,
        (rOut * 0.13).clamp(8.0, 32.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
    }

    // 1. Calm dark left backdrop so OEM left speed rests quietly without clash
    if (previewMode) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(w * 0.19, h * 0.54),
            width: w * 0.18,
            height: h * 0.48,
          ),
          const Radius.circular(12),
        ),
        Paint()..color = const Color(0x450A0E16),
      );
      _drawText(
        canvas,
        data.speedKmh != null ? '${data.speedKmh!.round()}' : '—',
        Offset(w * 0.19, h * 0.48),
        fontSize: h * 0.14,
        color: const Color(0x99FFFFFF),
        fontWeight: FontWeight.w300,
      );
      _drawText(
        canvas,
        l10n('原厂左区'),
        Offset(w * 0.19, h * 0.64),
        fontSize: (h * 0.055).clamp(7.0, 12.0),
        color: const Color(0x70CBD5E1),
      );
    }

    // 2. Outer Ring (0–260 Speedometer OR 0–600 Range/Mileage)
    final isRange = config.outerMode == FeatureScreenConfig.outerRange;
    final speedVal = (motion.speedKmh ?? data.speedKmh ?? 0).clamp(0.0, 260.0);
    final rangeVal = (motion.rangeKm ?? data.rangeKm ?? 0).clamp(0.0, 600.0);
    final outerRatio = isRange ? (rangeVal / 600.0) : (speedVal / 260.0);
    final outerDeg = -135.0 + outerRatio * 270.0;

    canvas.drawCircle(
      center,
      rOut,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xF21B202B), Color(0xFA070910)],
        ).createShader(Rect.fromCircle(center: center, radius: rOut)),
    );
    _drawArc(
      canvas,
      center,
      rOut * 0.92,
      -135,
      outerDeg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = rOut * 0.055
        ..strokeCap = StrokeCap.round
        ..color = palette.trail,
    );
    // 3. Metallic separator between outer & inner concentric rings
    //    (painted BEFORE outer ticks/numbers and kept at 0.641*rOut so 3-digit
    //    speed labels at 0.785*rOut have generous breathing room on both sides).
    canvas.drawCircle(
      center,
      rIn + rOut * 0.056,
      Paint()..color = const Color(0xEA080A10),
    );
    canvas.drawCircle(
      center,
      rIn + rOut * 0.056,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (rOut * 0.010).clamp(0.8, 1.8)
        ..color = palette.ringLight.withValues(alpha: 0.45),
    );
    _drawTicks(
      canvas,
      center,
      rOut * 0.965,
      rOut * 0.900,
      -135,
      135,
      isRange ? 36 : 52,
      isRange ? 6 : 4,
      labels: isRange
          ? const ['0', '100', '200', '300', '400', '500', '600']
          : const [
              '0', '20', '40', '60', '80', '100', '120',
              '140', '160', '180', '200', '220', '240', '260'
            ],
      labelR: rOut * 0.785,
      redFromIdx: isRange ? null : 44,
      fontSize: (rOut * 0.072).clamp(5.5, 16.0),
    );
    canvas.drawLine(
      _polar(center, rOut * 0.99, outerDeg),
      _polar(center, rOut * 0.875, outerDeg),
      Paint()
        ..color = palette.needle
        ..strokeWidth = (rOut * 0.026).clamp(1.6, 4.8)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      center,
      rOut,
      _metalRingPaint(center, rOut, palette, (rOut * 0.030).clamp(1.8, 5.8)),
    );

    // 4. Inner Concentric Ring:
    //    Left sector (-142° .. -20°): Battery / Fuel reserve %
    //    Right sector (+20° .. +142°): Throttle / Power demand %
    final energyPct = data.primaryEnergyPercent;
    final smoothEnergyPct = motion.energyPercent ?? energyPct;
    final energyRatio =
        smoothEnergyPct != null ? (smoothEnergyPct / 100.0).clamp(0.0, 1.0) : 0.0;
    final energyLow = energyPct != null && energyPct <= 20;
    final energyCol = energyLow ? const Color(0xFFEF4444) : palette.energy;

    final throttlePct = data.throttlePercent;
    final smoothThrottle = motion.throttlePercent ?? throttlePct;
    final flowKind = data.energyFlowKind;
    final flowLabel = data.energyFlowLabel;
    final hasThrottle = throttlePct != null;
    final double rightArcRatio = motion.rightArcRatio;
    final Color rightArcColor;
    final Color? rightArcHigh;
    final String rightReadout;
    if (hasThrottle) {
      rightArcColor = palette.throttle;
      rightArcHigh = palette.throttleHot;
      rightReadout = '▲${(smoothThrottle ?? throttlePct).round()}%';
    } else if (flowKind == 'regen') {
      rightArcColor = const Color(0xFF10B981);
      rightArcHigh = const Color(0xFF34D399);
      rightReadout = flowLabel.isNotEmpty ? '↙$flowLabel' : '↙回收';
    } else if (flowKind == 'discharge') {
      rightArcColor = const Color(0xFF38BDF8);
      rightArcHigh = const Color(0xFFF59E0B);
      rightReadout = flowLabel.isNotEmpty ? '↗$flowLabel' : '↗放电';
    } else if (flowKind == 'engine') {
      rightArcColor = palette.throttle;
      rightArcHigh = palette.throttleHot;
      rightReadout = flowLabel.isNotEmpty ? flowLabel : '燃油';
    } else {
      rightArcColor = palette.throttle;
      rightArcHigh = palette.throttleHot;
      rightReadout = flowLabel.isNotEmpty ? flowLabel : '▲—';
    }
    final segStroke = rOut * 0.060;

    _drawSegmentedArc(
      canvas,
      center,
      rIn,
      -142,
      -20,
      12,
      energyRatio,
      activeColor: energyCol,
      strokeWidth: segStroke,
      reverse: false,
    );
    _drawSegmentedArc(
      canvas,
      center,
      rIn,
      20,
      142,
      12,
      rightArcRatio,
      activeColor: rightArcColor,
      highColor: rightArcHigh,
      strokeWidth: segStroke,
      reverse: true,
    );

    // 5. Inner core readout
    final coreR = rIn - rOut * 0.062;
    canvas.drawCircle(
      center,
      coreR,
      Paint()..color = const Color(0xF20A0C12),
    );
    canvas.drawCircle(
      center,
      coreR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0x20FFFFFF),
    );
    if (config.theme == FeatureScreenConfig.themeGreen) {
      _draw05PlusBadge(
        canvas,
        Offset(center.dx, center.dy - coreR * 0.56),
        (rOut * 0.68).clamp(52.0, 168.0),
        (rOut * 0.115).clamp(11.0, 28.0),
        '05+ PERFORMANCE',
        palette,
      );
    } else {
      _drawText(
        canvas,
        isRange ? l10n('续航 · 里程外环') : l10n('码表 · 双环仪'),
        Offset(center.dx, center.dy - coreR * 0.48),
        fontSize: (rOut * 0.072).clamp(5.5, 12.0),
        color: palette.ringLight,
        fontWeight: FontWeight.w700,
      );
    }
    final primaryText = isRange
        ? (data.rangeKm != null ? '${(motion.rangeKm ?? data.rangeKm!).round()}' : '—')
        : (data.speedKmh != null ? '${(motion.speedKmh ?? data.speedKmh!).round()}' : '—');
    _drawText(
      canvas,
      primaryText,
      Offset(center.dx, center.dy + coreR * 0.02),
      fontSize: (rOut * 0.36).clamp(13.0, 58.0),
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontStyle: FontStyle.italic,
    );
    _drawText(
      canvas,
      isRange
          ? 'km'
          : (data.gear.isNotEmpty ? 'km/h · ${data.gear}' : 'km/h'),
      Offset(center.dx, center.dy + coreR * 0.38),
      fontSize: (rOut * 0.088).clamp(6.0, 15.0),
      color: const Color(0xFF94A3B8),
      fontWeight: FontWeight.w700,
    );

    // Dual inner legend readouts inside core bottom
    final leftLabel = data.primaryEnergyIsBattery ? '⚡' : '⛽';
    _drawText(
      canvas,
      energyPct != null ? '$leftLabel${energyPct.round()}%' : '$leftLabel—',
      Offset(center.dx - coreR * 0.38, center.dy + coreR * 0.64),
      fontSize: (rOut * 0.078).clamp(5.5, 13.0),
      color: energyCol,
      fontWeight: FontWeight.w800,
    );
    _drawText(
      canvas,
      rightReadout,
      Offset(center.dx + coreR * 0.34, center.dy + coreR * 0.64),
      fontSize: (rOut * (hasThrottle ? 0.078 : 0.062)).clamp(5.2, 12.0),
      color: rightArcRatio >= 0.75 && hasThrottle
          ? palette.throttleHot
          : rightArcColor,
      fontWeight: FontWeight.w800,
      maxWidth: coreR * 0.78,
    );

    // Bottom frameless TRIP · ODO centered in the lower dial gap (matches TwinDial)
    final tripStr = data.tripKm != null
        ? 'TRIP ${data.tripKm!.toStringAsFixed(1)}'
        : 'TRIP —';
    final odoStr = data.odometerKm != null
        ? 'ODO ${data.odometerKm!.round()}'
        : '';
    _drawText(
      canvas,
      odoStr.isNotEmpty ? '$tripStr · $odoStr' : tripStr,
      Offset(center.dx, center.dy + rOut * 0.78),
      fontSize: (rOut * 0.078).clamp(5.8, 13.5),
      color: const Color(0xFFE2E8F0),
      fontWeight: FontWeight.w700,
      maxWidth: rOut * 1.12,
    );

    // 6. Right Wing Circular Dial (sits cleanly below the enlarged 2x traffic
    //    light bar above it and above the 87.0% QNX bottom fuel/EV bar).
    final rwCenter = Offset(w * (0.785 + config.rightAlignX), h * 0.625);
    final rwR = math.min(w * 0.095, h * 0.215).clamp(24.0, rOut * 0.74);

    // Same 2x desktop-style traffic light control as TwinDial floating cleanly
    // above the right wing (separate lyric banner removed; lyrics live inside
    // the right-wing slot when selected).
    final tlScale = (h / 720.0).clamp(0.32, 1.05);
    _drawTrafficPill(
      canvas,
      Offset(rwCenter.dx, h * 0.285),
      tlScale * 0.96,
      data.trafficLights,
      alwaysShow: config.alwaysShowTrafficLight,
      borderTint: palette.ringLight,
    );

    _drawRightWing(canvas, rwCenter, rwR);

    if (nightDim) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x18000000),
      );
    }
  }

  void _drawRightWing(Canvas canvas, Offset c, double r) {
    final navMode = config.navFusionMode;
    final g = data.guidance;
    if (hasNavInset && navMode == FeatureScreenConfig.navInset) {
      // Leave interior transparent so the circular live shared map texture shows.
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (r * 0.028).clamp(1.6, 4.5)
          ..color = palette.ringLight.withValues(alpha: 0.78),
      );
      if (g != null) {
        _drawGuidanceCard(
          canvas,
          Rect.fromCenter(
            center: Offset(c.dx, c.dy + r * 0.56),
            width: r * 1.44,
            height: (r * 0.36).clamp(24.0, 56.0),
          ),
          g,
          palette,
        );
      }
      return;
    }

    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [palette.bgCenter.withValues(alpha: 0.96), const Color(0xFA060906)],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (r * 0.024).clamp(1.2, 3.0)
        ..color = palette.ringLight.withValues(alpha: 0.56),
    );

    if (navMode != FeatureScreenConfig.navOff && g != null) {
      final arrowSize = (r * 0.52).clamp(22.0, 78.0);
      _drawTurnArrow(canvas, Offset(c.dx, c.dy - r * 0.30), arrowSize, g.icon, palette.ringLight);
      final dist = g.formattedSegDistance;
      _drawText(
        canvas,
        dist.isNotEmpty ? dist : g.turnActionLabel,
        Offset(c.dx, c.dy + r * 0.16),
        fontSize: (r * 0.26).clamp(10.0, 42.0),
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontStyle: FontStyle.italic,
        maxWidth: r * 1.55,
      );
      _drawText(
        canvas,
        g.nextRoadName.isNotEmpty ? '${g.turnActionLabel} · ${g.nextRoadName}' : g.turnActionLabel,
        Offset(c.dx, c.dy + r * 0.45),
        fontSize: (r * 0.12).clamp(6.5, 19.0),
        color: palette.ringLight,
        fontWeight: FontWeight.w700,
        maxWidth: r * 1.52,
      );
      final sum = g.formattedRouteSummary;
      if (sum.isNotEmpty) {
        _drawText(
          canvas,
          sum,
          Offset(c.dx, c.dy + r * 0.67),
          fontSize: (r * 0.095).clamp(5.5, 15.0),
          color: const Color(0xFF94A3B8),
          fontWeight: FontWeight.w600,
          maxWidth: r * 1.38,
        );
      }
      return;
    }

    if (config.rightSlot == FeatureScreenConfig.rightLyrics) {
      _drawText(
        canvas,
        data.lyricLine.isNotEmpty
            ? data.lyricLine
            : (data.trackTitle.isNotEmpty ? data.trackTitle : l10n('等待播放')),
        Offset(c.dx, c.dy - r * 0.10),
        fontSize: (r * 0.155).clamp(7.0, 22.0),
        color: Colors.white,
        fontWeight: FontWeight.w700,
        maxWidth: r * 1.65,
      );
      _drawText(
        canvas,
        data.trackArtist.isNotEmpty ? data.trackArtist : l10n('歌词红绿灯'),
        Offset(c.dx, c.dy + r * 0.22),
        fontSize: (r * 0.115).clamp(6.0, 14.0),
        color: palette.ringLight,
        maxWidth: r * 1.4,
      );
      _drawHorizonSpectrum(
        canvas,
        c.dx - r * 0.48,
        c.dx + r * 0.48,
        c.dy + r * 0.58,
        9,
        (r * 0.16).clamp(6.0, 26.0),
        palette,
        motion.spectrumPhase,
        data.playing,
      );
      return;
    }

    if (config.rightSlot == FeatureScreenConfig.rightNav) {
      if (g != null) {
        final arrowSize = (r * 0.52).clamp(22.0, 78.0);
        _drawTurnArrow(canvas, Offset(c.dx, c.dy - r * 0.30), arrowSize, g.icon, palette.ringLight);
        final dist = g.formattedSegDistance;
        _drawText(
          canvas,
          dist.isNotEmpty ? dist : g.turnActionLabel,
          Offset(c.dx, c.dy + r * 0.16),
          fontSize: (r * 0.26).clamp(10.0, 42.0),
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontStyle: FontStyle.italic,
          maxWidth: r * 1.55,
        );
        _drawText(
          canvas,
          g.nextRoadName.isNotEmpty ? '${g.turnActionLabel} · ${g.nextRoadName}' : g.turnActionLabel,
          Offset(c.dx, c.dy + r * 0.45),
          fontSize: (r * 0.12).clamp(6.5, 19.0),
          color: palette.ringLight,
          fontWeight: FontWeight.w700,
          maxWidth: r * 1.52,
        );
        final sum = g.formattedRouteSummary;
        if (sum.isNotEmpty) {
          _drawText(
            canvas,
            sum,
            Offset(c.dx, c.dy + r * 0.67),
            fontSize: (r * 0.095).clamp(5.5, 15.0),
            color: const Color(0xFF94A3B8),
            fontWeight: FontWeight.w600,
            maxWidth: r * 1.38,
          );
        }
      } else {
        _drawTurnArrow(canvas, Offset(c.dx, c.dy - r * 0.24), (r * 0.44).clamp(20.0, 66.0), 9, palette.ringLight);
        _drawText(
          canvas,
          l10n('巡航待机'),
          Offset(c.dx, c.dy + r * 0.24),
          fontSize: (r * 0.20).clamp(9.0, 28.0),
          color: Colors.white,
          fontWeight: FontWeight.w700,
        );
        _drawText(
          canvas,
          l10n('等待高德导航引导'),
          Offset(c.dx, c.dy + r * 0.50),
          fontSize: (r * 0.11).clamp(6.0, 14.0),
          color: const Color(0xFF94A3B8),
        );
      }
      return;
    }

    if (config.rightSlot == FeatureScreenConfig.rightTpms) {
      _drawTpmsCore(canvas, c, r * 0.94, data, palette, hasPhotoBackdrop: true);
      return;
    }

    if (config.rightSlot == FeatureScreenConfig.rightGmeter) {
      // Optional G-Meter radar crosshair (honestly tagged when G/throttle missing)
      final gridPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = palette.ringLight.withValues(alpha: 0.20);
      canvas.drawCircle(c, r * 0.58, gridPaint);
      canvas.drawCircle(c, r * 0.28, gridPaint);
      canvas.drawLine(Offset(c.dx - r * 0.72, c.dy), Offset(c.dx + r * 0.72, c.dy), gridPaint);
      canvas.drawLine(Offset(c.dx, c.dy - r * 0.72), Offset(c.dx, c.dy + r * 0.72), gridPaint);
      final hasThr = data.throttlePercent != null;
      final thr = hasThr ? ((motion.throttlePercent ?? data.throttlePercent!) - 20) / 100.0 : 0.0;
      final dot = Offset(c.dx, c.dy - (thr * r * 0.42).clamp(-r * 0.45, r * 0.45));
      canvas.drawCircle(dot, (r * 0.09).clamp(4.0, 12.0), Paint()..color = palette.energy.withValues(alpha: 0.35));
      canvas.drawCircle(dot, (r * 0.045).clamp(2.0, 6.0), Paint()..color = palette.ringLight);
      _drawText(
        canvas,
        l10n('G-METER · 工况'),
        Offset(c.dx, c.dy - r * 0.76),
        fontSize: (r * 0.105).clamp(6.0, 13.0),
        color: palette.ringLight,
        fontWeight: FontWeight.w700,
      );
      if (!hasThr) {
        _drawText(
          canvas,
          l10n('待接入G值'),
          Offset(c.dx, c.dy + r * 0.36),
          fontSize: (r * 0.095).clamp(5.5, 12.0),
          color: const Color(0xC8FBBF24),
          fontWeight: FontWeight.w600,
        );
      }
      _drawText(
        canvas,
        data.totalDteKm != null
            ? '${l10n('续航')} ${data.totalDteKm!.round()} km'
            : '—',
        Offset(c.dx, c.dy + r * 0.76),
        fontSize: (r * 0.105).clamp(5.8, 13.0),
        color: const Color(0xFFCBD5E1),
        fontWeight: FontWeight.w600,
      );
      return;
    }

    // Default for megaDial: 能耗舱 — dual EV (cyan) + Fuel (amber) range arcs
    // when hybrid DTE values exist, otherwise single combined range arc.
    final dte = data.totalDteKm;
    final evDte = data.dteEvPa;
    final fuelDte = data.fuelOnlyDteKm;
    final isHybridRange = evDte != null && fuelDte != null && (evDte + fuelDte) > 0;
    final arcW = (r * 0.055).clamp(2.8, 9.0);
    if (isHybridRange) {
      // Left half arc: EV range (cyan), max ref 120 km
      _drawArc(
        canvas,
        c,
        r * 0.87,
        -145,
        -8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = arcW
          ..strokeCap = StrokeCap.round
          ..color = const Color(0x2B38BDF8),
      );
      if (evDte > 0) {
        _drawArc(
          canvas,
          c,
          r * 0.87,
          -145,
          -145 + (evDte / 120.0).clamp(0.0, 1.0) * 137,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = arcW
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFF38BDF8),
        );
      }
      // Right half arc: Fuel range (amber), max ref 600 km
      _drawArc(
        canvas,
        c,
        r * 0.87,
        8,
        145,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = arcW
          ..strokeCap = StrokeCap.round
          ..color = const Color(0x2BF59E0B),
      );
      if (fuelDte > 0) {
        _drawArc(
          canvas,
          c,
          r * 0.87,
          145 - (fuelDte / 600.0).clamp(0.0, 1.0) * 137,
          145,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = arcW
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFFF59E0B),
        );
      }
      _drawText(
        canvas,
        '⚡$evDte · ⛽$fuelDte km',
        Offset(c.dx, c.dy - r * 0.56),
        fontSize: (r * 0.112).clamp(5.8, 17.0),
        color: palette.ringLight,
        fontWeight: FontWeight.w700,
        maxWidth: r * 1.42,
      );
    } else {
      final dteRatio = dte != null ? (dte / 650.0).clamp(0.0, 1.0) : 0.0;
      final dteCol = dte == null
          ? const Color(0xFF64748B)
          : (dte < 40
              ? const Color(0xFFFF3B30)
              : (dte < 80 ? const Color(0xFFF59E0B) : palette.ringLight));
      _drawArc(
        canvas,
        c,
        r * 0.87,
        -145,
        145,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = arcW
          ..strokeCap = StrokeCap.round
          ..color = const Color(0x1CFFFFFF),
      );
      if (dte != null && dte > 0) {
        _drawArc(
          canvas,
          c,
          r * 0.87,
          -145,
          -145 + dteRatio * 290,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = arcW
            ..strokeCap = StrokeCap.round
            ..color = dteCol,
        );
      }
      _drawText(
        canvas,
        dte != null ? '${l10n('续航')} ${dte.round()} km' : l10n('续航 —'),
        Offset(c.dx, c.dy - r * 0.56),
        fontSize: (r * 0.12).clamp(6.0, 19.0),
        color: dteCol,
        fontWeight: FontWeight.w700,
      );
    }
    _drawText(
      canvas,
      data.avgFuel != null ? data.avgFuel!.toStringAsFixed(1) : '—',
      Offset(c.dx - r * 0.10, c.dy - r * 0.18),
      fontSize: (r * 0.34).clamp(11.0, 56.0),
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontStyle: FontStyle.italic,
    );
    _drawText(
      canvas,
      'L/100',
      Offset(c.dx + r * 0.42, c.dy - r * 0.14),
      fontSize: (r * 0.105).clamp(5.2, 16.0),
      color: const Color(0xFF94A3B8),
      fontWeight: FontWeight.w600,
    );
    canvas.drawLine(
      Offset(c.dx - r * 0.52, c.dy + r * 0.06),
      Offset(c.dx + r * 0.52, c.dy + r * 0.06),
      Paint()
        ..color = palette.ringLight.withValues(alpha: 0.22)
        ..strokeWidth = 1.2,
    );
    _drawText(
      canvas,
      data.avgEle != null ? data.avgEle!.toStringAsFixed(1) : '—',
      Offset(c.dx - r * 0.10, c.dy + r * 0.27),
      fontSize: (r * 0.25).clamp(8.5, 42.0),
      color: palette.energy,
      fontWeight: FontWeight.w800,
      fontStyle: FontStyle.italic,
    );
    _drawText(
      canvas,
      'kWh/100km',
      Offset(c.dx + r * 0.42, c.dy + r * 0.28),
      fontSize: (r * 0.088).clamp(4.8, 13.5),
      color: const Color(0xFF94A3B8),
      fontWeight: FontWeight.w600,
    );
    final isRegen = data.energyFlowKind == 'regen';
    final isDis = data.energyFlowKind == 'discharge';
    final flowText = data.energyFlowLabel.isNotEmpty
        ? (isRegen
            ? '↙ ${data.energyFlowLabel}'
            : (isDis ? '↗ ${data.energyFlowLabel}' : data.energyFlowLabel))
        : l10n('待机');
    final fc = isRegen
        ? const Color(0xFF10E8A0)
        : (isDis ? palette.throttle : const Color(0xFF94A3B8));
    final pillW = r * 0.96;
    final pillH = (r * 0.22).clamp(13.0, 34.0);
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(c.dx, c.dy + r * 0.62), width: pillW, height: pillH),
      Radius.circular(pillH / 2),
    );
    canvas.drawRRect(pillRect, Paint()..color = fc.withValues(alpha: 0.15));
    canvas.drawRRect(
      pillRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = fc.withValues(alpha: 0.80),
    );
    _drawText(
      canvas,
      flowText,
      Offset(c.dx, c.dy + r * 0.62),
      fontSize: (r * 0.115).clamp(5.5, 18.0),
      color: fc,
      fontWeight: FontWeight.w800,
      maxWidth: pillW * 0.88,
    );
  }

  @override
  bool shouldRepaint(covariant _MegaDialPainter old) =>
      old.config != config ||
      old.data != data ||
      old.motion != motion ||
      old.palette != palette ||
      old.nightDim != nightDim ||
      old.previewMode != previewMode ||
      old.hasNavBackdrop != hasNavBackdrop ||
      old.hasNavInset != hasNavInset ||
      old.hasRealSpectrum != hasRealSpectrum;
}

// ---------------------------------------------------------------------------
// Minimal GT Mode (极简超跑): velvety obsidian canvas inspired by modern
// Italian GT cockpits — left hero car + aero speed-lines + drive mode/TPMS,
// center lyric + silky harmonic wave + playback glyphs, right slim hairline
// horizontal telemetry bars (100% real verified IP753 data, zero fake oil°C).
// ---------------------------------------------------------------------------

Rect _minimalGtCarRect(Size size) {
  final w = size.width;
  final h = size.height;
  return Rect.fromCenter(
    center: Offset(w * 0.365, h * 0.495),
    width: (w * 0.215).clamp(96.0, 420.0),
    height: (h * 0.310).clamp(54.0, 224.0),
  );
}

class _MinimalGtPainter extends CustomPainter {
  final FeatureScreenConfig config;
  final FeatureClusterData data;
  final ClusterGaugeMotion motion;
  final FeatureDialPalette palette;
  final bool nightDim;
  final bool previewMode;
  final bool hasNavBackdrop;
  final bool hasRealSpectrum;

  _MinimalGtPainter({
    required this.config,
    required this.data,
    required this.motion,
    required this.palette,
    required this.nightDim,
    required this.previewMode,
    required this.hasNavBackdrop,
    this.hasRealSpectrum = false,
  }) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final s = (h / 720.0).clamp(0.32, 1.25);

    // 1. Velvety obsidian backdrop (or translucent scrim over AMap 3D pure map)
    if (hasNavBackdrop) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x9E060709),
      );
    } else if (config.wallpaper != FeatureScreenConfig.wallpaperDesktop) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.26, -0.05),
            radius: 0.92,
            colors: [
              Color(0xFF171316),
              Color(0xFF0B0C0E),
              Color(0xFF050608),
            ],
            stops: [0.0, 0.45, 1.0],
          ).createShader(Offset.zero & size),
      );
    } else {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x94050608),
      );
    }

    // Subtle warm crimson/theme halo behind hero car (matches Italian GT reference)
    final carRect = _minimalGtCarRect(size);
    final accentWarm = config.theme == FeatureScreenConfig.themeGold
        ? const Color(0xFFD94B43)
        : palette.ringLight;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(carRect.center.dx - 10 * s, carRect.center.dy - 14 * s),
        width: carRect.width * 1.18,
        height: carRect.height * 0.92,
      ),
      Paint()
        ..color = accentWarm.withValues(alpha: 0.16)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 42 * s),
    );
    // Delicate sweeping aero speed-line arcs arching over roofline
    final aeroPath1 = Path()
      ..moveTo(carRect.left - 8 * s, carRect.top + carRect.height * 0.22)
      ..cubicTo(
        carRect.left + carRect.width * 0.28,
        carRect.top - 34 * s,
        carRect.left + carRect.width * 0.62,
        carRect.top - 22 * s,
        carRect.right + 28 * s,
        carRect.top + carRect.height * 0.34,
      );
    canvas.drawPath(
      aeroPath1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.6 * s).clamp(0.8, 2.2)
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            const Color(0xFF94A3B8).withValues(alpha: 0.42),
            accentWarm.withValues(alpha: 0.65),
            Colors.transparent,
          ],
          stops: const [0.0, 0.32, 0.72, 1.0],
        ).createShader(Rect.fromLTWH(
            carRect.left - 10 * s, carRect.top - 40 * s, carRect.width + 44 * s, carRect.height)),
    );
    final aeroPath2 = Path()
      ..moveTo(carRect.left + carRect.width * 0.12, carRect.top + carRect.height * 0.10)
      ..quadraticBezierTo(
        carRect.left + carRect.width * 0.56,
        carRect.top - 16 * s,
        carRect.right + 14 * s,
        carRect.top + carRect.height * 0.24,
      );
    canvas.drawPath(
      aeroPath2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.0 * s).clamp(0.6, 1.4)
        ..color = Colors.white.withValues(alpha: 0.22),
    );

    // Subtle left-zone preview hint when viewed inside DesktopSettings
    if (previewMode) {
      _drawText(
        canvas,
        data.speedKmh != null ? '${data.speedKmh!.round()}' : '0',
        Offset(w * 0.165, h * 0.36),
        fontSize: (46 * s).clamp(14.0, 56.0),
        color: Colors.white,
        fontWeight: FontWeight.w500,
      );
      _drawText(
        canvas,
        'km/h · QNX 原生区',
        Offset(w * 0.165, h * 0.435),
        fontSize: (13 * s).clamp(6.0, 15.0),
        color: const Color(0x88CBD5E1),
      );
    }

    // Optional 2x desktop-style traffic light pill floating neatly at top-center
    _drawTrafficPill(
      canvas,
      Offset(w * 0.50, h * 0.225),
      s * 0.88,
      data.trafficLights,
      alwaysShow: config.alwaysShowTrafficLight,
      borderTint: palette.ringLight,
    );

    // 2. Underneath hero car: clean DRIVE MODE + 4-wheel TPMS single line
    final modeText = data.driveMode.isNotEmpty
        ? data.driveMode.toUpperCase()
        : (data.energyFlowLabel.isNotEmpty ? data.energyFlowLabel : 'HYBRID');
    final modeLabelTp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: 'LYNK & CO  ·  ',
            style: TextStyle(
              fontSize: (15 * s).clamp(6.8, 17.0),
              color: const Color(0xFF94A3B8),
              fontWeight: FontWeight.w600,
              letterSpacing: 1.4 * s,
            ),
          ),
          TextSpan(
            text: modeText,
            style: TextStyle(
              fontSize: (15 * s).clamp(6.8, 17.0),
              color: accentWarm,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4 * s,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: carRect.width * 1.15);
    modeLabelTp.paint(
      canvas,
      Offset(carRect.left + 8 * s, carRect.bottom + 14 * s),
    );

    final tpmsVals = [
      data.flPressure,
      data.frPressure,
      data.rlPressure,
      data.rrPressure,
    ];
    final hasAnyTpms = tpmsVals.any((v) => v != null);
    final tpmsText = hasAnyTpms
        ? '${tpmsVals.map((v) => v == null ? '—' : v.toStringAsFixed(1)).join('  |  ')}  bar'
        : '— | — | — | — bar';
    _drawLeftText(
      canvas,
      tpmsText,
      Offset(carRect.left + 8 * s, carRect.bottom + 44 * s),
      fontSize: (18 * s).clamp(7.5, 21.0),
      color: const Color(0xFFE2E8F0),
      fontWeight: FontWeight.w600,
      maxWidth: carRect.width * 1.25,
    );

    // 3. Center Media Column: crisp lyric + subtitle + silky 3-layer sine wave + glyphs
    final mCx = w * 0.585;
    final line = data.lyricLine.isNotEmpty
        ? data.lyricLine
        : (data.trackTitle.isNotEmpty ? data.trackTitle : l10n('等待播放'));
    final sub = data.lyricLine.isNotEmpty && data.trackTitle.isNotEmpty
        ? (data.trackArtist.isNotEmpty
            ? '${data.trackTitle} · ${data.trackArtist}'
            : data.trackTitle)
        : data.trackArtist;
    _drawText(
      canvas,
      line,
      Offset(mCx, h * 0.415),
      fontSize: (34 * s).clamp(11.0, 40.0),
      color: const Color(0xFFF8FAFC),
      fontWeight: FontWeight.w600,
      maxWidth: w * 0.22,
    );
    if (sub.isNotEmpty) {
      _drawText(
        canvas,
        sub,
        Offset(mCx, h * 0.478),
        fontSize: (20 * s).clamp(7.5, 22.0),
        color: const Color(0xFFCBBBA2),
        fontWeight: FontWeight.w500,
        maxWidth: w * 0.20,
      );
    }

    // Real live AudioSpectrum (synced to Desktop Settings -> 动画频谱) overlays
    // this exact region; fall back to decorative preview wave only inside Settings thumbnail.
    if (!hasRealSpectrum) {
      _drawSilkWaveRibbon(
        canvas,
        Offset(mCx, h * 0.568),
        w * 0.185,
        46 * s,
        motion.spectrumPhase,
        data.playing,
        accentWarm,
      );
    }

    // Minimalist playback control glyphs (visual state indicator)
    _drawMinimalMediaGlyphs(canvas, Offset(mCx, h * 0.655), s, data.playing);

    // 4. Right Minimal Telemetry Column: slim hairline horizontal bars + vertical notch ticks
    final rLeft = w * 0.708;
    final rWidth = w * 0.168;
    final halfW = (rWidth - 26 * s) / 2;

    // Row 1: Fuel avg (left) | EV avg (right)
    _drawSlimGauge(
      canvas,
      Offset(rLeft, h * 0.382),
      halfW,
      s,
      icon: '⛽',
      value: data.avgFuel != null ? data.avgFuel!.toStringAsFixed(1) : '—',
      unit: 'L/100km',
      ratio: data.avgFuel != null ? (data.avgFuel! / 16.0).clamp(0.0, 1.0) : 0.0,
      color: const Color(0xFFE5C07B),
    );
    _drawSlimGauge(
      canvas,
      Offset(rLeft + halfW + 26 * s, h * 0.382),
      halfW,
      s,
      icon: '⚡',
      value: data.avgEle != null ? data.avgEle!.toStringAsFixed(1) : '—',
      unit: 'kWh/100km',
      ratio: data.avgEle != null ? (data.avgEle! / 40.0).clamp(0.0, 1.0) : 0.0,
      color: const Color(0xFF93C5FD),
    );

    // Row 2: Full-width PHEV Combined Range (replaces unverified locked 101°C oil temp!)
    final dte = data.totalDteKm;
    final fuelOnly = data.fuelOnlyDteKm;
    final dteSub = (fuelOnly != null && data.dteEvPa != null)
        ? '油$fuelOnly + 电${data.dteEvPa} km'
        : 'km';
    _drawSlimGauge(
      canvas,
      Offset(rLeft, h * 0.495),
      rWidth,
      s,
      icon: '◈',
      value: dte != null ? '综合续航 ${dte.round()}' : '综合续航 —',
      unit: dteSub,
      ratio: dte != null ? (dte / 650.0).clamp(0.0, 1.0) : 0.0,
      color: const Color(0xFFE8B07B),
    );

    // Row 3: Inline TRIP · ODO
    final tripStr = data.tripKm != null
        ? 'TRIP ${data.tripKm!.toStringAsFixed(1)} km'
        : 'TRIP —';
    final odoStr = data.odometerKm != null
        ? 'ODO ${data.odometerKm!.round()} km'
        : 'ODO —';
    _drawLeftText(
      canvas,
      '$tripStr   ·   $odoStr',
      Offset(rLeft, h * 0.592),
      fontSize: (16 * s).clamp(7.0, 19.0),
      color: const Color(0xFFCBD5E1),
      fontWeight: FontWeight.w500,
      maxWidth: rWidth * 1.1,
    );

    // Row 4: Battery SOC slim hairline bar + trailing %
    final soc = ((data.primaryEnergyIsBattery ? motion.energyPercent : null) ??
            data.batteryPercent)
        ?.clamp(0.0, 100.0);
    _drawSlimSocBar(
      canvas,
      Offset(rLeft, h * 0.658),
      rWidth,
      s,
      soc,
      const Color(0xFFF1F5F9),
    );

    // Optional Row 5: concise Chinese health footer when live values exist
    final chips = <String>[];
    final cool = FeatureClusterData.coolantIndicatorLabel(data.coolantIndicator);
    if (cool.isNotEmpty) chips.add('冷却$cool');
    final oil = FeatureClusterData.oilLevelLabel(data.oilLevelStatus);
    if (oil.isNotEmpty) chips.add('机油$oil');
    if (data.engineHoursToService != null) chips.add('保养${data.engineHoursToService}h');
    if (chips.isNotEmpty) {
      _drawLeftText(
        canvas,
        chips.join(' · '),
        Offset(rLeft, h * 0.728),
        fontSize: (13 * s).clamp(6.0, 15.0),
        color: const Color(0xB893E2B8),
        fontWeight: FontWeight.w500,
        maxWidth: rWidth * 1.05,
      );
    }

    if (nightDim) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0x16000000),
      );
    }
  }

  void _drawLeftText(
    Canvas canvas,
    String text,
    Offset pos, {
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.w600,
    double maxWidth = 300,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          color: color,
          fontWeight: fontWeight,
          height: 1.1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, Offset(pos.dx, pos.dy - tp.height / 2));
  }

  void _drawSilkWaveRibbon(
    Canvas canvas,
    Offset center,
    double width,
    double ampMax,
    double phase,
    bool playing,
    Color accent,
  ) {
    final x0 = center.dx - width / 2;
    const steps = 64;
    final configs = [
      (amp: 1.00, freq: 3.1, spd: 1.0, alpha: 0.78, stroke: 1.8, col: const Color(0xFFEBD7B8)),
      (amp: 0.68, freq: 4.3, spd: -1.3, alpha: 0.48, stroke: 1.3, col: accent),
      (amp: 0.44, freq: 2.4, spd: 0.7, alpha: 0.34, stroke: 1.0, col: Colors.white),
    ];
    for (final c in configs) {
      final path = Path();
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = x0 + t * width;
        final env = math.pow(math.sin(t * math.pi), 1.65).toDouble();
        final motionMul = playing ? 1.0 : 0.42;
        final y = center.dy +
            math.sin(t * math.pi * c.freq * 2 + phase * c.spd) *
                ampMax *
                0.5 *
                c.amp *
                env *
                motionMul;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = c.stroke
          ..strokeCap = StrokeCap.round
          ..color = c.col.withValues(alpha: c.alpha),
      );
    }
  }

  void _drawMinimalMediaGlyphs(
    Canvas canvas,
    Offset center,
    double s,
    bool playing,
  ) {
    final fg = Paint()..color = const Color(0xFFE2E8F0);
    final muted = Paint()..color = const Color(0x99CBD5E1);
    final gap = 52 * s;
    // Prev
    final px = center.dx - gap;
    canvas.drawRect(
      Rect.fromCenter(center: Offset(px - 7 * s, center.dy), width: 2.4 * s, height: 15 * s),
      muted,
    );
    canvas.drawPath(
      Path()
        ..moveTo(px + 6 * s, center.dy - 7.5 * s)
        ..lineTo(px - 5 * s, center.dy)
        ..lineTo(px + 6 * s, center.dy + 7.5 * s)
        ..close(),
      muted,
    );
    // Play / Pause
    if (playing) {
      canvas.drawRect(
        Rect.fromCenter(center: Offset(center.dx - 5 * s, center.dy), width: 4.5 * s, height: 18 * s),
        fg,
      );
      canvas.drawRect(
        Rect.fromCenter(center: Offset(center.dx + 5 * s, center.dy), width: 4.5 * s, height: 18 * s),
        fg,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(center.dx - 7 * s, center.dy - 10 * s)
          ..lineTo(center.dx + 10 * s, center.dy)
          ..lineTo(center.dx - 7 * s, center.dy + 10 * s)
          ..close(),
        fg,
      );
    }
    // Next
    final nx = center.dx + gap;
    canvas.drawPath(
      Path()
        ..moveTo(nx - 6 * s, center.dy - 7.5 * s)
        ..lineTo(nx + 5 * s, center.dy)
        ..lineTo(nx - 6 * s, center.dy + 7.5 * s)
        ..close(),
      muted,
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(nx + 7 * s, center.dy), width: 2.4 * s, height: 15 * s),
      muted,
    );
  }

  void _drawSlimGauge(
    Canvas canvas,
    Offset pos,
    double width,
    double s, {
    required String icon,
    required String value,
    required String unit,
    required double ratio,
    required Color color,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$icon  ',
            style: TextStyle(fontSize: (16 * s).clamp(7.0, 18.0), color: const Color(0xCCCBD5E1)),
          ),
          TextSpan(
            text: value,
            style: TextStyle(
              fontSize: (23 * s).clamp(9.0, 27.0),
              color: const Color(0xFFF8FAFC),
              fontWeight: FontWeight.w500,
            ),
          ),
          TextSpan(
            text: '  $unit',
            style: TextStyle(
              fontSize: (13.5 * s).clamp(6.0, 16.0),
              color: const Color(0xFF94A3B8),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: width);
    tp.paint(canvas, Offset(pos.dx, pos.dy - tp.height - 8 * s));

    final trackY = pos.dy + 2 * s;
    final trackH = (4.0 * s).clamp(2.2, 5.0);
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pos.dx, trackY - trackH / 2, width, trackH),
      Radius.circular(trackH / 2),
    );
    canvas.drawRRect(trackRect, Paint()..color = const Color(0x4264748B));
    final fillW = (width * ratio).clamp(0.0, width);
    if (fillW > 2) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(pos.dx, trackY - trackH / 2, fillW, trackH),
          Radius.circular(trackH / 2),
        ),
        Paint()
          ..shader = LinearGradient(
            colors: [color.withValues(alpha: 0.35), color],
          ).createShader(Rect.fromLTWH(pos.dx, trackY, fillW, trackH)),
      );
      // Crisp bright vertical notch marker (GT signature!)
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(pos.dx + fillW, trackY),
            width: (3.2 * s).clamp(1.8, 4.0),
            height: (16 * s).clamp(8.0, 18.0),
          ),
          Radius.circular(2 * s),
        ),
        Paint()..color = Colors.white,
      );
    }
  }

  void _drawSlimSocBar(
    Canvas canvas,
    Offset pos,
    double width,
    double s,
    double? soc,
    Color fillCol,
  ) {
    final labelW = 54 * s;
    final iconW = 24 * s;
    final barX = pos.dx + iconW;
    final barW = (width - iconW - labelW).clamp(40.0, width);
    _drawLeftText(
      canvas,
      '⚡',
      Offset(pos.dx, pos.dy),
      fontSize: (17 * s).clamp(7.5, 20.0),
      color: const Color(0xCCCBD5E1),
      maxWidth: iconW,
    );
    final trackH = (4.0 * s).clamp(2.2, 5.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(barX, pos.dy - trackH / 2, barW, trackH),
        Radius.circular(trackH / 2),
      ),
      Paint()..color = const Color(0x4264748B),
    );
    if (soc != null) {
      final fillW = (barW * (soc / 100.0)).clamp(0.0, barW);
      if (fillW > 2) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(barX, pos.dy - trackH / 2, fillW, trackH),
            Radius.circular(trackH / 2),
          ),
          Paint()
            ..shader = LinearGradient(
              colors: [fillCol.withValues(alpha: 0.28), fillCol],
            ).createShader(Rect.fromLTWH(barX, pos.dy, fillW, trackH)),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(barX + fillW, pos.dy),
              width: (3.2 * s).clamp(1.8, 4.0),
              height: (16 * s).clamp(8.0, 18.0),
            ),
            Radius.circular(2 * s),
          ),
          Paint()..color = Colors.white,
        );
      }
    }
    _drawLeftText(
      canvas,
      soc != null ? '${soc.round()}%' : '—',
      Offset(barX + barW + 12 * s, pos.dy),
      fontSize: (18 * s).clamp(7.5, 21.0),
      color: const Color(0xFFF8FAFC),
      fontWeight: FontWeight.w500,
      maxWidth: labelW,
    );
  }

  @override
  bool shouldRepaint(covariant _MinimalGtPainter old) =>
      old.config != config ||
      old.data != data ||
      old.motion != motion ||
      old.palette != palette ||
      old.nightDim != nightDim ||
      old.previewMode != previewMode ||
      old.hasNavBackdrop != hasNavBackdrop ||
      old.hasRealSpectrum != hasRealSpectrum;
}
