import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../model/appearance.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'border_beam.dart';

/// Draws playback progress behind the dock music controls.
///
/// Supports all 6 selectable dock progress styles:
/// - `'prismWave'` (A): vertical water wave + wandering incident beam + spectral dispersion
/// - `'meniscusLens'` (B, default for Liquid Glass): convex meniscus + Fresnel rim + sheen
/// - `'causticSilk'` (C): calm wave front + drifting silk caustic ribbons
/// - `'crystalBevel'` (D): chamfered crystal bevel + sculpted vertical light-pipe blade
/// - `'fluid'` (default for Nocturne): additive FBM smoke fluid (`fluid_progress.frag`)
/// - `'gradient'` (default for Classic): clean gradient fill + breathing hairline blade
///
/// Styles A/B/C/D run via a single-pass `FragmentShader` (`liquid_glass_progress.frag`)
/// driven by [DecorationClock.shared] at 30 Hz (10 Hz in low-power mode).
class DockMusicProgressBackground extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool enabled;

  /// Legacy flag kept for backwards compatibility when [progressStyle] is omitted/auto.
  final bool fluid;

  /// Effective progress style (`'prismWave'`, `'meniscusLens'`, `'causticSilk'`,
  /// `'crystalBevel'`, `'fluid'`, `'gradient'`, or `'auto'`/`null`).
  final String? progressStyle;

  /// Whether [progressStyle] was explicitly chosen by the user (`true`) rather than
  /// resolved implicitly via theme defaults (`false`).
  final bool explicitStyle;

  /// Renders a self-contained dynamic sample animation regardless of active media,
  /// used ONLY for the active style preview in Settings.
  final bool previewMode;

  /// Test hook matching [DynamicWallpaper.animateInWidgetTests] so Settings tests
  /// calling `pumpAndSettle()` are never blocked by continuous preview ticks.
  @visibleForTesting
  static bool animatePreviewInWidgetTests = false;

  final Widget child;
  const DockMusicProgressBackground({
    super.key,
    required this.media,
    required this.enabled,
    this.fluid = true,
    this.progressStyle,
    this.explicitStyle = false,
    this.previewMode = false,
    required this.child,
  });

  @override
  State<DockMusicProgressBackground> createState() =>
      _DockMusicProgressBackgroundState();
}

