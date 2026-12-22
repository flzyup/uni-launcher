import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'border_beam.dart';
import 'page_transition.dart';
import '../l10n/uni_l10n.dart';

/// A one-line text that scrolls only when it does not fit its parent.
///
/// A fitting text renders as a normal [Text], so it has no ticker and no
/// continuous repaint cost. Overflowing text rides the engine's shared
/// [DecorationClock] (30 Hz normal, 15 Hz lowPower) and repaints only the
/// [CustomPaint] leaf via a [ValueNotifier] with zero widget rebuilds.
class MarqueeText extends StatefulWidget {
  final String data;
  final TextStyle style;
  final TextAlign? textAlign;
  final bool animate;

  const MarqueeText({
    super.key,
    required this.data,
    required this.style,
    this.textAlign,
    this.animate = true,
  });

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText> {
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);
  bool _registered = false;
  bool _canRun = true;
  bool _overflows = false;
  double _travel = 1;
  double _speedPxPerSec = 28;
  DecorationRate _rate = DecorationRate.full;
  TextPainter? _cachedPainter;
  String? _cachedData;
  TextStyle? _cachedStyle;
  TextAlign? _cachedAlign;
  TextDirection? _cachedDirection;
  TextScaler? _cachedScaler;

  late final void Function(Duration played, Duration dt) _onClock = (_, dt) {
    final sec = (dt.inMicroseconds / 1000000.0).clamp(0.0, 0.1);
    if (sec <= 0 || _travel <= 0) return;
    _offset.value = (_offset.value + sec * _speedPxPerSec) % _travel;
  };

  void _syncClock() {
    final shouldRun = widget.animate && _canRun && _overflows;
    if (shouldRun != _registered) {
      if (shouldRun) {
        DecorationClock.shared.add(_onClock, rate: _rate);
      } else {
        DecorationClock.shared.remove(_onClock);
      }
      _registered = shouldRun;
    }
    if (_registered) {
      DecorationClock.shared.setRate(_onClock, _rate);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final moving = DesktopMotionScope.movingOf(context);
    final style = Theme.of(context).extension<SurfaceStyle>();
    _canRun = tickerEnabled && !reduced && !moving;
    _rate = (style?.lowPower ?? false)
        ? DecorationRate.eco
        : DecorationRate.full;
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _offset.value = 0;
    }
    if (oldWidget.animate != widget.animate) {
      _syncClock();
    }
  }

  @override
  void dispose() {
    if (_registered) {
      DecorationClock.shared.remove(_onClock);
      _registered = false;
    }
    _cachedPainter?.dispose();
    _offset.dispose();
    super.dispose();
  }

  TextPainter _resolvePainter(BuildContext context, String shown) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final align = widget.textAlign ?? TextAlign.start;
    final direction = Directionality.of(context);
    final scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final existing = _cachedPainter;
    if (existing != null &&
        _cachedData == shown &&
        _cachedStyle == effectiveStyle &&
        _cachedAlign == align &&
        _cachedDirection == direction &&
        _cachedScaler == scaler) {
      return existing;
    }
    existing?.dispose();
    _cachedData = shown;
    _cachedStyle = effectiveStyle;
    _cachedAlign = align;
    _cachedDirection = direction;
    _cachedScaler = scaler;
    final painter = TextPainter(
      text: TextSpan(text: shown, style: effectiveStyle),
      textAlign: align,
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    _cachedPainter = painter;
    return painter;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final shown = l10n(widget.data);
    return RepaintBoundary(
        child: LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      if (!width.isFinite || width <= 0 || reduced) {
        if (_overflows) {
          _overflows = false;
          _offset.value = 0;
          _syncClock();
        }
        return Text(shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: widget.style,
            textAlign: widget.textAlign);
      }

      final text = _resolvePainter(context, shown);

      if (text.width <= width + 1) {
        if (_overflows) {
          _overflows = false;
          _offset.value = 0;
          _syncClock();
        }
        return Text(shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: widget.style,
            textAlign: widget.textAlign);
      }

      final travel = text.width + Design.px(48);
      final milliseconds =
          (travel / Design.px(28) * 1000).ceil().clamp(2200, 14000).toInt();
      _travel = travel;
      _speedPxPerSec = travel / (milliseconds / 1000.0);
      if (!_overflows) {
        _overflows = true;
      }
      _syncClock();

      final edge = Design.px(24).clamp(0, width / 3).toDouble();
      return SizedBox(
        width: width,
        height: text.height,
        child: ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: const [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent
              ],
              stops: [
                0,
                edge == 0 ? 0 : edge / width,
                edge == 0 ? 1 : 1 - edge / width,
                1
              ],
            ).createShader(bounds),
            child: CustomPaint(
              key: ValueKey('marquee-paint-' +
                  (widget.key is ValueKey<String>
                      ? (widget.key as ValueKey<String>).value
                      : widget.data)),
              painter: MarqueePainter(
                text: text,
                offsetListenable: _offset,
              ),
            ),
          ),
        ),
      );
    }));
  }
}

class MarqueePainter extends CustomPainter {
  final TextPainter text;
  final ValueListenable<double> offsetListenable;

  MarqueePainter({
    required this.text,
    required this.offsetListenable,
  }) : super(repaint: offsetListenable);

  double get offset => offsetListenable.value;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final tile = text.width + Design.px(48);
    var x = -offsetListenable.value % tile;
    if (x > 0) x -= tile;
    while (x < size.width) {
      text.paint(canvas, Offset(x, 0));
      x += tile;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MarqueePainter oldDelegate) =>
      oldDelegate.offsetListenable != offsetListenable ||
      oldDelegate.text.text != text.text;
}
