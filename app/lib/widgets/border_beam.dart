import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../theme/design_tokens.dart';
import 'page_transition.dart';

/// Beat a decoration is repainted at while it is visible.
///
/// [degraded] is the 820A after [AdaptiveQuality] trips: a steady 20 Hz beat.
/// The raster thread there needs 20-25 ms per full-surface frame, so a 30 Hz
/// request stream from three unsynchronised sources is always backlogged and
/// presents as 30 FPS with 50-100 ms holes; one 20 Hz frame that carries every
/// update costs a third less raster time and paces evenly.
enum DecorationRate { full, degraded, eco, calm }

/// One vsync ticker per engine for every continuously animated decoration:
/// border beams, spectrum repaints, karaoke lyric ticks and the dock liquid
/// lens. Listeners on the same beat fire in the same frame, so one raster frame
/// carries all of their updates instead of one frame per animation source.
/// No widget rebuilds, background sampling, blur masks or saveLayer passes.
class DecorationClock {
  static final shared = DecorationClock();
  static const Map<DecorationRate, Duration> _intervals = {
    DecorationRate.full: Duration(microseconds: 33333),
    DecorationRate.degraded: Duration(milliseconds: 50),
    DecorationRate.eco: Duration(microseconds: 66666),
    DecorationRate.calm: Duration(milliseconds: 100),
  };
  final _clients =
      <void Function(Duration played, Duration dt), DecorationRate>{};
  final _last = <Object, Duration>{};
  Ticker? _ticker;
  Duration _previous = Duration.zero;
  Duration _played = Duration.zero;
  final Stopwatch _holdClock = Stopwatch()..start();
  Duration _holdUntil = Duration.zero;

  /// Skips every client for [duration] (wall time) so a one-off heavy frame
  /// burst — e.g. a sheet decoding its previews — owns the raster thread.
  /// Clients resume with a larger `dt`; animated clients clamp their step.
  void holdFor(Duration duration) {
    final until = _holdClock.elapsed + duration;
    if (until > _holdUntil) _holdUntil = until;
  }

  bool get holding => _holdClock.elapsed < _holdUntil;

  /// Playing time since the clock started; beams derive their phase from it.
  Duration get played => _played;

  int get clientCount => _clients.length;

  bool get running => _ticker != null;

  void add(void Function(Duration played, Duration dt) client,
      {DecorationRate rate = DecorationRate.full}) {
    _clients[client] = rate;
    _last[client] = _played;
    if (_ticker != null) return;
    _previous = Duration.zero;
    _ticker = Ticker(_tick, debugLabel: 'shared-decoration-clock')..start();
    debugPrint('UniDecor clock=start ticker=1');
  }

  void setRate(
      void Function(Duration played, Duration dt) client, DecorationRate rate) {
    if (_clients.containsKey(client)) _clients[client] = rate;
  }

  void remove(void Function(Duration played, Duration dt) client) {
    _clients.remove(client);
    _last.remove(client);
    if (_clients.isNotEmpty) return;
    _ticker?.dispose();
    _ticker = null;
    debugPrint('UniDecor clock=stop ticker=0');
  }

  void _tick(Duration elapsed) {
    _played += elapsed - _previous;
    _previous = elapsed;
    if (_clients.isEmpty) return;
    if (holding) return;
    // A listener may unregister itself (lens reaching 100%), so iterate a copy.
    for (final client in List.of(_clients.entries)) {
      final dt = _played - (_last[client.key] ?? Duration.zero);
      if (dt < _intervals[client.value]!) continue;
      _last[client.key] = _played;
      client.key(_played, dt);
    }
  }
}

class BorderBeam extends StatefulWidget {
  final double radius;
  final Color color;
  final bool animate;
  final bool lowPower;
  const BorderBeam(
      {super.key,
      required this.radius,
      required this.color,
      this.animate = true,
      this.lowPower = false});

  @override
  State<BorderBeam> createState() => _BorderBeamState();
}

class _BorderBeamState extends State<BorderBeam> with WidgetsBindingObserver {
  static final _random = math.Random();
  // Sample once per mounted card, never on rebuild, quality change or tick.
  final double _offset = _random.nextDouble();
  final _phase = ValueNotifier<double>(-1);
  late final void Function(Duration played, Duration dt) _onClock = (played, _) =>
      _phase.value = (played.inMicroseconds % 8000000) / 8000000;
  bool _registered = false;
  bool _foreground = true;
  String? _mode;
  _BeamPainter? _painter;