class _DockMusicProgressBackgroundState
    extends State<DockMusicProgressBackground> with WidgetsBindingObserver {
  static const _fluidAsset = 'assets/shaders/fluid_progress.frag';
  static const _liquidAsset = 'assets/shaders/liquid_glass_progress.frag';

  static ui.FragmentProgram? _cachedFluidProgram;
  static ui.FragmentProgram? _cachedLiquidProgram;

  final _drive = _FluidDrive();
  final _liquidDrive = _LiquidGlassDrive();
  final _gradientDrive = _GradientProgressDrive();

  ui.FragmentShader? _fluidShader;
  ui.FragmentShader? _liquidShader;
  bool _fluidShaderRequested = false;
  bool _liquidShaderRequested = false;
  bool _tickerEnabled = false;
  bool _resumed = true;
  bool _reduceMotion = false;
  SurfaceStyle? _style;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _resumed = life == null || life == AppLifecycleState.resumed;
    _ingestMedia();
    _updateTarget();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    _resumed = resumed;
    _syncAnimation();
  }

  static bool _isLiquidShaderStyle(String id) => switch (id) {
        'prismWave' || 'meniscusLens' || 'causticSilk' || 'crystalBevel' =>
          true,
        _ => false,
      };

  static double _liquidStyleIndex(String id) => switch (id) {
        'prismWave' => 0.0,
        'causticSilk' => 2.0,
        'crystalBevel' => 3.0,
        _ => 1.0, // 'meniscusLens'
      };

  String _resolvedStyleFor(SurfaceStyle style) {
    final chosen = widget.progressStyle;
    if (chosen != null && chosen != 'auto') {
      if (chosen == 'fluid' && !widget.explicitStyle && !style.dark) {
        return 'gradient';
      }
      return chosen;
    }
    if (style.liquidGlass) return 'meniscusLens';
    if (style.nocturne) {
      return (widget.fluid && style.dark) ? 'fluid' : 'gradient';
    }
    return 'gradient';
  }

  void _loadIfNeeded() {
    if (!widget.enabled) return;
    final style = _style;
    if (style == null) return;
    final resolved = _resolvedStyleFor(style);
    if (_isLiquidShaderStyle(resolved) && !_liquidShaderRequested) {
      _liquidShaderRequested = true;
      final cached = _cachedLiquidProgram;
      if (cached != null) {
        _liquidShader = cached.fragmentShader();
      } else {
        _loadProgram(
          asset: _liquidAsset,
          onCompiled: (p) => _cachedLiquidProgram = p,
          onReady: (shader) {
            _liquidShader?.dispose();
            _liquidShader = shader;
          },
        );
      }
    }
    if (resolved == 'fluid' && !_fluidShaderRequested) {
      _fluidShaderRequested = true;
      final cached = _cachedFluidProgram;
      if (cached != null) {
        _fluidShader = cached.fragmentShader();
      } else {
        _loadProgram(
          asset: _fluidAsset,
          onCompiled: (p) => _cachedFluidProgram = p,
          onReady: (shader) {
            _fluidShader?.dispose();
            _fluidShader = shader;
          },
        );
      }
    }
  }

  Future<void> _loadProgram({
    required String asset,
    required void Function(ui.FragmentProgram program) onCompiled,
    required void Function(ui.FragmentShader shader) onReady,
  }) async {
    final program = await _compile(asset);
    if (program == null) return;
    onCompiled(program);
    if (!mounted) return;
    final shader = program.fragmentShader();
    setState(() => onReady(shader));
    _syncAnimation();
    _reportMode();
  }

  static Future<ui.FragmentProgram?> _compile(String asset) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await ui.FragmentProgram.fromAsset(asset);
      } catch (error) {
        debugPrint('UniDock shader=$asset failed attempt=${attempt + 1} '
            'error=$error');
        if (attempt == 1) return null;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
    }
    return null;
  }

  @override
  void reassemble() {
    super.reassemble();
    _fluidShader?.dispose();
    _liquidShader?.dispose();
    _fluidShader = null;
    _liquidShader = null;
    _fluidShaderRequested = false;
    _liquidShaderRequested = false;
    _cachedFluidProgram = null;
    _cachedLiquidProgram = null;
    _loadIfNeeded();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _style = SurfaceStyle.of(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _loadIfNeeded();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(DockMusicProgressBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ingestMedia();
    _updateTarget();
    _loadIfNeeded();
    _syncAnimation();
  }

  // ---- 播放进度：本地锚点 ----
  // 原生两条链路的字段不一样：
  //  · 桌面（MediaAdapter）：positionMs + durationMs + positionKnown + sampledAtMs
  //  · 全局底栏（GlobalDockService 白名单）：只转发 positionMs + durationMs
  // 旧实现要求 positionKnown == true，全局底栏下永远判「未知」，进度条就死死
  // 贴在最左边不动（用户实测）。改为：只要有 durationMs 就认为可算进度；
  // 采样时刻优先用 sampledAtMs，没有就用「收到这次推送的时刻」当锚点，
  // 两次推送之间按 playing 线性外推——播放中每帧都在走，暂停时停住。
  int _posMs = 0, _durMs = 0, _anchorMs = 0;
  bool _playing = false;
  bool _hasPosition = false;

  void _ingestMedia() {
    final m = widget.media;
    final pos = (m['positionMs'] as num?)?.toInt() ?? -1;
    final dur = (m['durationMs'] as num?)?.toInt() ?? 0;
    final sampled = (m['sampledAtMs'] as num?)?.toInt() ?? 0;
    final playing = m['playing'] == true;
    _hasPosition = dur > 0 && pos >= 0;
    if (playing && dur > 0 && pos >= 0) {
      // 位置或时长变了才重锚，否则保留原锚点继续外推。
      if (pos != _posMs || dur != _durMs || !_playing) {
        _posMs = pos;
        _durMs = dur;
        _anchorMs =
            sampled > 0 ? sampled : DateTime.now().millisecondsSinceEpoch;
      }
      _playing = true;
    } else {
      _playing = false;
      if (dur > 0) _durMs = dur;
      if (pos >= 0) _posMs = pos;
    }
  }

  /// 当前进度 0..1；暂停时停在最后一次已知位置。
  double get _progress {
    if (_durMs <= 0) return 0;
    final elapsed = _playing && _anchorMs > 0
        ? (DateTime.now().millisecondsSinceEpoch - _anchorMs).clamp(0, _durMs)
        : 0;
    return ((_posMs + elapsed) / _durMs).clamp(0.0, 1.0);
  }

  bool get _holdTickerInWidgetTest =>
      widget.previewMode &&
      !DockMusicProgressBackground.animatePreviewInWidgetTests &&
      WidgetsBinding.instance.runtimeType
          .toString()
          .contains('TestWidgetsFlutterBinding');

  String get _effectiveStyle =>
      _style == null ? 'gradient' : _resolvedStyleFor(_style!);

  bool get _isLiquidStyle => _isLiquidShaderStyle(_effectiveStyle);
  bool get _isFluidStyle => _effectiveStyle == 'fluid';

  bool get _active =>
      widget.enabled &&
      _tickerEnabled &&
      _resumed &&
      (widget.previewMode ? !_holdTickerInWidgetTest : _playing);

  static const double _previewCycleSeconds = 12.0;
  double _previewTime = 0.0;

  double get _currentProgress {
    if (widget.previewMode) {
      if (_holdTickerInWidgetTest) return 0.58;
      return (_previewTime % _previewCycleSeconds) / _previewCycleSeconds;
    }
    return _progress;
  }

  bool get _hasEffectivePosition => widget.previewMode || _hasPosition;

  double get _liquidPosition {
    if (!_hasEffectivePosition) return 0;
    if (!widget.previewMode && _reduceMotion) {
      return (_posMs / _durMs).clamp(0.0, 1.0);
    }
    return _currentProgress;
  }

  void _syncAnimation() {
    if (_isLiquidStyle) {
      final running = _active &&
          _hasEffectivePosition &&
          !_reduceMotion &&
          _liquidDrive.progress < 1;
      _liquidDrive.setProgress(_liquidPosition,
          resetPhase: _reduceMotion, notify: !running);
      _setClock(running);
    } else if (_isFluidStyle && _fluidShader != null) {
      final running = _active && !_reduceMotion;
      if (!running) {
        _drive.current = _currentProgress;
        _drive.target = _currentProgress;
        _drive.bump();
      }
      _setClock(running);
    } else {
      final running = _active && !_reduceMotion;
      _gradientDrive.sync(
        progress: _currentProgress,
        animate: running,
        notify: !running,
      );
      _setClock(running);
    }
  }

  void _updateTarget() => _drive.target = _currentProgress;

  bool _clockDriven = false;

  DecorationRate get _rate =>
      (_style?.lowPower ?? false) ? DecorationRate.calm : DecorationRate.full;

  void _setClock(bool on) {
    if (on == _clockDriven) {
      if (on) DecorationClock.shared.setRate(_onClock, _rate);
      return;
    }
    _clockDriven = on;
    if (on) {
      DecorationClock.shared.add(_onClock, rate: _rate);
    } else {
      DecorationClock.shared.remove(_onClock);
    }
  }

  late final void Function(Duration played, Duration dt) _onClock =
      (played, dt) {
    final step = (dt.inMicroseconds / 1e6).clamp(0.0, .15);
    final double prevPreview = widget.previewMode ? _currentProgress : 0.0;
    if (widget.previewMode) {
      _previewTime += step;
    }
    if (_isLiquidStyle) {
      final progress = _liquidPosition;
      _liquidDrive.advance(progress, step);
      if (!widget.previewMode && progress >= 1) _syncAnimation();
    } else if (_isFluidStyle && _fluidShader != null) {
      if (widget.previewMode) {
        final next = _currentProgress;
        _drive.current = next;
        _drive.target = next;
        if (next < prevPreview) {
          // 预览从 100% 回到 0% 重新开始时重置追尾位置，避免拖尾从右向左倒退。
          _drive.echo1 = next;
          _drive.echo2 = next;
          _drive.velocity = 0;
          _drive.impulse = 0;
        }
      } else {
        _updateTarget();
      }
      _drive.time += step;
      _drive.step(step);
      _drive.bump();
    } else {
      _gradientDrive.advance(_currentProgress, step);
    }
  };

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setClock(false);
    _drive.dispose();
    _liquidDrive.dispose();
    _gradientDrive.dispose();
    _fluidShader?.dispose();
    _liquidShader?.dispose();
    super.dispose();
  }

  /// 一行诊断：实车上「到底走的哪一条、被哪道门挡住」看这个就够。
  String _lastMode = '';
  void _reportMode() {
    final dark = _style?.dark ?? true;
    final resolved = _effectiveStyle;
    final mode = '$resolved|${widget.enabled}|${widget.explicitStyle}|'
        '${_style?.nocturne}|${_style?.liquidGlass}|${_style?.lowPower}|$dark|'
        'liquid=${_liquidShader != null}|fluid=${_fluidShader != null}|$_playing';
    if (mode == _lastMode) return;
    _lastMode = mode;
    debugPrint('UniDock progress=$resolved '
        'enabled=${widget.enabled} explicit=${widget.explicitStyle} '
        'nocturne=${_style?.nocturne} liquidGlass=${_style?.liquidGlass} '
        'lowPower=${_style?.lowPower} '
        'beat=${_style?.lowPower == true ? '10hz' : '30hz'} '
        'dark=$dark liquidShader=${_liquidShader != null} '
        'fluidShader=${_fluidShader != null} playing=$_playing '
        'dur=$_durMs pos=$_posMs progress=${_currentProgress.toStringAsFixed(3)}');
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final style = SurfaceStyle.of(context);
    final resolved = _resolvedStyleFor(style);
    _reportMode();
    final CustomPainter painter;
    if (_isLiquidShaderStyle(resolved)) {
      final shader = _liquidShader;
      painter = shader != null
          ? _LiquidGlassShaderPainter(
              shader: shader,
              style: style,
              drive: _liquidDrive,
              styleIndex: _liquidStyleIndex(resolved),
            )
          : _LiquidGlassFallbackPainter(style: style, drive: _liquidDrive);
    } else if (resolved == 'fluid' && _fluidShader != null) {
      painter = _FluidPainter(
          shader: _fluidShader!, drive: _drive, radius: style.controlRadius);
    } else {
      painter = _DockMusicProgressPainter(
        style: style,
        drive: _gradientDrive,
      );
    }
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(
          child: IgnorePointer(
              child: RepaintBoundary(
                  child: CustomPaint(
                      key: const ValueKey('dock-music-progress'),
                      painter: painter)))),
      widget.child,
    ]);
  }
}

