import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'page_transition.dart';

/// One vsync ticker per engine for every visible decoration.
/// No widget rebuilds, background sampling, blur masks or saveLayer passes.
class _BeamClock {
  static final shared = _BeamClock();
  final _clients = <ValueNotifier<double>, bool>{};
  Ticker? _ticker;
  Duration _previous = Duration.zero;
  Duration _played = Duration.zero;
  Duration _fastPaint = Duration.zero;
  Duration _slowPaint = Duration.zero;

  void add(ValueNotifier<double> client, {required bool lowPower}) {
    _clients[client] = lowPower;
    client.value = (_played.inMicroseconds % 8000000) / 8000000;
    if (_ticker != null) return;
    _previous = Duration.zero;
    _ticker = Ticker(_tick, debugLabel: 'shared-border-beam')..start();
    debugPrint('UniBeam clock=start ticker=1');
  }

  void setQuality(ValueNotifier<double> client, bool lowPower) {
    _clients[client] = lowPower;
  }

  void remove(ValueNotifier<double> client) {
    _clients.remove(client);
    if (_clients.isNotEmpty) return;
    _ticker?.dispose();
    _ticker = null;
    debugPrint('UniBeam clock=stop ticker=0');
  }

  void _tick(Duration elapsed) {
    _played += elapsed - _previous;
    _previous = elapsed;
    final fast = _played - _fastPaint >= const Duration(microseconds: 33333);
    final slow = _played - _slowPaint >= const Duration(microseconds: 66666);
    if (!fast && !slow) return;
    if (fast) _fastPaint = _played;
    if (slow) _slowPaint = _played;
    final phase = (_played.inMicroseconds % 8000000) / 8000000;
    for (final client in _clients.entries) {
      if (client.value ? slow : fast) client.key.value = phase;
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
  bool _registered = false;
  bool _foreground = true;
  String? _mode;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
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
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final visible = _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !DesktopMotionScope.movingOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final animate = visible && widget.animate && !reduced && !widget.lowPower;
    final mode = !visible
        ? 'hidden'
        : animate
            ? 'animated-30fps'
            : widget.lowPower
                ? 'low-power-static'
                : reduced
                    ? 'reduced-motion'
                    : 'static';
    if (_mode != mode) {
      _mode = mode;
      debugPrint('UniBeam mode=$mode');
    }
    if (animate != _registered) {
      if (animate) {
        _BeamClock.shared.add(_phase, lowPower: widget.lowPower);
      } else {
        _BeamClock.shared.remove(_phase);
      }
      _registered = animate;
    }
    if (_registered) _BeamClock.shared.setQuality(_phase, widget.lowPower);
    if (!animate) _phase.value = visible ? -2 : -1;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_registered) _BeamClock.shared.remove(_phase);
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
      child: RepaintBoundary(
          child: CustomPaint(
              painter: _BeamPainter(_phase, widget.radius, widget.color,
                  widget.lowPower, _offset))));
}

class _BeamPainter extends CustomPainter {
  final ValueNotifier<double> phase;
  final double radius;
  final Color color;
  final bool lowPower;
  final double offset;
  final Color _primary, _secondary;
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
    for (final width in lowPower ? const [4.0, 1.2] : const [9.0, 4.0, 1.2]) {
      canvas.drawPath(
          beam,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..shader = shader
            ..color = Colors.white.withValues(
                alpha: width > 8
                    ? .06
                    : width > 3
                        ? .16
                        : .85));
    }
    if (!lowPower)
      canvas.drawCircle(
          head,
          22,
          Paint()
            ..shader = ui.Gradient.radial(head, 22, [
              _primary.withValues(alpha: opacity * .13),
              _primary.withValues(alpha: 0),
            ]));
  }

  @override
  bool shouldRepaint(covariant _BeamPainter old) =>
      old.phase != phase ||
      old.radius != radius ||
      old.color != color ||
      old.lowPower != lowPower ||
      old.offset != offset;
}