  @override
  void initState() {
    super.initState();
    _foreground = isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(BorderBeam oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.radius != widget.radius ||
        oldWidget.color != widget.color ||
        oldWidget.lowPower != widget.lowPower) {
      _painter = null;
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isLifecycleVisible(state);
    _sync();
  }

  void _sync() {
    final visible = _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !DesktopMotionScope.movingOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final animate = visible && widget.animate && !reduced;
    final mode = !visible
        ? 'hidden'
        : animate
            ? (widget.lowPower ? 'economical-15fps' : 'animated-30fps')
            : reduced
                ? 'reduced-motion'
                : 'static';
    if (_mode != mode) {
      _mode = mode;
      debugPrint('UniBeam mode=$mode');
    }
    if (animate != _registered) {
      if (animate) {
        _onClock(DecorationClock.shared.played, Duration.zero);
        DecorationClock.shared.add(_onClock, rate: _rate);
      } else {
        DecorationClock.shared.remove(_onClock);
      }
      _registered = animate;
    }
    if (_registered) DecorationClock.shared.setRate(_onClock, _rate);
    if (!animate) _phase.value = visible ? -2 : -1;
  }

  DecorationRate get _rate =>
      widget.lowPower ? DecorationRate.eco : DecorationRate.full;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_registered) DecorationClock.shared.remove(_onClock);
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = _painter ??= _BeamPainter(
        _phase, widget.radius, widget.color, widget.lowPower, _offset);
    return IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(painter: painter)));
  }
}

class _BeamPainter extends CustomPainter {
  final ValueNotifier<double> phase;
  final double radius;
  final Color color;
  final bool lowPower;
  final double offset;
  final Color _primary, _secondary;
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _headPaint = Paint();
  Size? _size;
  ui.PathMetric? _metric;
  _BeamPainter(this.phase, this.radius, this.color, this.lowPower, this.offset)
      : _primary = color.withValues(alpha: 1),
        _secondary = Color.lerp(
            color.withValues(alpha: 1), const Color(0xFF83DAFF), .65)!,
        super(repaint: phase);

  @override
  void paint(Canvas canvas, Size size) {
    if (phase.value == -1 || size.shortestSide < 4) return;
    if (_size != size) {
      _size = size;
      _metric = (Path()
            ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(1),
                Radius.circular(math.max(0, radius - 1)))))
          .computeMetrics()
          .first;
    }
    final metric = _metric!;
    final static = phase.value < 0;
    final progress = ((static ? 0 : phase.value) + offset) % 1;
    final opacity = static
        ? .3
        : lowPower
            ? .6
            : .9;
    final start = progress * metric.length;
    final length = math.min(metric.length * .23, 190.0);
    final end = start + length;
    final beam = metric.extractPath(start, math.min(end, metric.length));
    if (end > metric.length) {
      beam.addPath(metric.extractPath(0, end - metric.length), Offset.zero);
    }
    final head = metric.getTangentForOffset(end % metric.length)!.position;
    final tail = metric.getTangentForOffset(start)!.position;
    final shader = ui.Gradient.linear(tail, head, [
      _primary.withValues(alpha: 0),
      _primary.withValues(alpha: opacity * .85),
      _secondary.withValues(alpha: opacity),
    ], [
      0,
      .5,
      1
    ]);
    // Broad low-alpha strokes approximate a halo without Gaussian filters.
    _strokePaint.shader = shader;
    for (final width in lowPower ? const [4.0, 1.2] : const [9.0, 4.0, 1.2]) {
      _strokePaint
        ..strokeWidth = width
        ..color = Colors.white.withValues(
            alpha: width > 8
                ? .06
                : width > 3
                    ? .16
                    : .85);
      canvas.drawPath(beam, _strokePaint);
    }
    if (!lowPower) {
      _headPaint.shader = ui.Gradient.radial(head, 22, [
        _primary.withValues(alpha: opacity * .13),
        _primary.withValues(alpha: 0),
      ]);
      canvas.drawCircle(head, 22, _headPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BeamPainter old) =>
      old.phase != phase ||
      old.radius != radius ||
      old.color != color ||
      old.lowPower != lowPower ||
      old.offset != offset;
}