class _GradientProgressDrive extends ChangeNotifier {
  double progress = 0;
  double glow = 0;
  bool animate = false;

  void sync({
    required double progress,
    required bool animate,
    bool notify = true,
  }) {
    final nextProgress = progress.clamp(0.0, 1.0);
    final nextGlow = animate ? glow : 0.0;
    if ((this.progress - nextProgress).abs() < 0.0001 &&
        this.animate == animate &&
        (glow - nextGlow).abs() < 0.0001) {
      return;
    }
    this.progress = nextProgress;
    this.animate = animate;
    glow = nextGlow;
    if (notify) notifyListeners();
  }

  void advance(double progress, double dt) {
    this.progress = progress.clamp(0.0, 1.0);
    animate = true;
    glow = (glow + dt / 2.1) % 1.0;
    notifyListeners();
  }
}

class _LiquidGlassDrive extends ChangeNotifier {
  final math.Random _rng = math.Random();
  double progress = 0;
  double phase = 0;
  double time = 0;

  // Wandering incident light beam + random prismatic scatter state.
  double beamY = .42;
  double _beamVel = 0;
  double _targetBeamY = .68;
  double beamTilt = -.08;
  double _targetTilt = .14;
  double _retargetTimer = 1.1;
  double prismHueOffset = .15;
  double _targetHueOffset = .48;
  double scatterPulse = .85;
  double _targetPulse = 1.0;
  final List<double> raySeeds = [.12, .37, .61, .83, .29, .71, .49];

