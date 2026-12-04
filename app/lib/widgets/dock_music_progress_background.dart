import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';

/// Draws playback progress behind the dock music controls.
///
/// Liquid Glass uses a full-height translucent lens with a refractive front.
///
/// 打开 [fluid] 时走 `assets/shaders/fluid_progress.frag`：原版 WebGL 蓝紫流体
/// 的直译（三层刀口 + domain-warp 烟雾 + gamma 0.94 + 暗角），边缘带弹簧与
/// echo 拖影。关掉（或 shader 加载不出来）就是原来那条纯渐变发光。
///
/// 每帧成本 = 一次覆盖胶囊的 shader 绘制，没有回读、没有逐帧上传位图。
class DockMusicProgressBackground extends StatefulWidget {
  final Map<String, dynamic> media;
  final bool enabled;

  /// 走 shader 那条「烟雾流体」；关掉回落到纯渐变发光。
  /// 以前这是跟着皮肤走的（只有暗夜），现在由设置页那颗开关决定。
  final bool fluid;
  final Widget child;
  const DockMusicProgressBackground({
    super.key,
    required this.media,
    required this.enabled,
    this.fluid = true,
    required this.child,
  });

  @override
  State<DockMusicProgressBackground> createState() =>
      _DockMusicProgressBackgroundState();
}

