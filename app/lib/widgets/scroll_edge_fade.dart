import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';

/// Softens the clipped edges of a scrollable so rows dissolve instead of
/// ending on a hard cut. Fade strength follows how far the list can still
/// travel in that direction, and disappears when the list is at rest on
/// that edge or does not overflow.
class ScrollEdgeFade extends StatefulWidget {
  final Widget child;
  final Axis axis;
  final double? fadeExtent;

  const ScrollEdgeFade({
    super.key,
    required this.child,
    this.axis = Axis.vertical,
    this.fadeExtent,
  });

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  double _start = 0;
  double _end = 0;
  double _pendingStart = 0;
  double _pendingEnd = 0;
  bool _scheduled = false;
  int _watchFrames = 0;
  int _paintEpoch = 0;
  ScrollPosition? _position;
  Animation<double>? _routeAnimation;

  double get _extent => widget.fadeExtent ?? Design.dz(28);

  @override
  void initState() {
    super.initState();
    _watchMetrics();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (!identical(animation, _routeAnimation)) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = animation;
      _routeAnimation?.addStatusListener(_onRouteStatus);
    }
  }

  @override
  void didUpdateWidget(covariant ScrollEdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncFromChild(immediate: true);
    });
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _position?.removeListener(_onPosition);
    super.dispose();
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    _syncFromChild(immediate: true);
    _refreshMaskPaint();
  }

  void _watchMetrics() {
    _watchFrames = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  ScrollPosition? _findPosition() {
    ScrollPosition? found;
    void visitor(Element element) {
      if (found != null) return;
      if (element is StatefulElement) {
        final state = element.state;
        if (state is ScrollableState) {
          try {
            final position = state.position;
            if (position.axis == widget.axis) {
              found = position;
              return;
            }
          } catch (_) {
            // Position is not attached yet on the first layout frames.
          }
        }
      }
      element.visitChildren(visitor);
    }

    context.visitChildElements(visitor);
    return found;
  }

  void _attach(ScrollPosition position) {
    if (identical(_position, position)) return;
    _position?.removeListener(_onPosition);
    _position = position;
    _position!.addListener(_onPosition);
  }

  void _onPosition() {
    final position = _position;
    if (position == null ||
        !position.hasContentDimensions ||
        !position.hasViewportDimension) {
      return;
    }
    // applyContentDimensions can notify during layout, so defer the rebuild.
    _apply(position);
  }

  void _syncFromChild({bool immediate = false}) {
    final position = _findPosition();
    if (position == null) return;
    _attach(position);
    if (position.hasContentDimensions && position.hasViewportDimension) {
      _apply(position, immediate: immediate);
    }
  }

  void _tick() {
    if (!mounted) return;
    _syncFromChild(immediate: true);
    if (_start > 0.001 || _end > 0.001) {
      _refreshMaskPaint();
    }
    // GridView and late native lists can report overflow after the first
    // layout. Keep sampling briefly so the rest state still fades.
    if (_watchFrames++ < 24) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
    }
  }

  void _refreshMaskPaint() {
    if (!mounted) return;
    setState(() => _paintEpoch++);
  }

  void _apply(ScrollMetrics metrics, {bool immediate = false}) {
    if (metrics.axis != widget.axis) return;
    final extent = _extent;
    final max = metrics.maxScrollExtent;
    final pixels = metrics.pixels;
    final start =
        max <= 0.5 || extent <= 0 ? 0.0 : (pixels / extent).clamp(0.0, 1.0);
    final end = max <= 0.5 || extent <= 0
        ? 0.0
        : ((max - pixels) / extent).clamp(0.0, 1.0);
    if ((start - _start).abs() < 0.01 && (end - _end).abs() < 0.01) {
      _pendingStart = start;
      _pendingEnd = end;
      return;
    }
    _pendingStart = start;
    _pendingEnd = end;
    if (immediate) {
      setState(() {
        _start = start;
        _end = end;
      });
      return;
    }
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      if ((_pendingStart - _start).abs() < 0.01 &&
          (_pendingEnd - _end).abs() < 0.01) {
        return;
      }
      setState(() {
        _start = _pendingStart;
        _end = _pendingEnd;
      });
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    _apply(notification.metrics);
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    _apply(notification.metrics);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final faded = NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.child,
      ),
    );
    final vertical = widget.axis == Axis.vertical;
    final showFade = _start > 0.001 || _end > 0.001;
    // dstIn must composite through ShaderMask so faded pixels become
    // transparent and the glass behind the list stays visible. A raw
    // saveLayer on this Skia surface restored those pixels as opaque black.
    return ShaderMask(
      key: showFade ? const ValueKey('scroll-edge-fade') : null,
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final span = vertical ? bounds.height : bounds.width;
        final extent = _extent;
        final startStop = !showFade || span <= 0
            ? 0.0
            : ((extent * _start) / span).clamp(0.0, 0.45);
        final endStop = !showFade || span <= 0
            ? 1.0
            : (1 - (extent * _end) / span).clamp(0.55, 1.0);
        // Epoch keeps the callback identity moving after rest metrics land,
        // so the mask repaints without waiting for the first drag.
        final _ = _paintEpoch;
        return LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: const [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0, startStop, endStop, 1],
        ).createShader(bounds);
      },
      child: faded,
    );
  }
}