  void setProgress(double value,
      {bool resetPhase = false, bool notify = true}) {
    final next = value.clamp(0.0, 1.0);
    if (resetPhase) {
      phase = 0;
      time = 0;
      beamY = .45;
      _beamVel = 0;
    }
    if ((progress - next).abs() < .00001 && !resetPhase) return;
    progress = next;
    if (notify) notifyListeners();
  }

  void advance(double value, double dt) {
    progress = value.clamp(0.0, 1.0);
    time += dt;
    phase = (phase + dt / 5.2) % 1;

    // Pick new random vertical beam destinations, incident angles & spectral
    // dispersion offsets so the light beam wanders organically up and down.
    _retargetTimer -= dt;
    if (_retargetTimer <= 0) {
      _retargetTimer = .65 + _rng.nextDouble() * 1.45;
      _targetBeamY = .14 + _rng.nextDouble() * .72;
      _targetTilt = (_rng.nextDouble() - .5) * .48;
      _targetHueOffset = prismHueOffset + .18 + _rng.nextDouble() * .55;
      _targetPulse = .72 + _rng.nextDouble() * .38;
      for (var i = 0; i < raySeeds.length; i++) {
        raySeeds[i] = (raySeeds[i] + .15 + _rng.nextDouble() * .45) % 1.0;
      }
    }

    // Critically-damped spring makes random vertical motion silky-smooth.
    const stiffness = 11.5, damping = 5.4;
    _beamVel += (_targetBeamY - beamY) * stiffness * dt;
    _beamVel *= math.exp(-damping * dt);
    beamY = (beamY + _beamVel * dt).clamp(.10, .90);

    final ease = 1 - math.exp(-3.6 * dt);
    beamTilt += (_targetTilt - beamTilt) * ease;
    prismHueOffset = (prismHueOffset + (_targetHueOffset - prismHueOffset) * ease) % 1.0;
    scatterPulse += (_targetPulse - scatterPulse) * ease;

    notifyListeners();
  }
}