class _DockMusicProgressBackgroundState
    extends State<DockMusicProgressBackground> with TickerProviderStateMixin {
  static const _asset = 'assets/shaders/fluid_progress.frag';

  late final AnimationController _glow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2100));
  final _drive = _FluidDrive();
  final _liquidDrive = _LiquidGlassDrive();
  Ticker? _ticker;

  /// 着色器建一次就复用。
  ///
  /// 以前在 paint() 里每帧 `program.fragmentShader()`：播放时 60 次/秒新建一个
  /// shader 对象，Impeller 下每次都要重新绑 uniform buffer。着色器本身没变，
  /// 重建纯属浪费。
  ui.FragmentShader? _shader;
  bool _shaderRequested = false;
  Duration _last = Duration.zero;
  bool _tickerEnabled = false;
  bool _reduceMotion = false;
  SurfaceStyle? _style;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _ingestMedia();
    _updateTarget();
  }

  void _loadIfNeeded() {
    if (_shaderRequested ||
        !widget.enabled ||
        !widget.fluid ||
        _style?.nocturne != true ||
        _style?.dark != true) return;
    _shaderRequested = true;
    _load();
  }

  Future<void> _load() async {
    final built = await _build(_asset);
    if (!mounted) {
      built?.dispose();
      return;
    }
    setState(() => _shader = built);
    _syncAnimation();
    _reportMode();
  }

  /// 编不出来（老驱动 / 资源缺失）就回落细渐变，不能把异步异常抛进 zone。
  /// 失败重试一次：首帧前后引擎还在预热，偶发一次 stderr 不值得永久关掉装饰。
  Future<ui.FragmentShader?> _build(String asset) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final program = await ui.FragmentProgram.fromAsset(asset);
        return program.fragmentShader();
      } catch (error) {
        debugPrint('UniDock fluid shader=$asset failed attempt=${attempt + 1} '
            'error=$error');
        if (attempt == 1) return null;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return null;
      }
    }
    return null;
  }

  /// 热更新（hot reload）会把已持有的 FragmentShader 句柄弄失效，paint 里
  /// `setFloat` 会拿到 null 抛 `type 'Null' is not a subtype of type
  /// 'FragmentShader'`，底栏进度条直接不画。这里重新从 asset 取一份，
  /// 让带 shader 的组件也能热更新，不必整轮重启。
  @override
  void reassemble() {
    super.reassemble();
    _shader?.dispose();
    _shader = null;
    _shaderRequested = false;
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

  /// 流体只在**暗夜深色**下生效，而且只有一份 shader（`fluid_progress.frag`）。
  ///
  /// 深色版是「加法发光」+ 墨绿底，只能在近黑底上成立；浅色底栏是 55% 白的
  /// 玻璃，那层墨绿铺上去就是一块脏色（用户 2026-11-19：「浅色模式下明显
  /// 不好看，看上去很脏」）。浅色试过单写一份 over 合成的 shader、也试过「只让
  /// 刀口走 shader」，用户最后定的都是回到原来的进度条 ——「浅色下就还是用原来
  /// 的进度条，相当于关闭了烟雾流动」，只保留刀口颜色跟主题色走。所以浅色那份
  /// shader 与配套的 HSL 旋转调色板已于同日删除，浅色走
  /// [_DockMusicProgressPainter]。
  ///
  /// **不再跟着帧预算降级走**（2026-11-13 实车反馈）：这一档是用户在设置里显式
  /// 打开的，`AdaptiveQuality` 一降级就把它悄悄换成细渐变，用户看到的就是
  /// 「开关怎么拨都是老进度条」。而且它只是覆盖底栏那一条胶囊（一次绘制、一层
  /// 4 octave fbm），和降级要保的「1600 宽实时高斯」不是一个量级；真机上也量不出
  /// 差异。降级仍然管实时模糊（`SurfaceStyle.liveBlur` 与阴影），那一层才是贵的。
  bool get _fluid =>
      widget.fluid &&
      _style?.nocturne == true &&
      (_style?.dark ?? true) &&
      _shader != null &&
      widget.enabled;

  bool get _active => widget.enabled && _tickerEnabled && _playing;
  bool get _liquid => _style?.liquidGlass == true;

  double get _liquidPosition {
    if (!_hasPosition) return 0;
    if (_reduceMotion) return (_posMs / _durMs).clamp(0.0, 1.0);
    return _progress;
  }

  void _syncAnimation() {
    final t = _ticker;
    if (t == null) return;
    if (_liquid) {
      _glow.stop();
      _liquidDrive.setProgress(_liquidPosition, resetPhase: _reduceMotion);
      if (_active &&
          _hasPosition &&
          !_reduceMotion &&
          _liquidDrive.progress < 1) {
        if (!t.isActive) {
          _last = Duration.zero;
          t.start();
        }
      } else if (t.isActive) {
        t.stop();
      }
    } else if (_fluid && _active) {
      if (!t.isActive) {
        _last = Duration.zero;
        t.start();
      }
      _glow.stop();
    } else if (_active && !(_style?.lowPower ?? false)) {
      if (t.isActive) t.stop();
      if (!_glow.isAnimating) _glow.repeat();
    } else {
      if (t.isActive) t.stop();
      _glow.stop();
      _glow.value = 0;
    }
  }

  void _updateTarget() => _drive.target = _progress;

  void _onTick(Duration elapsed) {
    if (_liquid) {
      final interval = _style!.lowPower ? 100000 : 16666;
      if ((elapsed - _last).inMicroseconds < interval) return;
      final dt = _last == Duration.zero
          ? interval / 1e6
          : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, .08);
      _last = elapsed;
      final progress = _liquidPosition;
      _liquidDrive.advance(progress, dt);
      if (progress >= 1) _ticker!.stop();
      return;
    }
    final dt = _last == Duration.zero
        ? 1 / 60
        : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    _updateTarget();
    _drive.time += dt;
    _drive.step(dt);
    _drive.bump();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _drive.dispose();
    _liquidDrive.dispose();
    _shader?.dispose();
    _glow.dispose();
    super.dispose();
  }

  /// 一行诊断：实车上「到底走的哪一条、被哪道门挡住」看这个就够。
  ///
  /// 只在**状态组合**变化时打，不跟着进度/帧号刷屏（一台车一整天也就几行）。
  String _lastMode = '';
  void _reportMode() {
    final dark = _style?.dark ?? true;
    final fluid = widget.fluid &&
        (_style?.nocturne ?? false) &&
        dark &&
        _shader != null &&
        widget.enabled;
    final effect = _liquid
        ? 'liquid-lens'
        : fluid
            ? 'fluid'
            : 'gradient';
    final mode = '$effect|${widget.enabled}|'
        '${widget.fluid}|${_style?.nocturne}|${_style?.lowPower}|$dark|'
        '${_shader != null}|$_playing';
    if (mode == _lastMode) return;
    _lastMode = mode;
    debugPrint('UniDock progress=$effect '
        'enabled=${widget.enabled} setting=${widget.fluid} '
        'nocturne=${_style?.nocturne} lowPower=${_style?.lowPower} '
        'dark=$dark shader=${_shader != null} playing=$_playing '
        'dur=$_durMs pos=$_posMs progress=${_progress.toStringAsFixed(3)}');
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final style = SurfaceStyle.of(context);
    final shader = _shader;
    final fluid =
        widget.fluid && style.nocturne && style.dark && shader != null;
    _reportMode();
    if (style.liquidGlass) {
      return Stack(fit: StackFit.passthrough, children: [
        Positioned.fill(
            child: IgnorePointer(
                child: RepaintBoundary(
                    child: CustomPaint(
                        key: const ValueKey('dock-music-progress'),
                        painter: _LiquidLensPainter(style, _liquidDrive))))),
        widget.child,
      ]);
    }
    return RepaintBoundary(
        child: fluid
            ? CustomPaint(
                key: const ValueKey('dock-music-progress'),
                painter: _FluidPainter(
                    shader: shader, drive: _drive, radius: style.controlRadius),
                child: widget.child)
            : AnimatedBuilder(
                animation: _glow,
                builder: (context, _) => CustomPaint(
                    key: const ValueKey('dock-music-progress'),
                    painter: _DockMusicProgressPainter(
                        style: style,
                        progress: _progress,
                        glow: _glow.value,
                        animate: _glow.isAnimating),
                    child: widget.child)));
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

  void setProgress(double value, {bool resetPhase = false}) {
    final next = value.clamp(0.0, 1.0);
    if (resetPhase) {
      phase = 0;
      time = 0;
      beamY = .45;
      _beamVel = 0;
    }
    if ((progress - next).abs() < .00001 && !resetPhase) return;
    progress = next;
    notifyListeners();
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

class _LiquidLensPainter extends CustomPainter {
  final SurfaceStyle style;
  final _LiquidGlassDrive drive;

  _LiquidLensPainter(this.style, this.drive) : super(repaint: drive);

  static const List<Color> _spectrum = [
    Color(0xFFFF387A), // Ruby Rose
    Color(0xFFFF8824), // Solar Tangerine
    Color(0xFFFFDF38), // Prismatic Gold
    Color(0xFF1CF2C2), // Emerald Aqua
    Color(0xFF33D4FF), // Ice Cyan
    Color(0xFF5282FF), // Sapphire Blue
    Color(0xFFB85CFF), // Amethyst Violet
  ];

  Color _spectralColor(double t) {
    final pos = ((t % 1.0) + 1.0) % 1.0 * _spectrum.length;
    final idx = pos.floor() % _spectrum.length;
    final next = (idx + 1) % _spectrum.length;
    return Color.lerp(_spectrum[idx], _spectrum[next], pos - pos.floor())!;
  }

  /// Dynamic multi-harmonic vertical water wave displacement at normalized y ∈ [0, 1].
  double _waveOffset(double u, double amp, double t, {double phaseShift = 0}) {
    final w1 = math.sin(u * math.pi * 2.7 - t * 3.4 + phaseShift);
    final w2 = math.sin(u * math.pi * 5.3 + t * 5.1 + 1.3 + phaseShift * 1.4);
    final w3 = math.sin(u * math.pi * 8.1 - t * 7.2 + 2.6 - phaseShift);
    // Taper slightly right at top/bottom capsule walls so corners seal cleanly.
    final wallTaper = 0.45 + 0.55 * math.sin(u * math.pi);
    return amp * wallTaper * (w1 * .54 + w2 * .31 + w3 * .15);
  }

  /// Analytical vertical derivative dx/du for real optical surface-normal refraction!
  double _waveSlope(double u, double amp, double t) {
    final d1 = math.pi * 2.7 * math.cos(u * math.pi * 2.7 - t * 3.4);
    final d2 = math.pi * 5.3 * math.cos(u * math.pi * 5.3 + t * 5.1 + 1.3);
    final d3 = math.pi * 8.1 * math.cos(u * math.pi * 8.1 - t * 7.2 + 2.6);
    final wallTaper = 0.45 + 0.55 * math.sin(u * math.pi);
    return amp * wallTaper * (d1 * .54 + d2 * .31 + d3 * .15);
  }

  Path _buildWaveBody(Rect inner, double baseEndX, double amp, double t,
      {double phaseShift = 0, double xBias = 0}) {
    const steps = 24;
    final path = Path()..moveTo(inner.left, inner.top);
    final firstX = (baseEndX + xBias + _waveOffset(0, amp, t, phaseShift: phaseShift))
        .clamp(inner.left, inner.right);
    path.lineTo(firstX, inner.top);

    var prevX = firstX;
    var prevY = inner.top;
    for (var i = 1; i <= steps; i++) {
      final u = i / steps;
      final y = inner.top + inner.height * u;
      final x = (baseEndX + xBias + _waveOffset(u, amp, t, phaseShift: phaseShift))
          .clamp(inner.left, inner.right);
      final midX = (prevX + x) * .5;
      final midY = (prevY + y) * .5;
      path.quadraticBezierTo(prevX, prevY, midX, midY);
      prevX = x;
      prevY = y;
    }
    path.lineTo(prevX, inner.bottom);
    path.lineTo(inner.left, inner.bottom);
    path.close();
    return path;
  }

  Path _buildWaveCrestCurve(Rect inner, double baseEndX, double amp, double t,
      {double phaseShift = 0, double xBias = 0}) {
    const steps = 24;
    final firstX = (baseEndX + xBias + _waveOffset(0, amp, t, phaseShift: phaseShift))
        .clamp(inner.left, inner.right);
    final path = Path()..moveTo(firstX, inner.top);
    var prevX = firstX;
    var prevY = inner.top;
    for (var i = 1; i <= steps; i++) {
      final u = i / steps;
      final y = inner.top + inner.height * u;
      final x = (baseEndX + xBias + _waveOffset(u, amp, t, phaseShift: phaseShift))
          .clamp(inner.left, inner.right);
      path.quadraticBezierTo(prevX, prevY, (prevX + x) * .5, (prevY + y) * .5);
      prevX = x;
      prevY = y;
    }
    path.lineTo(prevX, inner.bottom);
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || drive.progress <= 0) return;
    final bounds = Offset.zero & size;
    final inset = Design.px(1.5);
    final inner = bounds.deflate(inset);
    if (inner.width <= 1 || inner.height <= 1) return;

    final innerR = math.max(0.0, style.controlRadius - inset);
    final innerRRect = RRect.fromRectAndRadius(inner, Radius.circular(innerR));

    final progress = drive.progress.clamp(0.0, 1.0);
    final fillW = progress * inner.width;
    if (fillW < 1) return;

    final baseEndX = inner.left + fillW;
    // Taper wave amplitude smoothly near 0% and 100% so capsule ends seal cleanly.
    final endEnvelope = math.pow(math.sin(progress * math.pi).clamp(0.0, 1.0), .55).toDouble();
    final waveAmp = math.min(Design.px(5.8), fillW * .35) * endEnvelope;
    final t = drive.time;

    final waveBody = _buildWaveBody(inner, baseEndX, waveAmp, t);
    final subWaveBody = _buildWaveBody(inner, baseEndX, waveAmp * .82, t,
        phaseShift: 1.35, xBias: -Design.px(4.5) * endEnvelope);

    canvas.save();
    canvas.clipRRect(innerRRect);

    // 1. Secondary trailing wave layer for 3D translucent water depth.
    if (waveAmp > .4) {
      canvas.save();
      canvas.clipPath(subWaveBody);
      final deepRect = Rect.fromLTWH(
          inner.left, inner.top, math.min(inner.width, fillW + waveAmp + 4), inner.height);
      canvas.drawRect(
          deepRect,
          Paint()
            ..color = Color.lerp(style.accent, Colors.white, .28)!
                .withValues(alpha: style.dark ? .07 : .06));
      canvas.restore();
    }

    // 2. Primary Liquid Glass water body with 3D cylindrical glass reflections.
    canvas.save();
    canvas.clipPath(waveBody);
    final bodyRight = (baseEndX + waveAmp + Design.px(4)).clamp(inner.left + 1, inner.right);
    final bodyRect = Rect.fromLTRB(inner.left, inner.top, bodyRight, inner.bottom);
    final brightAccent = Color.lerp(style.accent, Colors.white, .22)!;

    canvas.drawRect(
        bodyRect,
        Paint()
          ..shader = ui.Gradient.linear(
              Offset(inner.left, 0), Offset(bodyRight, 0), [
            style.accent.withValues(alpha: style.dark ? .075 : .065),
            style.accent.withValues(alpha: style.dark ? .17 : .135),
            brightAccent.withValues(alpha: style.dark ? .27 : .21),
          ], const [
            0,
            .64,
            1
          ]));

    canvas.drawRect(
        bodyRect,
        Paint()
          ..shader = ui.Gradient.linear(
              Offset(0, inner.top), Offset(0, inner.bottom), [
            Colors.white.withValues(alpha: style.dark ? .16 : .34),
            Colors.white.withValues(alpha: style.dark ? .03 : .08),
            Colors.transparent,
            brightAccent.withValues(alpha: style.dark ? .10 : .08),
          ], const [
            0,
            .26,
            .70,
            1
          ]));

    // 3. Wandering Incident Light Beam traveling through the liquid toward the wave!
    if (fillW > Design.px(18) && progress < .992) {
      final beamU = drive.beamY.clamp(.10, .90);
      final hitY = inner.top + inner.height * beamU;
      final hitX = (baseEndX + _waveOffset(beamU, waveAmp, t))
          .clamp(inner.left + 2, inner.right);
      final beamLen = math.min(fillW * .88, Design.px(115));
      final srcX = hitX - beamLen;
      final srcY = (hitY + drive.beamTilt * Design.px(44))
          .clamp(inner.top - Design.px(8), inner.bottom + Design.px(8));
      final srcHalfW = Design.px(13);
      final hitHalfW = Design.px(3.2);

      final beamPath = Path()
        ..moveTo(srcX, srcY - srcHalfW)
        ..lineTo(hitX + Design.px(2), hitY - hitHalfW)
        ..lineTo(hitX + Design.px(2), hitY + hitHalfW)
        ..lineTo(srcX, srcY + srcHalfW)
        ..close();

      final pulse = drive.scatterPulse;
      canvas.drawPath(
          beamPath,
          Paint()
            ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
            ..shader = ui.Gradient.linear(
                Offset(srcX, srcY), Offset(hitX, hitY), [
              Colors.white.withValues(alpha: 0),
              Colors.white
                  .withValues(alpha: (style.dark ? .07 : .14) * pulse),
              Colors.white
                  .withValues(alpha: (style.dark ? .26 : .38) * pulse),
            ], const [
              0,
              .58,
              1
            ]));

      // Thin bright laser-like core filament inside the incident beam.
      canvas.drawLine(
          Offset(srcX + beamLen * .25, ui.lerpDouble(srcY, hitY, .25)!),
          Offset(hitX, hitY),
          Paint()
            ..strokeWidth = Design.px(1.5)
            ..strokeCap = StrokeCap.round
            ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
            ..shader = ui.Gradient.linear(
                Offset(srcX + beamLen * .25, srcY), Offset(hitX, hitY), [
              Colors.white.withValues(alpha: 0),
              Colors.white
                  .withValues(alpha: (style.dark ? .40 : .58) * pulse),
            ]));
    }
    canvas.restore();

    // 4. Prismatic Colorful Scattered Rays + Iridescent Wave Crest Refraction!
    if (progress < .995 && fillW > Design.px(8)) {
      final beamU = drive.beamY.clamp(.10, .90);
      final hitY = inner.top + inner.height * beamU;
      final hitX = (baseEndX + _waveOffset(beamU, waveAmp, t))
          .clamp(inner.left + 2, inner.right);

      // Compute real instantaneous wave surface normal angle so the scattered
      // rainbow fan tilts dynamically as wave crests roll past the light beam!
      final dxDu = _waveSlope(beamU, waveAmp, t);
      final dxDy = dxDu / inner.height;
      final normalAngle = (-dxDy * .85 + drive.beamTilt * .35).clamp(-.52, .52);
      final pulse = drive.scatterPulse;

      // 4a. Secondary subtle trailing crest curve inside the water.
      if (waveAmp > .4) {
        final subCrest = _buildWaveCrestCurve(inner, baseEndX, waveAmp * .82, t,
            phaseShift: 1.35, xBias: -Design.px(4.2) * endEnvelope);
        canvas.drawPath(
            subCrest,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = Design.px(1.0)
              ..color = Colors.white.withValues(alpha: style.dark ? .14 : .24));
      }

      // 4b. Prismatic dispersion fan: 7 spectral rays refracting forward across
      // the water wave + 3 delicate internal back-scattered rainbow glints!
      const rayCount = 7;
      final maxAvailRight = (inner.right - hitX).clamp(0.0, Design.px(78));
      if (maxAvailRight > Design.px(4)) {
        for (var i = 0; i < rayCount; i++) {
          final frac = i / (rayCount - 1) - .5; // -0.5 .. +0.5
          final seed = drive.raySeeds[i % drive.raySeeds.length];
          final shimmer = .72 + .28 * math.sin(t * (4.2 + seed * 3.5) + seed * 6.28);
          final spread = .88 + .24 * math.sin(t * 1.9 + i);
          final angle = normalAngle + frac * 1.18 * spread + (seed - .5) * .08;
          final reach = math.min(
                  maxAvailRight + Design.px(16),
                  Design.px(32 + 38 * (.45 + .55 * seed))) *
              shimmer;
          final tipX = hitX + math.cos(angle) * reach;
          final tipY = hitY + math.sin(angle) * reach;
          final perpX = -math.sin(angle);
          final perpY = math.cos(angle);
          final baseHalf = Design.px(1.1);
          final tipHalf = Design.px(5.2 + 3.8 * seed);

          final rayPath = Path()
            ..moveTo(hitX + perpX * baseHalf, hitY + perpY * baseHalf)
            ..lineTo(tipX + perpX * tipHalf, tipY + perpY * tipHalf)
            ..lineTo(tipX - perpX * tipHalf, tipY - perpY * tipHalf)
            ..lineTo(hitX - perpX * baseHalf, hitY - perpY * baseHalf)
            ..close();

          final rayColor = _spectralColor(
              drive.prismHueOffset + (i / rayCount) * .86 + seed * .12);
          final rayAlpha =
              (style.dark ? .38 : .34) * pulse * shimmer * endEnvelope;

          canvas.drawPath(
              rayPath,
              Paint()
                ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
                ..shader = ui.Gradient.linear(
                    Offset(hitX, hitY), Offset(tipX, tipY), [
                  Color.lerp(rayColor, Colors.white, .42)!
                      .withValues(alpha: (rayAlpha * 1.15).clamp(0.0, 1.0)),
                  rayColor.withValues(alpha: rayAlpha * .68),
                  rayColor.withValues(alpha: 0),
                ], const [
                  0,
                  .38,
                  1
                ]));
        }
      }

      // 4c. Delicate back-scattered rainbow reflections inside the wave crest.
      for (var b = 0; b < 3; b++) {
        final seed = drive.raySeeds[(b * 2 + 1) % drive.raySeeds.length];
        final backAngle = math.pi - normalAngle + (b - 1) * .52;
        final backLen = math.min(fillW * .5, Design.px(22 + 16 * seed));
        final bx = hitX + math.cos(backAngle) * backLen;
        final by = hitY + math.sin(backAngle) * backLen;
        final c = _spectralColor(drive.prismHueOffset + .33 * b + seed * .2);
        canvas.drawLine(
            Offset(hitX, hitY),
            Offset(bx, by),
            Paint()
              ..strokeWidth = Design.px(2.2)
              ..strokeCap = StrokeCap.round
              ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
              ..shader = ui.Gradient.linear(
                  Offset(hitX, hitY), Offset(bx, by), [
                c.withValues(alpha: (style.dark ? .30 : .26) * pulse),
                c.withValues(alpha: 0),
              ]));
      }

      // 4d. Iridescent water-wave crest rim: base translucent glass edge +
      // vivid rainbow chromatic dispersion centered around the beam impact `hitY`!
      final mainCrest = _buildWaveCrestCurve(inner, baseEndX, waveAmp, t);
      final baseRim =
          Color.lerp(style.accent, Colors.white, style.dark ? .55 : .72)!;
      canvas.drawPath(
          mainCrest,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.0, Design.px(1.3))
            ..color = baseRim.withValues(alpha: style.dark ? .46 : .62));

      // Chromatic rainbow glow hugging the water wave crest around `hitY`.
      final prismSpan = Design.px(32);
      final cTop = _spectralColor(drive.prismHueOffset + .72);
      final cUpper = _spectralColor(drive.prismHueOffset + .48);
      final cLower = _spectralColor(drive.prismHueOffset + .16);
      final cBot = _spectralColor(drive.prismHueOffset + .92);
      final crestGlowTop = (hitY - prismSpan).clamp(inner.top, inner.bottom);
      final crestGlowBot = (hitY + prismSpan).clamp(inner.top, inner.bottom);
      if (crestGlowBot - crestGlowTop > 2) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(
            baseEndX - waveAmp - Design.px(8),
            crestGlowTop,
            baseEndX + waveAmp + Design.px(8),
            crestGlowBot));
        canvas.drawPath(
            mainCrest,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = Design.px(2.4)
              ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
              ..shader = ui.Gradient.linear(
                  Offset(hitX, crestGlowTop), Offset(hitX, crestGlowBot), [
                cTop.withValues(alpha: 0),
                cUpper.withValues(alpha: (style.dark ? .68 : .62) * pulse),
                Colors.white.withValues(alpha: (style.dark ? .92 : .95) * pulse),
                cLower.withValues(alpha: (style.dark ? .68 : .62) * pulse),
                cBot.withValues(alpha: 0),
              ], const [
                0,
                .28,
                .50,
                .72,
                1
              ]));
        canvas.restore();
      }

      // 4e. White-hot prismatic focal glint right where the beam strikes the wave!
      final glintR = Design.px(11) * (.85 + .15 * pulse);
      final glintAccent = _spectralColor(drive.prismHueOffset + .35);
      canvas.drawCircle(
          Offset(hitX, hitY),
          glintR,
          Paint()
            ..blendMode = style.dark ? BlendMode.plus : BlendMode.srcOver
            ..shader = ui.Gradient.radial(Offset(hitX, hitY), glintR, [
              Colors.white.withValues(alpha: (style.dark ? .88 : .92) * endEnvelope),
              Color.lerp(glintAccent, Colors.white, .45)!
                  .withValues(alpha: (style.dark ? .38 : .32) * endEnvelope),
              glintAccent.withValues(alpha: 0),
            ], const [
              0,
              .34,
              1
            ]));
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidLensPainter old) =>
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

  /// 0..1 的播放进度（由外层按本地锚点算出，见 `_progress`）。
  final double progress;
  final double glow;
  final bool animate;
  const _DockMusicProgressPainter({
    required this.style,
    required this.progress,
    required this.glow,
    required this.animate,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (progress <= 0) return;
    final dividerX = progress.clamp(0.0, 1.0) * size.width;
    if (dividerX < 1) return;

    final accent = style.accent;
    // 进度染色沿用经典主题的满高整块渐变，只多一层按音乐块圆角的裁剪：
    // 外层 GlassSurface 的裁剪盖得住四角、盖不住中间这两条 drawRect，胶囊
    // 里就会亮出一个直角方框（用户反馈「音乐外面那个框」）。
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(style.controlRadius)));

    final fill = Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(dividerX, 0), [
        accent.withValues(alpha: .05),
        accent.withValues(alpha: .18),
      ]);
    canvas.drawRect(Rect.fromLTWH(0, 0, dividerX, size.height), fill);

    // First-version breathing glow anchored at the divider, with a smooth
    // leftward fade so the cycle reads as one continuous motion.
    final available = math.min(dividerX, Design.px(140));
    final spread = .50 + .50 * math.sin(math.pi * glow);
    final glowWidth = available * (.52 + .48 * spread);
    final glowLeft = math.max(0.0, dividerX - glowWidth);
    final strength = available / Design.px(140);
    final glowPaint = Paint()
      ..shader = ui.Gradient.linear(Offset(glowLeft, 0), Offset(dividerX, 0), [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: .34 * spread * strength),
      ]);
    canvas.drawRect(
        Rect.fromLTWH(glowLeft, 0, dividerX - glowLeft, size.height),
        glowPaint);

    // 刀口：**和烟雾版同一个亮芯色**（`_FluidPainter` 那七段里的第七段，
    // 按 accent 旋过来的饱和色），所以开关一开一关只换形态、不换颜色。
    //
    // 旧版是 `lerp(accent, Colors.white, .22)` —— 白底上那是一条**发灰**的线，
    // 而且填充区本身已经被 accent 染到 ~45%，灰线压上去等于没有边界。换成
    // 饱和色之后才读得出「一道透光的缝」（用户 2026-11-19：「把刀口和颜色
    // 换一下」）。
    final blade = _bladeColor;
    final lineHeight = size.height * .72;
    final lineTop = (size.height - lineHeight) / 2;
    final alpha = animate ? .92 : .70;
    // 外层一圈同色柔光，宽度按 8px 走；不用 MaskFilter.blur —— 小矩形上的
    // 模糊在 Impeller 里反而更贵，两层纯色矩形看起来是一样的。
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(dividerX - 4, lineTop, 8, lineHeight),
            const Radius.circular(4)),
        Paint()
          ..color = blade.withValues(alpha: alpha * .17)
          ..style = PaintingStyle.fill);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(dividerX - 1, lineTop, 2, lineHeight),
            const Radius.circular(1)),
        Paint()
          ..color = blade.withValues(alpha: alpha)
          ..strokeWidth = 0
          ..style = PaintingStyle.fill);
    canvas.restore();
  }

  /// 刀口颜色 = `accent` 提亮 22%，和经典 / 蓝玻璃同一条公式。
  ///
  /// 暗夜浅色 2026-11-19 对齐经典皮肤（用户拿经典截图对照后：「只要把浅色的
  /// 按那个经典模式一样做就行了」）。经典里那条线其实比填充**暗**：填充靠刀口
  /// 一侧 `#C096A3` → 刀口线 `#AF7487` → 未播放 `#E5DFE0`，靠的是「填充是极淡
  /// 的同色、刀口是浓缩的同色」，不是提亮成一发光体。所以浅色不再取烟雾版
  /// 调色板的饱和亮芯（那版 `#12E6BE` 艳得像荧光笔），直接复用经典这条公式；
  /// 颜色仍随主题 `accent` 走。
  ///
  /// 深色走不进这里 —— 整块都由 shader 画，刀口是 shader 里那条近白亮芯。
  Color get _bladeColor => Color.lerp(style.accent, Colors.white, .22)!;

  @override
  bool shouldRepaint(covariant _DockMusicProgressPainter oldDelegate) =>
      oldDelegate.style != style ||
      oldDelegate.progress != progress ||
      oldDelegate.glow != glow ||
      oldDelegate.animate != animate;
}
