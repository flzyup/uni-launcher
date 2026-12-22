import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../theme/launcher_theme.dart';

class LiquidInteraction extends InheritedWidget {
  final double amount;
  final Offset point;
  const LiquidInteraction(
      {super.key,
      required super.child,
      this.amount = 0,
      this.point = const Offset(.25, .1)});
  static LiquidInteraction of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidInteraction>() ??
      const LiquidInteraction(child: SizedBox());
  @override
  bool updateShouldNotify(LiquidInteraction old) =>
      old.amount != amount || old.point != point;
}

/// Touch expands and gently pulls the lens; release settles with a spring.
/// The animation controller is completely idle outside an interaction.
class LiquidPress extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final BorderRadius? borderRadius;
  final double scaleAmount;
  const LiquidPress({
    super.key,
    required this.child,
    this.enabled = true,
    this.borderRadius,
    this.scaleAmount = .035,
  });
  @override
  State<LiquidPress> createState() => _LiquidPressState();
}

class _LiquidPressState extends State<LiquidPress>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _motion;
  AnimationController get motion =>
      _motion ??= AnimationController.unbounded(vsync: this);
  Offset point = const Offset(.25, .1);
  int? pointer;

  bool get reduced => MediaQuery.disableAnimationsOf(context);
  void locate(Offset local) {
    final box = context.findRenderObject();
    if (box is RenderBox &&
        box.hasSize &&
        box.size.width > 0 &&
        box.size.height > 0) {
      setState(() => point = Offset((local.dx / box.size.width).clamp(0.0, 1.0),
          (local.dy / box.size.height).clamp(0.0, 1.0)));
    }
  }

  void release() {
    pointer = null;
    if (!mounted) return;
    final ctrl = _motion;
    if (ctrl == null) return;
    if (reduced) {
      ctrl.value = 0;
      return;
    }
    ctrl.animateWith(SpringSimulation(
        SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 1),
        ctrl.value,
        0,
        math.min(0.0, ctrl.velocity)));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      pointer = null;
      _motion?.stop();
      _motion?.value = 0;
    }
  }

  @override
  void didUpdateWidget(LiquidPress old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) {
      pointer = null;
      _motion?.stop();
      _motion?.value = 0;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pointer = null;
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = SurfaceStyle.of(context);
    if (!style.liquidGlass || !widget.enabled) return widget.child;
    return Listener(
      onPointerDown: (event) {
        if (pointer != null) return;
        pointer = event.pointer;
        locate(event.localPosition);
        if (reduced)
          motion.value = 1;
        else
          motion.animateTo(1,
              duration: const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic);
      },
      onPointerMove: (event) {
        if (event.pointer == pointer) locate(event.localPosition);
      },
      onPointerUp: (event) {
        if (event.pointer == pointer) release();
      },
      onPointerCancel: (event) {
        if (event.pointer == pointer) release();
      },
      child: AnimatedBuilder(
          animation: motion,
          child: widget.child,
          builder: (context, child) {
            final value = motion.value.clamp(0.0, 1.0);
            return LiquidInteraction(
                amount: value.clamp(0.0, 1.0),
                point: point,
                child: Transform.translate(
                    offset: reduced
                        ? Offset.zero
                        : Offset((point.dx - .5) * 3 * value,
                            (point.dy - .5) * 2 * value),
                    child: Transform.scale(
                        key: const ValueKey('liquid-lens-transform'),
                        scale: reduced ? 1 : 1 + widget.scaleAmount * value,
                        child: CustomPaint(
                            foregroundPainter: _TouchLight(
                                value.clamp(0.0, 1.0),
                                point,
                                widget.borderRadius ??
                                    BorderRadius.circular(style.controlRadius)),
                            child: child))));
          }),
    );
  }
}

class _TouchLight extends CustomPainter {
  final double amount;
  final BorderRadius borderRadius;
  final Offset point;
  const _TouchLight(this.amount, this.point, this.borderRadius);
  @override
  void paint(Canvas canvas, Size size) {
    if (amount <= 0 || size.isEmpty) return;
    final rect = Offset.zero & size;
    final shape = borderRadius.toRRect(rect.deflate(.6));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
              center: Alignment(point.dx * 2 - 1, point.dy * 2 - 1),
              radius: 1.1,
              colors: [
                Colors.white.withValues(alpha: .30 * amount),
                Colors.transparent
              ]).createShader(rect));
    canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: .6 * amount));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TouchLight old) =>
      old.amount != amount ||
      old.point != point ||
      old.borderRadius != borderRadius;
}