class _LiquidGlassShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final SurfaceStyle style;
  final _LiquidGlassDrive drive;
  final double styleIndex;
  final Paint _paint = Paint();

  _LiquidGlassShaderPainter({
    required this.shader,
    required this.style,
    required this.drive,
    required this.styleIndex,
  }) : super(repaint: drive);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || drive.progress <= 0.001) return;
    final accent = style.accent;
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, styleIndex)
      ..setFloat(3, drive.time)
      ..setFloat(4, drive.progress.clamp(0.0, 1.0))
      ..setFloat(5, drive.beamY)
      ..setFloat(6, drive.beamTilt)
      ..setFloat(7, drive.prismHueOffset)
      ..setFloat(8, drive.scatterPulse)
      ..setFloat(9, style.dark ? 1.0 : 0.0)
      ..setFloat(10, accent.r)
      ..setFloat(11, accent.g)
      ..setFloat(12, accent.b);

    _paint.shader = shader;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(style.controlRadius)));
    canvas.drawRect(Offset.zero & size, _paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassShaderPainter old) =>
      old.shader != shader ||
      old.style != style ||
      old.drive != drive ||
      old.styleIndex != styleIndex;
}

class _LiquidGlassFallbackPainter extends CustomPainter {
  final SurfaceStyle style;
  final _LiquidGlassDrive drive;
  final Paint _paint = Paint();

  _LiquidGlassFallbackPainter({
    required this.style,
    required this.drive,
  }) : super(repaint: drive);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || drive.progress <= 0.001) return;
    final fillW = drive.progress.clamp(0.0, 1.0) * size.width;
    if (fillW < 1) return;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(style.controlRadius)));
    final bright = Color.lerp(style.accent, Colors.white, .28)!;
    _paint.shader = ui.Gradient.linear(Offset.zero, Offset(fillW, 0), [
      style.accent.withValues(alpha: style.dark ? .08 : .06),
      bright.withValues(alpha: style.dark ? .26 : .22),
    ]);
    canvas.drawRect(Rect.fromLTWH(0, 0, fillW, size.height), _paint);
    _paint
      ..shader = null
      ..color = Color.lerp(bright, Colors.white, .62)!
          .withValues(alpha: style.dark ? .68 : .78);
    canvas.drawRect(Rect.fromLTWH(fillW - 1.5, 0, 2.0, size.height), _paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassFallbackPainter old) =>
      old.style != style || old.drive != drive;
}

/// Spring + echo state, ported 1:1 from the web reference.
class _FluidDrive extends ChangeNotifier {
  double current = 0, target = 0, velocity = 0, impulse = 0;
  double echo1 = 0, echo2 = 0;
  double time = 0;

  /// 0 when nothing is chasing, 1 when the edge is snapping to a new position.
  double get echoAct {
    final v = ((current - echo1).abs() + (echo1 - echo2).abs()) * 18;
    return v.clamp(0.0, 1.0);
  }

  void step(double dt) {
    const stiffness = 26.0, damping = 9.5;
    velocity += (target - current) * stiffness * dt;
    velocity *= math.exp(-damping * dt);
    final next = current + velocity * dt;
    if ((next <= 0 && velocity < 0) || (next >= 1 && velocity > 0)) {
      velocity = 0;
    }
    current = next.clamp(0.0, 1.0);

    final delta = (target - current).abs();
    impulse += (delta * 2.2 - impulse) * math.min(1.0, dt * 5.2);

    echo1 += (current - echo1) * (1 - math.exp(-18 * dt));
    echo2 += (echo1 - echo2) * (1 - math.exp(-18 * .58 * dt));

    if (delta < .0004 && velocity.abs() < .0004) {
      current = target;
      velocity = 0;
      impulse = 0;
    }
  }

  /// 供外部 tick 推进后触发重绘。notifyListeners 是 protected，
  /// 不能在类外直接调，所以在这里包一层。
  void bump() => notifyListeners();
}

class _FluidPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final _FluidDrive drive;
  final double radius;

  _FluidPainter({
    required this.shader,
    required this.drive,
    required this.radius,
  }) : super(repaint: drive);

  // 薄荷深渊：接全局主色 #3BE2C0，同色系五段阶梯。
  // 明度节奏沿用原版蓝紫（深靛→紫→蓝→浅蓝→近白），只把色相整体转到 165° 左右，
  // 所以刀口亮度和烟雾层次都不变，纯粹换色。
  static const _seed = 2.54;

  /// 右端基色 = 底栏外壳合成后的颜色（95% 半透 `#1A1E20→#0E1012` 叠壁纸，
  /// 取音乐块中位约 `#14171A`）。
  ///
  /// **不能直接把目标色填进来。** shader 尾部还有两道处理：
  /// `color = color/(1+color*0.14)` 再 `pow(color, 0.94)` —— 后者对暗部是
  /// 明显提亮（0.058 → 0.068，+18%）。上一版把目标色 `#15191B` 原样填进去，
  /// 出来实际是 `≈#181B1E`，比外壳亮一档，所以「还是接不上」。
  ///
  /// 这里填的是反推值：先按 `m = y/(1-0.14y)`、`y = t^(1/0.94)` 把目标
  /// `#14171A` 还原到混色前的量，再按 rightMask 0.92 的权重除掉。
  /// 之前的 `#0F1A18` 则是纯墨绿（g-b 高、r 低），色相上就和中性灰的外壳
  /// 不在一条线上，光调亮度永远对不上。
  static const _darkRight = [.0706, .0784, .0902]; // #121517 对齐外壳合成色
  static const _darkLeft = [.032, .075, .069]; // #081311
  static const _c0 = [.039, .180, .161]; // #0A2E29 拖尾最深
  static const _c1 = [.071, .412, .353]; // #12695A 深青
  static const _c2 = [.133, .702, .608]; // #22B39B 青绿
  static const _c3 = [.231, .886, .753]; // #3BE2C0 全局主色
  static const _c4 = [.890, 1.000, .973]; // #E3FFF8 亮芯

  /// 原版画布 940×238 的宽高比。
  static const _origAspect = 940 / 238;

  /// 边缘摆动幅度系数 —— HTML 版 EDGE_AMP。
  static const _edgeAmp = 1.38;

  /// 刀口收细系数 —— HTML 版 BLADE_K。
  static const _bladeK = 1.60;

  double _fitAmp(Size size) {
    final flat = (size.width / size.height) / _origAspect;
    if (flat <= 1) return _edgeAmp;
    return _edgeAmp / flat;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);

    f(size.width);
    f(size.height);
    f(drive.time);
    f(drive.current);
    f(_seed);
    f(drive.velocity);
    f(drive.impulse);
    f(drive.echo1);
    f(drive.echo2);
    f(drive.echoAct);
    f(_fitAmp(size));
    f(_bladeK);
    for (final c in const [
      _darkRight,
      _darkLeft,
      _c0,
      _c1,
      _c2,
      _c3,
      _c4,
    ]) {
      f(c[0]);
      f(c[1]);
      f(c[2]);
    }

    canvas.save();
    canvas.clipRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FluidPainter old) =>
      old.shader != shader || old.radius != radius || old.drive != drive;
}

class _DockMusicProgressPainter extends CustomPainter {
  final SurfaceStyle style;
  final _GradientProgressDrive drive;
  final Paint _paint = Paint();

  _DockMusicProgressPainter({
    required this.style,
    required this.drive,
  }) : super(repaint: drive);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final progress = drive.progress;
    if (progress <= 0) return;
    final dividerX = progress.clamp(0.0, 1.0) * size.width;
    if (dividerX < 1) return;

    final accent = style.accent;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(style.controlRadius)));

    _paint
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(Offset.zero, Offset(dividerX, 0), [
        accent.withValues(alpha: .05),
        accent.withValues(alpha: .18),
      ]);
    canvas.drawRect(Rect.fromLTWH(0, 0, dividerX, size.height), _paint);

    final available = math.min(dividerX, Design.px(140));
    final spread = .50 + .50 * math.sin(math.pi * drive.glow);
    final glowWidth = available * (.52 + .48 * spread);
    final glowLeft = math.max(0.0, dividerX - glowWidth);
    final strength = available / Design.px(140);
    _paint.shader = ui.Gradient.linear(
        Offset(glowLeft, 0), Offset(dividerX, 0), [
      accent.withValues(alpha: 0),
      accent.withValues(alpha: .34 * spread * strength),
    ]);
    canvas.drawRect(
        Rect.fromLTWH(glowLeft, 0, dividerX - glowLeft, size.height),
        _paint);

    final blade = _bladeColor;
    final lineHeight = size.height * .72;
    final lineTop = (size.height - lineHeight) / 2;
    final alpha = drive.animate ? .92 : .70;
    _paint
      ..shader = null
      ..color = blade.withValues(alpha: alpha * .17);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(dividerX - 4, lineTop, 8, lineHeight),
            const Radius.circular(4)),
        _paint);
    _paint.color = blade.withValues(alpha: alpha);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(dividerX - 1, lineTop, 2, lineHeight),
            const Radius.circular(1)),
        _paint);
    canvas.restore();
  }

  Color get _bladeColor => Color.lerp(style.accent, Colors.white, .22)!;

  @override
  bool shouldRepaint(covariant _DockMusicProgressPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.drive != drive;
}

/// Live animated preview capsule displaying ONLY the currently selected dock
/// progress style (`progressStyle`). Used in Settings to avoid instantiating
/// multiple concurrent shader previews at once.
class DockMusicProgressPreview extends StatelessWidget {
  final String progressStyle;
  final String? badgeLabel;
  const DockMusicProgressPreview({
    super.key,
    required this.progressStyle,
    this.badgeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final radius = BorderRadius.circular(Design.dz(14));
    final isFluid = progressStyle == 'fluid';
    final bgColor = isFluid
        ? const Color(0xFF121517)
        : (s.dark
            ? Colors.white.withValues(alpha: .06)
            : Colors.white.withValues(alpha: .65));
    final borderColor = isFluid
        ? Colors.white.withValues(alpha: .14)
        : (s.liquidGlass
            ? Colors.white.withValues(alpha: s.dark ? .22 : .72)
            : s.edge.withValues(alpha: .75));
    final textColor = isFluid ? Colors.white : s.text;
    final subColor =
        isFluid ? Colors.white.withValues(alpha: .62) : s.muted;

    return Container(
      key: const ValueKey('dock-music-progress-preview'),
      height: Design.dz(46),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: DockMusicProgressBackground(
        enabled: true,
        progressStyle: progressStyle,
        explicitStyle: true,
        previewMode: true,
        media: const {'playing': true, 'positionMs': 142000, 'durationMs': 245000},
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: Design.dz(12)),
          child: Row(
            children: [
              Container(
                width: Design.dz(26),
                height: Design.dz(26),
                decoration: BoxDecoration(
                  color: s.accent.withValues(alpha: .22),
                  borderRadius: BorderRadius.circular(Design.dz(7)),
                ),
                child: Icon(
                  Icons.music_note_rounded,
                  size: Design.dz(15),
                  color: isFluid ? const Color(0xFF3BE2C0) : s.accent,
                ),
              ),
              SizedBox(width: Design.dz(10)),
              Expanded(
                child: Text(
                  Appearance.dockMusicProgressStyleLabel(progressStyle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Design.dz(13.5),
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
              if (badgeLabel != null)
                Text(
                  badgeLabel!,
                  style: TextStyle(
                    fontSize: Design.dz(11.5),
                    color: subColor,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
